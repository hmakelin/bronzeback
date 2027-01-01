import pathlib
import runpy
import tempfile
import unittest

from osgeo import gdal, osr
import cv2
import numpy as np


HELPER = runpy.run_path(str(pathlib.Path(__file__).resolve().parents[1] / "bin" / "bronzeback-grayscale-vrt"))


class DenoiseTests(unittest.TestCase):
    def setUp(self):
        gdal.UseExceptions()
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = pathlib.Path(self.temporary.name)
        self.pixels = np.random.default_rng(42).integers(85, 116, (1030, 1030), dtype=np.uint8)
        self.pixels[:, 600:] += 90
        self.validity = np.full(self.pixels.shape, 255, dtype=np.uint8)
        self.validity[300:340, 490:540] = 0
        self.source = self.root / "input.tif"
        dataset = gdal.GetDriverByName("GTiff").Create(str(self.source), 1030, 1030, 1, gdal.GDT_Byte)
        dataset.SetGeoTransform((368000, .5, 0, 6678000, 0, -.5))
        spatial_reference = osr.SpatialReference()
        spatial_reference.ImportFromEPSG(3067)
        dataset.SetProjection(spatial_reference.ExportToWkt())
        band = dataset.GetRasterBand(1)
        band.WriteArray(self.pixels)
        band.CreateMaskBand(gdal.GMF_PER_DATASET)
        band.GetMaskBand().WriteArray(self.validity)
        band = None
        dataset = None

    def convert(self, mode, bits=8, factor=1, strength="mild"):
        stage = self.root / (mode + str(bits) + str(factor) + strength)
        stage.mkdir()
        HELPER["main"](str(self.source), str(stage / "source.vrt"), str(stage / "gray.vrt"), factor, bits, mode, strength)
        return gdal.Open(str(stage / "output.vrt"))

    def test_disabled_identity(self):
        result = self.convert("none")
        np.testing.assert_array_equal(result.ReadAsArray(), self.pixels)
        np.testing.assert_array_equal(result.GetRasterBand(1).GetMaskBand().ReadAsArray(), self.validity)

    def test_bilateral_parity_masks_and_quantization(self):
        for strength, parameters in (("mild", (7, 12, 2)), ("heavy", (13, 25, 4))):
            diameter = parameters[0]
            safe = cv2.erode(self.validity, np.ones((diameter, diameter), np.uint8), borderType=cv2.BORDER_REPLICATE) == 255
            expected = np.where(safe, cv2.bilateralFilter(self.pixels, *parameters), self.pixels)
            self.assertLess(np.std(expected[20:200, 20:200]), np.std(self.pixels[20:200, 20:200]))
            for bits in (8, 4):
                with self.subTest(bits=bits, strength=strength):
                    result = self.convert("bilateral", bits, strength=strength)
                    quantized = expected if bits == 8 else ((expected.astype(np.int32) + 8) // 17) * 17
                    np.testing.assert_array_equal(result.ReadAsArray(), quantized)
                    np.testing.assert_array_equal(result.GetRasterBand(1).GetMaskBand().ReadAsArray(), self.validity)

    def test_downscale_preserves_grid_and_mask(self):
        baseline = self.convert("none", factor=2)
        filtered = self.convert("bilateral", factor=2)
        self.assertEqual((filtered.RasterXSize, filtered.RasterYSize), (515, 515))
        self.assertEqual(filtered.GetGeoTransform(), baseline.GetGeoTransform())
        self.assertEqual(filtered.GetProjection(), baseline.GetProjection())
        np.testing.assert_array_equal(filtered.GetRasterBand(1).GetMaskBand().ReadAsArray(), baseline.GetRasterBand(1).GetMaskBand().ReadAsArray())

    def test_invalid_mode(self):
        with self.assertRaisesRegex(ValueError, "denoise must be none or bilateral"):
            self.convert("invalid")

    def test_invalid_strength(self):
        with self.assertRaisesRegex(ValueError, "denoise strength must be mild or heavy"):
            self.convert("bilateral", strength="invalid")

    def test_non_byte_rejected(self):
        converted = gdal.Translate(str(self.root / "uint16.tif"), str(self.source), outputType=gdal.GDT_UInt16)
        converted = None
        self.source = self.root / "uint16.tif"
        with self.assertRaisesRegex(ValueError, "requires byte-valued grayscale"):
            self.convert("bilateral")


if __name__ == "__main__":
    unittest.main()