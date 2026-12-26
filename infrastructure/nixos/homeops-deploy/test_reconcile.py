import contextlib
import io
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import reconcile

DIGEST = f"sha256:{'a' * 64}"
SECRETS = {"HOMEOPS_DEPLOY_GITHUB_TOKEN": "github-token", "NTFY_HOMEOPS_TOKEN": "tk"}


def result(stdout="", returncode=0, stderr=""):
    return subprocess.CompletedProcess([], returncode, stdout, stderr)


def volume(content, sensitive=False):
    return {
        "type": "incus_storage_volume",
        "values": {
            "name": "config",
            "pool": "data",
            "project": "homelab",
            "file": [{"target_path": "/app.yml", "content": content}],
        },
        "sensitive_values": {"file": True if sensitive else [{}]},
    }


class Reconcile(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.host = None
        self.stacks = {}
        self.sent = []
        self.statuses = []
        self.passed = {"one"}
        self.newest = "one"
        self.delivered = True

        def notify(_, priority, title, message, attachment="", commit="main"):
            self.sent.append((title, message, attachment))
            return self.delivered

        patches = {
            "STATE": Path(directory.name),
            "fetch": lambda _: self.newest,
            "passed_ci": lambda _, commit: commit in self.passed,
            "git": mock.Mock(),
            "check_host": lambda: self.host,
            "check_stack": self.stacks.get,
            "notify": notify,
            "report": lambda _, *status: self.statuses.append(status),
        }
        for name, value in patches.items():
            patch = mock.patch.object(reconcile, name, value)
            patch.start()
            self.addCleanup(patch.stop)

    def run_once(self, hours=0):
        if hours:
            checked = reconcile.STATE / "checked"
            old = checked.stat().st_mtime - hours * 3600
            os.utime(checked, (old, old))
        with contextlib.redirect_stdout(io.StringIO()):
            reconcile.reconcile(SECRETS)
        sent, self.sent = [title for title, _, _ in self.sent], []
        return sent

    def test_stays_quiet_while_baka_matches(self):
        self.assertEqual(self.run_once(), [])
        self.assertEqual(self.statuses, [("one", "success", "Applied")])
        self.assertEqual(self.run_once(hours=2), [])
        self.assertEqual(len(self.statuses), 1)

    def test_reports_a_merge_once_until_it_is_applied(self):
        self.run_once()
        self.newest = "two"
        self.passed.add("two")
        self.stacks["platform"] = ("1 to add", "+ whoami")
        self.assertEqual(self.run_once(), ["Merged changes are not applied"])
        self.assertEqual(self.statuses[-1], ("two", "pending", "Not applied: platform"))
        self.assertEqual(self.run_once(hours=2), [])
        self.stacks.clear()
        self.assertEqual(self.run_once(hours=2), ["baka matches main"])
        self.assertEqual(self.statuses[-1], ("two", "success", "Applied"))

    def test_waits_for_ci(self):
        self.run_once()
        self.newest = "two"
        self.stacks["platform"] = ("1 to add", "+ whoami")
        self.assertEqual(self.run_once(), [])
        self.assertEqual(reconcile.read("commit"), "one")

    def test_reports_drift_with_its_diff(self):
        self.run_once()
        self.host = ("new system configuration", "-old\n+new")
        self.assertEqual(self.run_once(), [])
        self.assertEqual(self.run_once(hours=2), ["baka differs from main"])

    def test_repeats_a_lost_notification(self):
        self.host = ("new system configuration", "+new")
        self.delivered = False
        self.run_once()
        self.delivered = True
        self.assertEqual(self.run_once(), ["baka differs from main"])

    def test_redacts_secrets_in_details(self):
        self.host = ("x", "token=github-token")
        with contextlib.redirect_stdout(io.StringIO()):
            reconcile.reconcile(SECRETS)
        self.assertNotIn("github-token", self.sent[0][2])

    def test_reports_only_lasting_failures_and_the_recovery(self):
        with (
            mock.patch.object(reconcile, "load_secrets", lambda: SECRETS),
            mock.patch.object(reconcile, "fetch", side_effect=RuntimeError("down")),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(reconcile.main(), 1)
            self.assertEqual(self.sent, [])
            os.utime(reconcile.STATE / "failing", (0, 0))
            reconcile.main()
            reconcile.main()
        self.assertEqual(
            [title for title, _, _ in self.sent], ["baka cannot be compared with main"]
        )
        self.sent = []
        with (
            mock.patch.object(reconcile, "load_secrets", lambda: SECRETS),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(reconcile.main(), 0)
        self.assertEqual(self.sent[-1][0], "baka can be compared with main again")


class HiddenDrift(unittest.TestCase):
    def files(self, live, *resource):
        with mock.patch.object(reconcile, "run", return_value=live):
            return list(reconcile.check_files([volume(*resource)]))

    def test_files(self):
        self.assertEqual(self.files(result("a\n"), "a\n"), [])
        self.assertIn("-a\n+b", self.files(result("b\n"), "a\n")[0])
        hidden = self.files(result("b\n"), "a\n", True)
        self.assertEqual(hidden, ["config/app.yml changed (content hidden)"])
        missing = self.files(result(returncode=1, stderr="Error: Not Found"), "a")
        self.assertEqual(missing, ["config/app.yml is missing"])
        with self.assertRaises(RuntimeError):
            self.files(result(returncode=1, stderr="Error: timeout"), "a")

    def test_images(self):
        resource = {
            "type": "incus_instance",
            "values": {
                "name": "app",
                "project": "homelab",
                "image": f"docker:app:1@{DIGEST}",
            },
        }
        for live, expected in ((DIGEST, 0), (f"sha256:{'b' * 64}", 1)):
            output = f'{{"config": {{"image.id": "app@{live}"}}}}'
            with mock.patch.object(reconcile, "run", return_value=result(output)):
                self.assertEqual(
                    len(list(reconcile.check_images([resource]))), expected
                )


if __name__ == "__main__":
    unittest.main()
