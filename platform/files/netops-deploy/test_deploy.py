"""Runs deploy.py and run against a real git repository, a fake nix and local GitHub and ntfy servers."""

import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

import deploy

HERE = Path(__file__).parent

# Logs the task and prints and returns what the test chose.
FAKE_NIX = """#!/bin/sh
for task; do :; done
echo "$task" >>"$FAKE/tasks"
[ ! -e "$FAKE/$task.kill" ] || kill -9 "$PPID" $$
[ ! -e "$FAKE/$task.out" ] || cat "$FAKE/$task.out"
exit "$(cat "$FAKE/$task.code" 2>/dev/null || echo 0)"
"""


class Server(BaseHTTPRequestHandler):
    def do_GET(self):
        self.server.test.github_requests.append(self.headers["Authorization"])
        test = self.server.test
        self.answer({"total_count": int(test.ci_passed)})
        test.ci_passed = test.ci_passed or test.ci_passes_later

    def do_POST(self):
        test = self.server.test
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        if self.path == "/ntfy":
            if test.ntfy_works:
                test.sent.append((self.headers["Priority"], self.headers["Title"]))
                test.messages.append((body, self.headers["Click"]))
                test.ntfy_tokens.add(self.headers["Authorization"])
            self.answer({}, 200 if test.ntfy_works else 500)
        else:
            if test.github_works:
                test.statuses.append(json.loads(body)["state"])
            self.answer({}, 201 if test.github_works else 500)

    def answer(self, data, code=200):
        self.send_response(code)
        self.end_headers()
        self.wfile.write(json.dumps(data).encode())

    def log_message(self, *_):
        pass


class Case(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.state = self.root / "state"
        self.fake = self.root / "fake"
        self.origin = self.root / "origin"
        self.secrets = self.root / "secrets"
        for path in (self.state, self.fake, self.secrets):
            path.mkdir()
        for name in ("github_token", "ntfy_token", "ssh_key"):
            (self.secrets / name).write_text(f"fake-{name}\n")
        self.program("nix", FAKE_NIX)

        self.ci_passed = self.ntfy_works = self.github_works = True
        self.ci_passes_later = False
        self.sent, self.messages, self.statuses = [], [], []
        self.github_requests, self.ntfy_tokens = [], set()
        server = ThreadingHTTPServer(("127.0.0.1", 0), Server)
        server.test = self
        threading.Thread(target=server.serve_forever, args=(0.01,), daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.url = f"http://127.0.0.1:{server.server_port}"

        environment = {
            "FAKE": str(self.fake),
            "PATH": f"{self.fake}:{os.environ['PATH']}",
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_SYSTEM": "/dev/null",
        }
        for name in ("AUTHOR", "COMMITTER"):
            environment[f"GIT_{name}_NAME"] = "test"
            environment[f"GIT_{name}_EMAIL"] = "test@example.invalid"
        for patch in (
            mock.patch.dict(os.environ, environment),
            mock.patch.multiple(
                deploy,
                GIT_URL=str(self.origin),
                API_URL=f"{self.url}/github",
                NTFY_URL=f"{self.url}/ntfy",
                SECRETS=self.secrets,
                STATE=self.state,
            ),
            mock.patch("time.sleep"),
        ):
            patch.start()
            self.addCleanup(patch.stop)

        subprocess.run(["git", "init", "-q", "-b", "main", self.origin], check=True)
        self.commit = self.merge()

    def program(self, name, text):
        (self.fake / name).write_text(text)
        (self.fake / name).chmod(0o755)

    def merge(self, *options):
        git = ["git", "-C", self.origin]
        command = ["commit", "-q", "--allow-empty", "-m", str(time.time_ns())]
        subprocess.run([*git, *command, *options], check=True)
        return subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip()

    def returns(self, task, code, out=""):
        (self.fake / f"{task}.code").write_text(str(code))
        (self.fake / f"{task}.out").write_text(out)

    def run_once(self, webhook=False):
        """Returns the exit code and the tasks and notifications of one run."""
        self.sent.clear()
        (self.fake / "tasks").write_text("")
        self.log = io.StringIO()
        with (
            contextlib.redirect_stdout(self.log),
            contextlib.redirect_stderr(self.log),
        ):
            code = deploy.main(webhook)
        return code, (self.fake / "tasks").read_text().split(), list(self.sent)

    def handled(self):
        return deploy.read("handled")

    def make_older(self, name, seconds):
        old = time.time() - seconds
        os.utime(self.state / name, (old, old))


APPLIED = ("low", "Applied to the router")
FLASHING = ("default", "Flashing the router")
FLASHED = ("default", "Flashed the router")
FAILED = ("high", "Failed, refused or rolled back: check the router")
INTERRUPTED = ("high", "Flash interrupted: check the router")
RETRYING = ("default", "Router not changed, retrying")
REWRITTEN = ("high", "Not applied: main was rewritten")
FAILING = ("high", "Router deploys failing for 30 minutes")
WORKING = ("default", "Router deploys work again")
DRIFTED = ("default", "Router configuration drifted")
DRIFT_GONE = ("low", "Router drift is gone")


class DeployTest(Case):
    def test_applied_once(self):
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED]))
        self.assertEqual(self.handled(), self.commit)
        self.assertEqual(self.statuses, ["success"])
        click = f"https://github.com/toboshii/home-netops/commit/{self.commit}"
        self.assertEqual(self.messages, [(f"home-netops {self.commit[:7]}", click)])
        self.assertEqual(self.ntfy_tokens, {"Bearer fake-ntfy_token"})
        self.assertEqual(self.github_requests, ["Bearer fake-github_token"])
        self.assertEqual(self.run_once(), (0, ["drift"], []))
        self.assertEqual(self.run_once(), (0, [], []))

    def test_state_of_the_shell_version(self):
        self.run_once()
        (self.state / "handled").write_text(f"{self.commit}\n")
        self.assertEqual(self.run_once(), (0, ["drift"], []))
        self.commit = self.merge()
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED]))

    def test_needs_flash(self):
        self.returns("apply", 3)
        self.assertEqual(self.run_once(), (0, ["apply", "deploy"], [FLASHING, FLASHED]))
        self.assertEqual(self.statuses, ["success"])
        self.assertEqual(self.run_once(), (0, ["drift"], []))

    def test_failed_apply_not_retried(self):
        self.returns("apply", 4)
        self.assertEqual(self.run_once(), (0, ["apply"], [FAILED]))
        self.assertEqual(self.statuses, ["failure"])
        self.assertEqual(self.run_once(), (0, ["drift"], []))

    def test_failed_flash_not_retried(self):
        self.returns("apply", 3)
        self.returns("deploy", 4)
        self.assertEqual(self.run_once(), (0, ["apply", "deploy"], [FLASHING, FAILED]))
        self.assertEqual(self.statuses, ["failure"])
        self.assertEqual(self.run_once(), (0, ["drift"], []))

    def test_router_unreachable(self):
        self.returns("apply", 1)
        self.assertEqual(self.run_once(), (0, ["apply"], [RETRYING]))
        self.assertEqual(self.run_once(), (0, ["apply"], []))
        self.assertEqual(self.statuses, ["pending", "pending"])
        self.returns("apply", 0)
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED]))

    def test_flash_that_changed_nothing_is_retried(self):
        self.returns("apply", 3)
        self.returns("deploy", 1)
        self.assertEqual(
            self.run_once(), (0, ["apply", "deploy"], [FLASHING, RETRYING])
        )
        self.assertEqual(self.run_once(), (0, ["apply", "deploy"], []))
        self.returns("deploy", 0)
        self.assertEqual(self.run_once(), (0, ["apply", "deploy"], [FLASHED]))

    def test_rewritten_main(self):
        self.run_once()
        self.commit = self.merge("--amend")
        self.assertEqual(self.run_once(), (0, [], [REWRITTEN]))
        self.assertEqual(self.statuses, ["success", "failure"])
        self.assertEqual(self.run_once(), (0, ["drift"], []))

    def test_ci_not_finished(self):
        self.ci_passed = False
        self.assertEqual(self.run_once(), (0, [], []))
        self.ci_passed = True
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED]))
        self.merge()
        self.ci_passed = False
        self.assertEqual(self.run_once(), (0, ["drift"], []))

    def test_webhook_before_ci_is_listed(self):
        self.ci_passed = False
        self.ci_passes_later = True
        self.assertEqual(self.run_once(webhook=True), (0, ["apply"], [APPLIED]))
        self.assertEqual(len(self.github_requests), 2)

    def test_webhook_without_passed_ci(self):
        self.ci_passed = False
        with mock.patch.object(deploy, "CI_TIMEOUT", 0.1):
            self.assertEqual(self.run_once(webhook=True), (0, [], []))
        self.assertGreater(len(self.github_requests), 1)

    def test_failing_ntfy(self):
        self.ntfy_works = False
        self.returns("apply", 1)
        self.assertEqual(self.run_once(), (0, ["apply"], []))
        self.ntfy_works = True
        self.assertEqual(self.run_once(), (0, ["apply"], [RETRYING]))
        self.ntfy_works = False
        self.returns("apply", 3)
        self.assertEqual(self.run_once(), (0, ["apply", "deploy"], []))
        self.assertEqual(self.statuses[-1], "success")
        self.ntfy_works = True
        self.assertEqual(self.run_once(), (0, ["drift"], []))

    def test_lost_report(self):
        self.github_works = False
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED]))
        self.assertEqual(self.log.getvalue().count("Could not report the result"), 6)
        self.assertEqual(self.run_once(), (0, ["drift"], []))

    def test_failing_runs(self):
        with mock.patch.object(deploy, "GIT_URL", str(self.root / "missing")):
            self.assertEqual(self.run_once(), (1, [], []))
            self.make_older("failing", 1700)
            self.assertEqual(self.run_once(), (1, [], []))
            self.make_older("failing", 1900)
            self.ntfy_works = False
            self.assertEqual(self.run_once(), (1, [], []))
            self.ntfy_works = True
            self.assertEqual(self.run_once(), (1, [], [FAILING]))
            self.assertEqual(self.run_once(), (1, [], []))
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED, WORKING]))
        self.assertEqual(self.run_once(), (0, ["drift"], []))


class DriftTest(Case):
    def setUp(self):
        super().setUp()
        self.run_once()
        self.messages.clear()

    def next_hour(self):
        if (self.state / "drift-checked").exists():
            self.make_older("drift-checked", 3700)
        return self.run_once()

    def test_appears_changes_and_clears(self):
        self.returns("drift", 5, "/etc/b\n/etc/a\n/etc/a\n")
        self.assertEqual(self.next_hour(), (0, ["drift", "drift-diff"], [DRIFTED]))
        self.assertEqual(self.messages[-1][0], "/etc/a\n/etc/b")
        self.assertEqual(self.run_once(), (0, [], []))
        self.returns("drift", 5, "/etc/a\n/etc/b\n")
        self.assertEqual(self.next_hour(), (0, ["drift"], []))
        self.returns("drift", 5, "/etc/a\n")
        self.assertEqual(self.next_hour(), (0, ["drift", "drift-diff"], [DRIFTED]))
        self.returns("drift", 0)
        self.assertEqual(self.next_hour(), (0, ["drift"], [DRIFT_GONE]))
        self.assertEqual(self.next_hour(), (0, ["drift"], []))

    def test_diff(self):
        self.returns("drift", 5, "/etc/a\n")
        self.returns("drift-diff", 5, "-old\n+new\n")
        self.next_hour()
        self.assertEqual(self.messages[-1][0], "/etc/a\n\n-old\n+new")
        self.assertEqual(deploy.read("drift"), "/etc/a")

    def test_diff_fails(self):
        self.returns("drift", 5, "/etc/a\n")
        self.returns("drift-diff", 1, "half a diff\n")
        self.assertEqual(self.next_hour(), (0, ["drift", "drift-diff"], [DRIFTED]))
        self.assertEqual(self.messages[-1][0], "/etc/a")

    def test_could_not_check(self):
        self.returns("drift", 5, "/etc/a\n")
        self.next_hour()
        self.returns("drift", 1, "/etc/b\n")
        self.assertEqual(self.next_hour(), (0, ["drift"], []))
        self.assertIn("Could not check for drift", self.log.getvalue())
        self.assertEqual(deploy.read("drift"), "/etc/a")

    def test_failing_ntfy(self):
        self.ntfy_works = False
        self.returns("drift", 5, "/etc/a\n")
        self.assertEqual(self.next_hour(), (0, ["drift", "drift-diff"], []))
        self.ntfy_works = True
        self.assertEqual(self.next_hour(), (0, ["drift", "drift-diff"], [DRIFTED]))
        self.ntfy_works = False
        self.returns("drift", 0)
        self.assertEqual(self.next_hour(), (0, ["drift"], []))
        self.ntfy_works = True
        self.assertEqual(self.next_hour(), (0, ["drift"], [DRIFT_GONE]))

    def test_long_message(self):
        self.returns("drift", 5, "".join(f"/etc/é{i}\n" for i in range(1000)))
        self.assertEqual(self.next_hour(), (0, ["drift", "drift-diff"], [DRIFTED]))
        self.assertLessEqual(len(self.messages[-1][0].encode()), 3000)
        self.assertTrue(self.messages[-1][0].endswith("\n[truncated]"))
        self.assertEqual(self.next_hour(), (0, ["drift"], []))


class RestartTest(Case):
    def stop_during(self, task):
        """Kills deploy.py and the task, like a container that stops."""
        (self.fake / f"{task}.kill").touch()
        code = f"""
import deploy
from pathlib import Path
deploy.GIT_URL = {str(self.origin)!r}
deploy.API_URL = {self.url + "/github"!r}
deploy.NTFY_URL = {self.url + "/ntfy"!r}
deploy.SECRETS = Path({str(self.secrets)!r})
deploy.STATE = Path({str(self.state)!r})
deploy.main()
"""
        result = subprocess.run(
            [sys.executable, "-B", "-c", code],
            cwd=HERE,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, -9)
        (self.fake / f"{task}.kill").unlink()
        self.assertEqual(self.handled(), "")

    def test_during_apply(self):
        self.stop_during("apply")
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED]))

    def test_after_finished_flash(self):
        self.returns("apply", 3)
        self.stop_during("deploy")
        self.returns("apply", 0)
        self.assertEqual(self.run_once(), (0, ["apply"], [FLASHED]))
        self.assertEqual(self.run_once(), (0, ["drift"], []))

    def test_during_flash_never_flashes_again(self):
        self.returns("apply", 3)
        self.stop_during("deploy")
        self.returns("apply", 1)  # The router is still rebooting.
        self.assertEqual(self.run_once(), (0, ["apply"], [RETRYING]))
        self.returns("apply", 3)
        self.assertEqual(self.run_once(), (0, ["apply"], [INTERRUPTED]))
        self.assertEqual(self.statuses[-1], "failure")
        self.assertEqual(self.run_once(), (0, ["drift"], []))
        self.merge()
        self.assertEqual(self.run_once(), (0, ["apply", "deploy"], [FLASHING, FLASHED]))

    def test_killed_flash_never_flashes_again(self):
        self.returns("apply", 3)
        self.returns("deploy", 137)
        self.assertEqual(
            self.run_once(), (0, ["apply", "deploy"], [FLASHING, RETRYING])
        )
        self.assertEqual(self.run_once(), (0, ["apply"], [INTERRUPTED]))

    def test_no_flash_without_a_record(self):
        self.returns("apply", 3)
        (self.state / "flashing.new").mkdir()
        self.assertEqual(self.run_once(), (1, ["apply"], [FLASHING]))

    def test_during_git(self):
        (self.state / "repo/.git").mkdir(parents=True)
        self.ci_passed = False
        self.run_once()
        self.ci_passed = True
        for lock in ("index.lock", "refs/remotes/origin/main.lock"):
            (self.state / "repo/.git" / lock).touch()
        self.merge()
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED]))


class RunTest(Case):
    """Starts run with a fake nix, curl and deploy.py."""

    def setUp(self):
        super().setUp()
        self.log = self.root / "log"
        self.log.touch()
        config = self.root / "config"
        config.mkdir()
        (config / "known_hosts").touch()
        (config / "deploy.py").write_text(
            f"import sys\nopen({str(self.log)!r}, 'a').write(' '.join(['deployed', *sys.argv[1:]]) + '\\n')\n"
        )
        self.deploy = config / "deploy.py"
        self.webhook = self.root / "webhook"
        self.python = self.root / "built/bin/python3"
        self.python.parent.mkdir(parents=True)
        self.python.symlink_to(sys.executable)
        script = (HERE / "run").read_text()
        for old, new in {
            "/etc/netops-deploy-secrets": self.secrets,
            "/etc/netops-deploy": config,
            "/var/lib/netops-deploy": self.state,
            "/nix/var/nix/gcroots": self.root,
            "/run/netops-webhook": self.webhook,
        }.items():
            self.assertIn(old, script)
            script = script.replace(old, str(new))
        self.script = script
        self.program(
            "curl",
            f'#!/bin/sh\necho "$@" >>{self.log}\n[ ! -e "$FAKE/ntfy-down" ]\n',
        )

    def set_nix(self, works):
        """nix build links the fake Python to the path after --out-link."""
        build = f'ln -sfn {self.root}/built "$3"' if works else "exit 1"
        self.program("nix", f'#!/bin/sh\necho "$1" >>{self.log}\n{build}\n')

    def loops(self, count, webhook=True):
        """Stops at the given sleep and returns what was logged. A webhook ends each wait."""
        self.log.write_text("")
        self.webhook.unlink(missing_ok=True)
        touch = f"touch {self.webhook}" if webhook else ""
        self.program(
            "sleep",
            f"""#!/bin/sh
echo loop >>{self.root}/loops
[ "$(wc -l <{self.root}/loops)" -lt {count} ] || kill "$PPID"
{touch}
""",
        )
        (self.root / "loops").write_text("")
        subprocess.run(
            ["sh", "-c", self.script],
            env={**os.environ, "HOME": str(self.root)},
            capture_output=True,
            timeout=60,
            check=True,
        )
        return self.log.read_text()

    def test_python_is_built_once(self):
        self.set_nix(True)
        self.assertEqual(self.loops(2), "build\ndeployed\ndeployed --webhook\n")
        self.set_nix(False)
        self.assertEqual(self.loops(1), "deployed\n")

    def test_runs_without_a_webhook(self):
        self.set_nix(True)
        self.assertEqual(self.loops(300, webhook=False), "build\ndeployed\n")
        self.assertEqual(self.loops(301, webhook=False), "deployed\n" * 2)

    def test_webhook_during_a_run(self):
        self.set_nix(True)
        with self.deploy.open("a") as file:
            file.write(
                f"if len(sys.argv) == 1: open({str(self.webhook)!r}, 'w').close()\n"
            )
        self.assertEqual(
            self.loops(1, webhook=False), "build\ndeployed\ndeployed --webhook\n"
        )

    def test_python_missing(self):
        self.set_nix(False)
        (self.fake / "ntfy-down").touch()
        self.assertEqual(self.loops(2).count("Router deploys are not running"), 2)
        (self.fake / "ntfy-down").unlink()
        self.assertEqual(self.loops(2).count("Router deploys are not running"), 1)
        self.assertEqual(self.loops(2), "build\n" * 2)
        # A restart with Python reports the recovery.
        self.program("nix", FAKE_NIX)
        self.assertEqual(self.run_once(), (0, ["apply"], [APPLIED, WORKING]))

    def test_python_broken(self):
        self.set_nix(True)
        self.python.unlink()
        self.program("broken-python", "#!/bin/sh\nexit 1\n")
        self.python.symlink_to(self.fake / "broken-python")
        self.assertIn("Router deploys are not running", self.loops(1))


if __name__ == "__main__":
    unittest.main()
