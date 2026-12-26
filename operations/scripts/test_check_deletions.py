import json
import subprocess
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("check-deletions.py")


def check(*changes, approved=()):
    plan = {
        "resource_changes": [
            {
                "address": address,
                "type": address.split(".")[0],
                "change": {"actions": actions},
            }
            for address, actions in changes
        ]
    }
    result = subprocess.run(
        [SCRIPT, *approved],
        input=json.dumps(plan),
        capture_output=True,
        text=True,
        check=False,
    )
    return result.returncode, result.stdout.splitlines()


class CheckDeletions(unittest.TestCase):
    def test_allows_changes_that_keep_data(self):
        changes = [
            ("incus_storage_volume.a", ["update"]),
            ("incus_storage_volume.b", ["forget"]),
            ("incus_instance.a", ["delete", "create"]),
        ]
        self.assertEqual(check(*changes), (0, []))

    def test_blocks_deletions_and_replacements(self):
        changes = [
            ("incus_storage_volume.a", ["delete"]),
            ("incus_storage_pool.a", ["delete", "create"]),
            ("incus_project.a", ["create", "delete"]),
        ]
        blocked = ["incus_project.a", "incus_storage_pool.a", "incus_storage_volume.a"]
        self.assertEqual(check(*changes), (1, blocked))

    def test_approval_covers_only_the_named_resource(self):
        changes = [
            ('incus_storage_volume.a["x"]', ["delete"]),
            ("incus_storage_volume.b", ["delete"]),
        ]
        approved = ['incus_storage_volume.a["x"]']
        self.assertEqual(
            check(*changes, approved=approved), (1, ["incus_storage_volume.b"])
        )
        approved.append("incus_storage_volume.b")
        self.assertEqual(check(*changes, approved=approved), (0, []))

    def test_fails_without_a_plan(self):
        result = subprocess.run(
            [SCRIPT], input="", capture_output=True, text=True, check=False
        )
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
