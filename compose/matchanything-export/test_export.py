import argparse
import unittest

import numpy as np

from export import check_outputs, image_dimension


class ExportValidationTests(unittest.TestCase):
    def test_dimension_constraints(self):
        self.assertEqual(image_dimension("640"), 640)
        for dimension in ("0", "63", "100", "2080"):
            with self.assertRaises(argparse.ArgumentTypeError):
                image_dimension(dimension)

    def test_empty_correspondences(self):
        check_outputs((np.empty((0, 2)), np.empty((0, 2)), np.empty(0)), 480, 640)

    def test_invalid_outputs(self):
        valid = (np.zeros((2, 2)), np.zeros((2, 2)), np.ones(2))
        check_outputs(valid, 480, 640)
        for outputs in (
            (np.zeros((3, 2)), valid[1], valid[2]),
            (valid[0], valid[1], np.array([np.nan, 0])),
            (valid[0], valid[1], np.array([2, 0])),
        ):
            with self.assertRaises(RuntimeError):
                check_outputs(outputs, 480, 640)


if __name__ == "__main__":
    unittest.main()
