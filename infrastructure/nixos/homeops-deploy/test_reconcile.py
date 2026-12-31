"""Runs reconcile.py with real git and OpenTofu, and with a fake Incus, GitHub and ntfy."""

import contextlib
import io
import json
import os
import subprocess
import tempfile
import unittest
from datetime import UTC, datetime, timedelta
from pathlib import Path
from unittest import mock

import reconcile

APPLYING = ("pending", "Applying")
DIGEST = f"sha256:{'a' * 64}"
# Runs what follows "nix develop DIRECTORY --command" and "secretspec run ... --".
FAKE_NIX = '#!/bin/sh\nshift 3\nexec "$@"\n'
FAKE_SECRETSPEC = '#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n'
STACK = """
terraform {{
  backend "local" {{ path = "{root}/{name}.tfstate" }}
}}
resource "terraform_data" "app" {{
  input = [{value}, file("{root}/outside")]
}}
{extra}
"""
# Appends a line on every try, and fails until the file has enough lines.
FLAKY = """
resource "terraform_data" "flaky" {{
  triggers_replace = "{trigger}"
  provisioner "local-exec" {{
    command = "echo >>{root}/tries; test $(wc -l <{root}/tries) -ge {tries}"
  }}
}}
"""


class Deploy(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        (self.root / "bin").mkdir()
        for name, text in (("nix", FAKE_NIX), ("secretspec", FAKE_SECRETSPEC)):
            (self.root / "bin" / name).write_text(text)
            (self.root / "bin" / name).chmod(0o755)
        (self.root / "outside").write_text("same")
        (self.root / "state").mkdir()
        self.repo = self.root / "state/repo"
        subprocess.run(["git", "init", "--quiet", self.repo], check=True)

        self.sent = []
        self.statuses = []
        self.issues = []
        self.comments = []
        self.closed = []
        self.deployments = []
        self.github_down = False
        self.problems = []
        self.snapshots = []
        self.exports = []
        self.host = None
        self.ci = True
        self.delivered = True

        def github(path, data=None, method=None):
            if path.startswith("statuses/"):
                self.statuses.append((data["state"], data["description"]))
            elif path.startswith("deployments"):
                if self.github_down:
                    raise OSError("GitHub is down")
                if path == "deployments":
                    return {"id": 7}
                self.deployments.append((data["state"], data["description"]))
            elif path == "issues":
                self.issues.append(data["body"])
                return {"number": len(self.issues), "html_url": "https://issue"}
            elif method == "PATCH":
                self.closed.append(data["state_reason"])
            elif "comments" in path:
                return self.comments
            return {"total_count": int(self.ci)}

        def http(_, __, body, headers, **___):
            if not self.delivered:
                raise OSError("ntfy is down")
            self.sent.append((headers["Title"], body.decode()))

        def deletions(plan_json, approved=()):
            return [
                change["address"]
                for change in json.loads(plan_json)["resource_changes"]
                if "delete" in change["change"]["actions"]
                and change["address"].startswith("terraform_data.data")
                and change["address"] not in approved
            ]

        patches = {
            "STATE": self.root / "state",
            "STACKS": {"first": ("first", "x"), "second": ("second", "x")},
            "STATEFUL": {"terraform_data.flaky": "postgres"},
            "is_upgrade": lambda change: "delete" in change["actions"],
            "stopped": set,
            "HEALTH_INTERVAL": 0,
            "HEALTH_TIMEOUT": 0,
            "LOOP_UPTIME": 0,
            "fetch": lambda: reconcile.git("rev-parse", "main"),
            "github": github,
            "http": http,
            "deletions": deletions,
            "load_secrets": lambda *_: {
                "NTFY_HOMEOPS_TOKEN": "tk",
                "KEY": "hunter2hunter2",
            },
            "check_host": lambda _: self.host,
            "snapshot": lambda volumes, _: self.snapshots.extend(volumes),
            "export": lambda _, addresses, __: self.exports.extend(addresses),
            "unhealthy": lambda *_: self.problems.pop(0) if self.problems else set(),
        }
        for name, value in patches.items():
            patch = mock.patch.object(reconcile, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        path = f"{self.root}/bin:{os.environ['PATH']}"
        patch = mock.patch.dict(os.environ, {"PATH": path})
        patch.start()
        self.addCleanup(patch.stop)

        self.commit(first="1", second="1")
        for name in reconcile.STACKS:
            self.tofu(name, "init")
            self.tofu(name, "apply", "-auto-approve")
        self.assertEqual(self.reconcile(), [])
        self.statuses.clear()

    def tofu(self, name, *args):
        subprocess.run(
            ["tofu", *args],
            cwd=self.repo / name,
            env={**os.environ, "TF_DATA_DIR": str(self.root / "setup" / name)},
            check=True,
            capture_output=True,
        )

    def git(self, *args):
        identity = ("-c", "user.name=t", "-c", "user.email=t@t")
        subprocess.run(["git", "-C", self.repo, *identity, *args], check=True)

    def commit(self, extra="", **values):
        if self.repo.joinpath("first").exists():
            self.git("checkout", "--quiet", "main")
        else:
            self.git("checkout", "--quiet", "-b", "main")
        for name, value in values.items():
            (self.repo / name).mkdir(exist_ok=True)
            text = STACK.format(root=self.root, name=name, value=value, extra=extra)
            (self.repo / name / "main.tf").write_text(text)
        self.git("add", ".")
        self.git("commit", "--quiet", "--message", "feat: change")

    def flaky(self, tries, trigger="1"):
        return FLAKY.format(root=self.root, tries=tries, trigger=trigger)

    def reconcile(self, later=False):
        """Returns the titles of the notifications."""
        checked = self.root / "state/checked"
        if later and checked.exists():
            os.utime(checked, (0, 0))
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            result = reconcile.main()
        self.assertEqual(result, 0, output.getvalue())
        titles = [title for title, _ in self.sent]
        self.last, self.sent = self.sent, []
        return titles

    def value(self, name):
        state = json.loads((self.root / f"{name}.tfstate").read_text())
        app = next(item for item in state["resources"] if item["name"] == "app")
        return app["instances"][0]["attributes"]["input"]["value"][0]

    def addresses(self, name):
        state = json.loads((self.root / f"{name}.tfstate").read_text())
        return {item["name"] for item in state["resources"]}

    def test_applies_only_the_changed_stack(self):
        self.commit(second="2")
        self.assertEqual(self.reconcile(), ["Applied second"])
        self.assertEqual((self.value("first"), self.value("second")), (1, 2))
        summary = "second: 0 to add, 1 to change, 0 to destroy"
        self.assertEqual(self.statuses, [APPLYING, ("success", f"Applied {summary}")])
        self.assertEqual(self.deployments, [("in_progress", ""), ("success", summary)])
        self.assertEqual(self.reconcile(later=True), [])
        self.assertEqual((len(self.statuses), len(self.deployments)), (2, 2))

    def test_records_the_deployment_later_while_github_is_down(self):
        self.github_down = True
        self.commit(second="2")
        self.assertEqual(self.reconcile(), ["Applied second"])
        self.assertEqual(self.deployments, [])
        self.github_down = False
        self.reconcile()
        self.reconcile()
        self.assertEqual([state for state, _ in self.deployments], ["success"])

    def test_waits_for_ci(self):
        self.ci = False
        self.commit(second="2")
        self.assertEqual(self.reconcile(later=True), [])
        self.assertEqual(self.value("second"), 1)
        self.assertEqual(self.statuses, [])

    def test_a_new_commit_that_keeps_crashing_stays_failed(self):
        self.commit(second="2")
        with (
            mock.patch.object(reconcile, "plan", side_effect=RuntimeError("cause")),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual([reconcile.main(), reconcile.main()], [1, 1])
        self.assertEqual([state for state, _ in self.statuses], ["pending", "failure"])

    def test_applies_when_the_first_status_fails(self):
        self.commit(second="2")
        with mock.patch.object(
            reconcile, "report", side_effect=[OSError("down"), None]
        ):
            self.assertEqual(self.reconcile(), ["Applied second"])
        self.assertEqual(self.value("second"), 2)

    def test_reports_a_crash_until_a_run_finishes(self):
        data = 'resource "terraform_data" "data" {}'
        self.commit(second="1", extra=data)
        self.reconcile()
        self.commit(second="1")
        self.reconcile()
        self.assertEqual(self.statuses[-1], ("pending", "Waiting: second"))
        self.comments = [{"user": {"login": "toboshii"}, "body": "approve"}]
        crash = mock.Mock(side_effect=RuntimeError("private"))
        before = len(self.statuses)
        with (
            mock.patch.object(reconcile, "export", crash),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual([reconcile.main(), reconcile.main()], [1, 1])
        self.assertEqual(
            self.statuses[before:],
            [("failure", "Failed: homeops-deploy stopped with an error")],
        )
        self.assertEqual(self.reconcile(), ["Applied second"])
        self.assertEqual(self.statuses[-1][0], "success")

    def test_a_crash_keeps_its_error_while_github_is_down(self):
        self.commit(second="2")
        output = io.StringIO()
        with (
            mock.patch.object(reconcile, "plan", side_effect=RuntimeError("cause")),
            mock.patch.object(reconcile, "report", side_effect=OSError("down")),
            contextlib.redirect_stdout(output),
        ):
            self.assertEqual(reconcile.main(), 1)
        self.assertEqual(
            output.getvalue().strip().splitlines()[-1], "RuntimeError: cause"
        )

    def test_reports_drift_without_changing_it(self):
        (self.root / "outside").write_text("drifted")
        self.assertEqual(self.reconcile(), [])
        self.assertEqual(self.reconcile(later=True), ["baka differs from main"])
        self.assertEqual(self.reconcile(later=True), [])
        # Drift in one stack stays when a merge changes the other.
        self.commit(second="2")
        self.assertEqual(self.reconcile(), ["Applied second", "baka differs from main"])
        self.assertEqual(self.statuses[-1], ("pending", "Differs: first"))
        (self.root / "outside").write_text("same")
        self.commit(second="3")
        self.assertEqual(self.reconcile(), ["Applied second", "baka matches main"])

    def test_retries_a_failed_apply_once(self):
        self.commit(second="2", extra=self.flaky(2))
        self.assertEqual(self.reconcile(), ["Applied second"])

    def test_rolls_back_and_applies_the_next_merge(self):
        self.commit(first="2", second="2")
        self.commit(first="3", second="3", extra=self.flaky(99))
        self.assertEqual(self.reconcile(), ["first failed and was rolled back"])
        self.assertEqual((self.value("first"), self.value("second")), (1, 1))
        self.assertNotIn("flaky", self.addresses("first"))
        self.assertEqual(
            self.statuses, [APPLYING, ("failure", "Failed: first; Waiting: second")]
        )
        self.assertEqual(self.reconcile(later=True), [])
        self.assertEqual(len(self.statuses), 2)
        self.assertEqual(
            self.deployments[-1], ("failure", "first failed and was rolled back")
        )
        self.commit(first="4", second="4")
        self.assertEqual(self.reconcile(), ["Applied first", "Applied second"])
        self.assertEqual((self.value("first"), self.value("second")), (4, 4))

    def test_reverting_the_failed_merge_clears_the_failure(self):
        self.commit(second="2", extra=self.flaky(99))
        self.reconcile()
        self.commit(second="1")
        self.assertEqual(self.reconcile(), [])
        self.assertEqual(self.statuses[-1], ("success", "Applied"))

    def test_rolls_back_when_an_app_becomes_unhealthy(self):
        # Before, after the apply, and healthy again after the rollback.
        self.problems = [{"old"}, {"old", "app"}]
        self.commit(second="2")
        self.assertEqual(self.reconcile(), ["second failed and was rolled back"])
        self.assertIn("Not healthy: app", self.last[0][1])
        self.assertEqual(self.value("second"), 1)

    def test_does_not_roll_back_upgraded_data(self):
        self.commit(second="1", extra=self.flaky(1))
        self.reconcile()
        self.commit(second="2", extra=self.flaky(99, trigger="2"))
        self.assertEqual(self.reconcile(), ["second failed and was not rolled back"])
        self.assertEqual(self.snapshots, ["postgres"])
        self.assertEqual(self.value("second"), 2)

    def test_deletes_data_only_after_approval(self):
        data = 'resource "terraform_data" "data" {}'
        self.commit(second="1", extra=data)
        self.reconcile()
        self.commit(second="2")
        self.assertEqual(self.reconcile(), ["second wants to delete data"])
        self.assertIn("`terraform_data.data`", self.issues[0])
        self.assertEqual(self.statuses[-1], ("pending", "Waiting: second"))
        self.comments = [{"user": {"login": "someone"}, "body": "approve"}]
        self.assertEqual(self.reconcile(later=True), [])
        self.comments = [{"user": {"login": "toboshii"}, "body": "do not approve"}]
        self.assertEqual(self.reconcile(later=True), [])
        self.assertIn("data", self.addresses("second"))
        self.assertEqual((len(self.issues), self.exports), (1, []))
        self.comments = [{"user": {"login": "toboshii"}, "body": " Approve\n"}]
        self.assertEqual(self.reconcile(), ["Applied second"])
        self.assertEqual(self.exports, ["terraform_data.data"])
        self.assertNotIn("data", self.addresses("second"))
        self.assertEqual(self.closed, ["completed"])

    def test_approval_does_not_cover_more_deletions(self):
        one, two = (f'resource "terraform_data" "data{i}" {{}}\n' for i in "12")
        self.commit(second="1", extra=one + two)
        self.reconcile()
        self.commit(second="1", extra=one)
        self.reconcile()
        self.commit(second="1")
        self.comments = []
        self.assertEqual(self.reconcile(), ["second wants to delete data"])
        self.assertEqual((len(self.issues), self.closed), (2, ["not_planned"]))
        self.commit(second="1", extra=one + two)
        self.assertEqual(self.reconcile(), [])
        self.assertEqual(self.closed, ["not_planned"] * 2)

    def test_rollback_may_delete_data_that_the_apply_created(self):
        data = 'resource "terraform_data" "data" {}'
        self.commit(second="1", extra=data + self.flaky(99))
        self.assertEqual(self.reconcile(), ["second failed and was rolled back"])
        self.assertNotIn("data", self.addresses("second"))

    def test_repeats_an_interrupted_apply(self):
        self.commit(second="2")
        with (
            mock.patch.object(reconcile, "settle", side_effect=KeyboardInterrupt),
            self.assertRaises(KeyboardInterrupt),
        ):
            self.reconcile()
        self.assertEqual(self.reconcile(), [])
        summary = "second: completed after an interruption"
        self.assertEqual(self.statuses, [APPLYING, ("success", f"Applied {summary}")])
        self.assertEqual(self.deployments, [("in_progress", ""), ("success", summary)])
        self.assertEqual(reconcile.read("unfinished-second"), "")

    def test_waits_for_a_failed_host(self):
        self.host = ("failed", "failed", "")
        self.commit(second="2")
        self.assertEqual(self.reconcile(), [])
        self.assertEqual(self.value("second"), 1)
        self.assertEqual(
            self.statuses, [APPLYING, ("failure", "Failed: host; Waiting: second")]
        )
        self.host = None
        self.assertEqual(self.reconcile(later=True), ["Applied second"])

    def test_keeps_notifications_while_ntfy_is_down(self):
        self.delivered = False
        self.commit(second="2")
        self.assertEqual(self.reconcile(), [])
        self.delivered = True
        self.assertEqual(self.reconcile(), ["Applied second"])

    def test_redacts_secrets(self):
        self.host = ("drift", "changed", "token=hunter2hunter2")
        self.reconcile(later=True)
        self.assertIn("[redacted]", self.last[0][1])
        self.assertNotIn("hunter2", self.last[0][1])

    def test_reports_only_lasting_failures_and_the_recovery(self):
        with (
            mock.patch.object(reconcile, "fetch", side_effect=RuntimeError("down")),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(reconcile.main(), 1)
            self.assertEqual(self.sent, [])
            os.utime(self.root / "state/failing", (0, 0))
            reconcile.main()
            reconcile.main()
        self.assertEqual(
            self.reconcile(),
            ["Merges are not applied to baka", "Merges are applied to baka again"],
        )


def result(stdout="", returncode=0, stderr=""):
    return subprocess.CompletedProcess([], returncode, stdout, stderr)


class Host(unittest.TestCase):
    """Runs check_host() with real git, and with systems that are only directories."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        (self.root / "repo").mkdir()
        self.git("init", "--quiet", "--initial-branch=main")
        self.commands = []
        self.codes = {}
        self.failing = {}
        self.check_works = True
        self.sent = []
        self.records = []
        self.new = self.old = self.system("old")
        for link in ("current", "booted", "profile"):
            self.link(link, self.old)
        patches = {
            "STATE": self.root,
            "CURRENT_SYSTEM": self.root / "current",
            "BOOTED_SYSTEM": self.root / "booted",
            "SYSTEM_PROFILE": self.root / "profile",
            "HEALTH_INTERVAL": 0,
            "HEALTH_TIMEOUT": 0,
            "LOOP_UPTIME": 0,
            "build_host": self.build,
            "run": self.run_command,
            "stopped": set,
            "host_problems": lambda *_: self.failing.get(self.active("current"), set()),
            "notify": lambda priority, title, *_: self.sent.append((priority, title)),
            "record": lambda _, state, line="": self.records.append((state, line)),
        }
        for name, value in patches.items():
            patch = mock.patch.object(reconcile, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        self.assertEqual(self.check(self.commit()), None)

    def git(self, *args):
        identity = ("-c", "user.name=t", "-c", "user.email=t@t")
        command = ["git", "-C", self.root / "repo", *identity, *args]
        return subprocess.run(command, check=True, capture_output=True, text=True)

    def commit(self, path="infrastructure/nixos/a.nix"):
        file = self.root / "repo" / path
        file.parent.mkdir(parents=True, exist_ok=True)
        with file.open("a") as text:
            text.write("change\n")
        self.git("add", ".")
        self.git("commit", "--quiet", "--message", "feat: change")
        return self.git("rev-parse", "HEAD").stdout.strip()

    def system(self, name, inhibitor="1", vlan="20"):
        system = self.root / name
        network = system / "etc/systemd/network"
        network.mkdir(parents=True)
        (network / "20.netdev").write_text(vlan)
        (system / "switch-inhibitors").write_text(json.dumps({"dbus": inhibitor}))
        for part in ("kernel", "initrd", "kernel-modules"):
            (system / part).symlink_to("/dev/null")
        return system

    def link(self, name, system):
        (self.root / name).unlink(missing_ok=True)
        (self.root / name).symlink_to(system)

    def active(self, name):
        return (self.root / name).resolve().name

    def build(self):
        if isinstance(self.new, Exception):
            raise self.new
        return self.new

    def run_command(self, *command, **_):
        command = [str(part) for part in command]
        if command[0] == "git":
            return subprocess.run(command, check=True, capture_output=True, text=True)
        self.commands.append(command)
        if command[0] == "nix-env":
            self.link("profile", command[-1])
        elif "--unit=homeops-switch" in command and command[-1] == "test":
            system = Path(command[-2]).parent.parent
            self.link("current", system)
            return result(returncode=self.codes.get(system.name, 0))
        elif command[-1] == "homeops-deploy-check.service" and not self.check_works:
            raise RuntimeError("The check failed")
        return result()

    def timers(self):
        """Returns whether the rollback timer was started and stopped, in order."""
        return [
            "stop" if "stop" in command else "start"
            for command in self.commands
            if "--unit=homeops-rollback" in command
            or command[:3] == ["systemctl", "stop", "homeops-rollback.timer"]
        ]

    def check(self, commit):
        return reconcile.check_host(commit)

    def assert_applied(self, commit, title="Applied host"):
        with self.assertRaises(SystemExit):
            self.check(commit)
        self.assertEqual(self.active("current"), self.new.name)
        self.assertEqual(self.active("profile"), self.new.name)
        self.assertEqual(self.sent.pop()[1], title)
        self.assertEqual(self.timers(), ["stop", "start", "stop"])
        self.assertEqual(self.commands[-1][-1], "homeops-deploy.service")
        self.assertIsNone(self.check(commit))

    def assert_rolled_back(self, commit):
        outcome = "failed and was rolled back"
        self.assertEqual(self.check(commit), ("failed", outcome, ""))
        self.assertEqual((self.active("current"), self.active("profile")), ("old",) * 2)
        self.assertEqual(self.sent, [("high", f"host {outcome}")])
        self.assertEqual(self.records[-1], ("failure", f"host {outcome}"))
        self.assertEqual(self.timers()[-1], "stop")
        self.commands.clear()
        self.assertEqual(self.check(commit), ("failed", "failed earlier", ""))
        self.assertEqual(self.commands, [])

    def test_applies_a_merge(self):
        self.new = self.system("new")
        self.assert_applied(self.commit())

    def test_ignores_units_that_failed_before(self):
        self.new = self.system("new")
        self.codes = {"new": 4}
        self.failing = {"old": {"a.service"}, "new": {"a.service"}}
        self.assert_applied(self.commit())

    def test_rolls_back_and_applies_the_next_merge(self):
        self.new = self.system("new")
        self.codes = {"new": 4}
        self.failing = {"new": {"a.service"}}
        self.assert_rolled_back(self.commit())
        self.new = self.system("fixed")
        self.sent.clear()
        # The next merge is applied even when it changes something else.
        self.assert_applied(self.commit("other"))

    def test_rolls_back_a_failed_switch(self):
        self.new = self.system("new")
        self.codes = {"new": 2}
        self.assert_rolled_back(self.commit())

    def test_rolls_back_a_broken_homeops_deploy(self):
        self.new = self.system("new")
        self.check_works = False
        self.assert_rolled_back(self.commit())

    def test_keeps_the_timer_when_the_rollback_fails(self):
        self.new = self.system("new")
        self.failing = {"new": {"GitHub"}, "old": set()}
        with mock.patch.object(
            reconcile, "settle", side_effect=RuntimeError("Not healthy")
        ):
            outcome = self.check(self.commit())
        self.assertEqual(outcome[1], "failed, and so did the rollback")
        self.assertEqual(self.timers(), ["stop", "start"])

    def test_does_not_repeat_an_interrupted_switch(self):
        self.new = self.system("new")
        commit = self.commit()
        with (
            mock.patch.object(reconcile, "settle", side_effect=KeyboardInterrupt),
            self.assertRaises(KeyboardInterrupt),
        ):
            self.check(commit)
        self.link("current", self.old)
        self.assertEqual(self.check(commit), ("failed", "was interrupted", ""))
        self.assertEqual(self.active("current"), "old")

    def test_only_reports_drift(self):
        self.new = self.system("new")
        self.assertEqual(self.check(self.commit("platform/a.tf"))[0], "drift")
        self.assertEqual((self.active("current"), self.sent), ("old", []))

    def test_reports_a_failed_build(self):
        self.new = RuntimeError("syntax error")
        self.assertEqual(self.check(self.commit())[1], "could not be built")
        self.assertEqual(self.sent, [("high", "host could not be built")])

    def test_waits_for_a_reboot(self):
        self.new = self.system("new", inhibitor="2")
        commit = self.commit()
        for _ in range(2):
            self.assertEqual(self.check(commit)[:2], ("waiting", "waits for a reboot"))
        self.assertEqual(self.sent, [("high", "Reboot baka to apply host")])
        self.assertEqual(
            (self.active("current"), self.active("profile")), ("old", "new")
        )
        # A revert before the reboot also changes what boots.
        self.new = self.old
        self.assertIsNone(self.check(self.commit()))
        self.assertEqual(self.active("profile"), "old")

    def test_asks_for_a_reboot_to_change_the_vlan(self):
        self.new = self.system("new", vlan="30")
        with self.assertRaises(SystemExit):
            self.check(self.commit())
        self.assertEqual(self.sent, [("default", "Applied host")])


class Restarts(unittest.TestCase):
    """Runs the health checks with a fake clock and a fake Incus."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        routes = Path(directory.name) / "repo/platform/files/traefik/routes.yml"
        routes.parent.mkdir(parents=True)
        routes.touch()
        self.clock = 0
        # The seconds since the last start of each instance.
        self.uptimes = {"postgres": lambda: 9999 + self.clock}
        patches = {
            "STATE": Path(directory.name),
            "run": self.incus,
            "time": mock.Mock(sleep=self.sleep, monotonic=lambda: self.clock),
        }
        for name, value in patches.items():
            patch = mock.patch.object(reconcile, name, value)
            patch.start()
            self.addCleanup(patch.stop)

    def sleep(self, seconds):
        self.clock += seconds

    def incus(self, *_, **__):
        instances = [
            {
                "name": name,
                "status": "Running",
                # Incus has nanoseconds.
                "last_used_at": (
                    datetime.now(UTC) - timedelta(seconds=uptime())
                ).strftime("%Y-%m-%dT%H:%M:%S.%f000Z"),
            }
            for name, uptime in self.uptimes.items()
        ]
        return result(json.dumps(instances))

    def loop(self, name, period):
        self.uptimes[name] = lambda: self.clock % period

    def before(self):
        return reconcile.problems_before(reconcile.unhealthy)

    def test_fails_when_an_instance_restarts_in_a_loop(self):
        for period in (7, 70):
            with self.subTest(period=period):
                before = self.before()
                self.loop("gluetun", period)
                with self.assertRaisesRegex(reconcile.Unhealthy, ": gluetun$"):
                    reconcile.settle("incus", before)
                del self.uptimes["gluetun"]

    def test_accepts_an_instance_that_the_apply_restarted(self):
        before = self.before()
        self.uptimes["postgres"] = lambda: self.clock
        reconcile.settle("incus", before)
        self.assertLess(self.clock, 120)

    def test_ignores_an_instance_that_restarted_in_a_loop_before(self):
        for period in (7, 70):
            with self.subTest(period=period):
                self.loop("gluetun", period)
                before = self.before()
                self.assertEqual(before, {"gluetun"})
                reconcile.settle("incus", before)

    def test_does_not_ignore_an_instance_that_has_just_started(self):
        self.uptimes["gluetun"] = lambda: self.clock
        before = self.before()
        self.assertEqual(before, set())
        self.loop("gluetun", 7)
        with self.assertRaises(reconcile.Unhealthy):
            reconcile.settle("incus", before)


class Parts(unittest.TestCase):
    def files(self, live, content, sensitive=False):
        volume = {
            "type": "incus_storage_volume",
            "values": {
                "name": "config",
                "pool": "data",
                "project": "homelab",
                "file": [{"target_path": "/app.yml", "content": content}],
            },
            "sensitive_values": {"file": True if sensitive else [{}]},
        }
        with mock.patch.object(reconcile, "run", return_value=live):
            return list(reconcile.check_files([volume]))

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
        values = {
            "name": "app",
            "project": "homelab",
            "image": f"docker:app:1@{DIGEST}",
        }
        resource = {"type": "incus_instance", "values": values}
        for live, expected in ((DIGEST, 0), (f"sha256:{'b' * 64}", 1)):
            output = f'{{"config": {{"image.id": "app@{live}"}}}}'
            with mock.patch.object(reconcile, "run", return_value=result(output)):
                self.assertEqual(
                    len(list(reconcile.check_images([resource]))), expected
                )

    def test_replaces_stopped_instances_only_to_change_them(self):
        def change(actions=("update",), status="Stopped", config=None):
            before = {"status": status, "config": {}, "device": [], "profiles": []}
            after = {**before, "status": None, "config": config or {}}
            return {
                "address": "incus_instance.app",
                "type": "incus_instance",
                "change": {"actions": list(actions), "before": before, "after": after},
            }

        new = {"oci.entrypoint": "/app"}
        for item, expected in (
            (change(config=new), ["incus_instance.app"]),
            (change(), []),
            (change(status="Running", config=new), []),
            (change(actions=("delete", "create"), config=new), []),
        ):
            plan_json = json.dumps({"resource_changes": [item]})
            self.assertEqual(reconcile.stuck_instances(plan_json), expected)

    def test_unlocks_only_after_itself(self):
        for who, unlocked in (("root@baka", True), ("toboshii@desktop", False)):
            error = RuntimeError(
                f"Error acquiring the state lock\n│   ID:  42\n│   Who: {who}"
            )
            tofu = mock.Mock(side_effect=[result(), error, result(), result()])
            with (
                mock.patch.object(reconcile, "tofu", tofu),
                contextlib.suppress(RuntimeError),
            ):
                reconcile.plan("platform")
            self.assertEqual(
                mock.call("platform", "force-unlock", "-force", "42")
                in tofu.call_args_list,
                unlocked,
            )

    def test_waits_for_ci_only_after_a_webhook(self):
        with (
            tempfile.NamedTemporaryFile() as trigger,
            mock.patch.object(reconcile, "TRIGGER", Path(trigger.name)),
            mock.patch.object(reconcile, "CI_INTERVAL", 0),
            mock.patch.object(reconcile, "passed_ci") as passed_ci,
        ):
            passed_ci.side_effect = [False, False, True]
            self.assertTrue(reconcile.wait_for_ci("one"))
            os.utime(trigger.name, (0, 0))
            passed_ci.side_effect = [False]
            self.assertFalse(reconcile.wait_for_ci("one"))

    def test_pulls_the_images_of_replaced_instances(self):
        def change(*actions, image="docker:grafana/grafana:2@sha256:b"):
            return {"actions": list(actions), "after": {"image": image}}

        run = mock.Mock(return_value=result())
        with mock.patch.object(reconcile, "run", run):
            reconcile.pull_images(
                {
                    "incus_instance.new": change("create"),
                    "incus_instance.changed": change("update"),
                    "incus_instance.other": change("delete", "create", image="a:b"),
                    "incus_instance.removed": {"actions": ["delete"], "after": None},
                    "incus_storage_volume.data": change("delete", "create"),
                }
            )
            self.assertEqual(run.call_count, 0)
            reconcile.pull_images(
                {"incus_instance.grafana": change("delete", "create")}
            )
        commands = [call.args for call in run.call_args_list]
        self.assertEqual(
            [command[1] for command in commands], ["delete", "query", "delete"]
        )
        source = json.loads(commands[1][commands[1].index("--data") + 1])["source"]
        self.assertEqual(source["server"], "https://docker.io")
        self.assertEqual(source["alias"], "grafana/grafana:2@sha256:b")

    def test_a_failed_pull_changes_nothing(self):
        plan = {
            "resource_changes": [
                {
                    "address": "incus_instance.grafana",
                    "change": {
                        "actions": ["delete", "create"],
                        "before": {"image": "docker:a"},
                        "after": {"image": "docker:b"},
                    },
                }
            ]
        }
        seen = {"commit": "one", "created": set(), "upgraded": set()}
        with (
            mock.patch.object(reconcile, "planned", return_value=json.dumps(plan)),
            mock.patch.object(reconcile, "deletions", return_value=[]),
            mock.patch.object(reconcile, "pull_images", side_effect=RuntimeError),
            mock.patch.object(reconcile, "snapshot") as snapshot,
            mock.patch.object(reconcile, "tofu") as tofu,
            self.assertRaises(RuntimeError),
        ):
            reconcile.apply("platform", (), seen)
        snapshot.assert_not_called()
        tofu.assert_not_called()
        # Without upgraded data, the failure is rolled back and not left as it is.
        self.assertEqual(seen["upgraded"], set())

    def test_waits_for_a_router_deploy(self):
        run = mock.Mock(
            side_effect=[result("python3\0/etc/deploy.py\0"), result("sleep")]
        )
        with (
            mock.patch.object(reconcile, "run", run),
            mock.patch.object(reconcile, "HEALTH_INTERVAL", 0),
        ):
            reconcile.wait_for_router(["incus_instance.whoami"])
            self.assertEqual(run.call_count, 0)
            reconcile.wait_for_router(["incus_instance.netops_deploy"])
            self.assertEqual(run.call_count, 2)


if __name__ == "__main__":
    unittest.main()
