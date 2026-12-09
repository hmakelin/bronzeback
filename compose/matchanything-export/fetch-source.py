"""Fetch only the pinned MatchAnything ELoFTR implementation, not other models."""

import argparse
from pathlib import Path
from urllib.request import urlopen


REVISION = "6a7bcb589ec8da3a9e861e799122beaa5eba2193"
BASE_URL = (
    f"https://huggingface.co/spaces/LittleFrog/MatchAnything/resolve/{REVISION}"
    "/imcui/third_party/MatchAnything"
)
FILES = (
    "LICENSE",
    "src/__init__.py",
    "src/config/default.py",
    "configs/models/eloftr_model.py",
    "src/loftr/__init__.py",
    "src/loftr/loftr.py",
    "src/loftr/backbone/__init__.py",
    "src/loftr/backbone/repvgg.py",
    "src/loftr/backbone/resnet_fpn.py",
    "src/loftr/backbone/s2dnet.py",
    "src/loftr/loftr_module/__init__.py",
    "src/loftr/loftr_module/fine_preprocess.py",
    "src/loftr/loftr_module/linear_attention.py",
    "src/loftr/loftr_module/transformer.py",
    "src/loftr/loftr_module/transformer_utils.py",
    "src/loftr/utils/coarse_matching.py",
    "src/loftr/utils/fine_matching.py",
    "src/loftr/utils/position_encoding.py",
)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    for relative in FILES:
        target = args.destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        with urlopen(f"{BASE_URL}/{relative}", timeout=120) as response:
            target.write_bytes(response.read())

    # Python len(tensor) freezes match counts in the legacy ONNX tracer.
    fine_matching = args.destination / "src/loftr/utils/fine_matching.py"
    source = fine_matching.read_text()
    if source.count("len(data['mconf'])") != 19:
        raise RuntimeError("Pinned fine-matching source changed; recheck dynamic match slicing")
    fine_matching.write_text(source.replace("len(data['mconf'])", "data['mconf'].shape[0]"))
    preprocess = args.destination / "src/loftr/loftr_module/fine_preprocess.py"
    source = preprocess.read_text()
    stride = "stride = data['hw0_f'][0] // data['hw0_c'][0]"
    if source.count(stride) != 1:
        raise RuntimeError("Pinned fine-preprocess stride changed")
    # Input height/width are fixed for each exported graph, as required by unfold.
    preprocess.write_text(source.replace(
        stride, "stride = int(data['hw0_f'][0] // data['hw0_c'][0])"
    ))


if __name__ == "__main__":
    main()
