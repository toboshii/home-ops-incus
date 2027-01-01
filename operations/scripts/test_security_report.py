import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "security_report", Path(__file__).with_name("security-report.py")
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class SarifBatching(unittest.TestCase):
    def test_splits_into_groups_of_twenty(self):
        self.assertEqual(MODULE.SARIF_BATCH_SIZE, 20)
        self.assertEqual(MODULE.sarif_batch(0), "batch-01")
        self.assertEqual(MODULE.sarif_batch(19), "batch-01")
        self.assertEqual(MODULE.sarif_batch(20), "batch-02")
        self.assertEqual(MODULE.sarif_batch(39), "batch-02")
        self.assertEqual(MODULE.sarif_batch(40), "batch-03")


if __name__ == "__main__":
    unittest.main()
