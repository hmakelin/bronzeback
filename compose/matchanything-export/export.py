"""Export a complete MatchAnything ELoFTR model and verify CPU ONNX inference."""

import argparse
from pathlib import Path
import runpy
import tempfile

import numpy as np
import onnx
import onnxruntime as ort
import torch
from torch import nn


OUTPUT_NAMES = ("keypoints0", "keypoints1", "confidence")


def lower_config(config):
    return {
        key.lower(): lower_config(value) if hasattr(value, "items") else value
        for key, value in config.items()
    }


def pad_coarse_matches(module, inputs, output):
    """Keep fine refinement nonempty, including when there are no real matches."""
    data = inputs[2]
    for name in ("b_ids", "i_ids", "j_ids", "m_bids"):
        data[name] = torch.cat((data[name], data[name].new_zeros(1)))
    for name in ("mkpts0_c", "mkpts1_c"):
        data[name] = torch.cat((data[name], data[name].new_zeros((1, 2))))
    data["mconf"] = torch.cat((data["mconf"], data["mconf"].new_ones(1)))


class ImageMatcher(nn.Module):
    def __init__(self, matcher):
        super().__init__()
        self.matcher = matcher
        self.padding_hook = self.matcher.coarse_matching.register_forward_hook(pad_coarse_matches)

    def forward(self, image0, image1):
        data = {"image0": image0, "image1": image1}
        self.matcher(data)
        # The final entry is an independent sentinel window, never a real match.
        return data["mkpts0_f"][:-1], data["mkpts1_f"][:-1], data["mconf"][:-1]

    def reference(self, image0, image1):
        self.padding_hook.remove()
        try:
            data = {"image0": image0, "image1": image1}
            self.matcher(data)
            return data["mkpts0_f"], data["mkpts1_f"], data["mconf"]
        finally:
            self.padding_hook = self.matcher.coarse_matching.register_forward_hook(pad_coarse_matches)


def load_model(checkpoint: Path, source: Path, height: int, width: int) -> ImageMatcher:
    from src.loftr import LoFTR

    config = runpy.run_path(str(source / "configs/models/eloftr_model.py"))["cfg"]
    config.LOFTR.COARSE.NPE = [832, 832, max(height, width), max(height, width)]
    matcher = LoFTR(config=lower_config(config.LOFTR))
    payload = torch.load(checkpoint, map_location="cpu", weights_only=True)
    state = payload["state_dict"] if "state_dict" in payload else payload
    state = {key.removeprefix("matcher."): value for key, value in state.items()}
    matcher.load_state_dict(state, strict=True)
    return ImageMatcher(matcher).eval()


def check_outputs(outputs, height: int, width: int) -> None:
    points0, points1, confidence = outputs
    if confidence.ndim != 1:
        raise RuntimeError("Matching confidence must be a vector")
    count = confidence.shape[0]
    if points0.shape != (count, 2) or points1.shape != (count, 2):
        raise RuntimeError("Invalid correspondence output shapes")
    if not all(np.isfinite(value).all() for value in outputs):
        raise RuntimeError("Nonfinite matching outputs")
    if ((confidence < 0) | (confidence > 1)).any():
        raise RuntimeError("Matching confidence is outside [0, 1]")
    for points in (points0, points1):
        if ((points < -1).any() or (points[:, 0] > width).any()
                or (points[:, 1] > height).any()):
            raise RuntimeError("Keypoints are outside the input images")


def validate(model, path: Path, samples, height: int, width: int) -> None:
    onnx.checker.check_model(str(path), full_check=True)
    options = ort.SessionOptions()
    options.intra_op_num_threads = torch.get_num_threads()
    session = ort.InferenceSession(
        str(path), sess_options=options, providers=["CPUExecutionProvider"]
    )
    if [value.name for value in session.get_inputs()] != ["image0", "image1"]:
        raise RuntimeError("Export did not retain both image inputs")
    for name, image0, image1 in samples:
        with torch.inference_mode():
            expected = [value.numpy() for value in model.reference(image0, image1)]
        actual = session.run(
            list(OUTPUT_NAMES), {"image0": image0.numpy(), "image1": image1.numpy()}
        )
        check_outputs(actual, height, width)
        # Fine-window argmax can choose a neighboring pixel at numerical ties.
        for reference, result in zip(expected[:2], actual[:2]):
            np.testing.assert_allclose(result, reference, rtol=0, atol=1.01)
        np.testing.assert_allclose(actual[2], expected[2], rtol=2e-3, atol=1e-4)
        print(f"Validated {name}: {len(actual[2])} correspondences", flush=True)


def image_dimension(value: str) -> int:
    dimension = int(value)
    if dimension < 64 or dimension > 2048 or dimension % 32:
        raise argparse.ArgumentTypeError("Image dimension must be a multiple of 32 in [64, 2048]")
    return dimension


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--source", type=Path, default=Path("/opt/matchanything"))
    parser.add_argument("--height", type=image_dimension, default=480)
    parser.add_argument("--width", type=image_dimension, default=640)
    parser.add_argument("--threads", type=int, default=4)
    args = parser.parse_args()
    if args.threads < 1:
        parser.error("--threads must be positive")
    if not args.checkpoint.is_file():
        parser.error(f"Checkpoint does not exist: {args.checkpoint}")
    if args.output.suffix != ".onnx":
        parser.error("--output must end in .onnx")
    torch.set_num_threads(args.threads)
    torch.manual_seed(0)
    model = load_model(args.checkpoint, args.source, args.height, args.width)
    shape = (1, 1, args.height, args.width)
    image = torch.nn.functional.interpolate(
        torch.rand(1, 1, args.height // 8, args.width // 8),
        size=(args.height, args.width), mode="bilinear", align_corners=False,
    )
    samples = [
        ("identical", image, image.clone()),
        ("translated", image, torch.roll(image, shifts=(8, 8), dims=(2, 3))),
        ("unrelated", image, torch.rand(shape)),
        ("blank", torch.zeros(shape), torch.zeros(shape)),
    ]
    args.output.parent.mkdir(parents=True, exist_ok=True)
    # Validate in a temporary directory, preserving any previously working model on failure.
    with tempfile.TemporaryDirectory(dir=args.output.parent, prefix=".eloftr-export-") as directory:
        temporary = Path(directory) / args.output.name
        with torch.inference_mode():
            torch.onnx.export(
                model, (image, image.clone()), str(temporary),
                input_names=["image0", "image1"], output_names=list(OUTPUT_NAMES),
                dynamic_axes={name: {0: "matches"} for name in OUTPUT_NAMES},
                opset_version=17, dynamo=False,
            )
        validate(model, temporary, samples, args.height, args.width)
        if any(path != temporary for path in temporary.parent.iterdir()):
            raise RuntimeError("Expected one self-contained ONNX file, not external weight files")
        temporary.replace(args.output)
    print(f"Saved full graph and trained parameters to {args.output}", flush=True)


if __name__ == "__main__":
    main()
