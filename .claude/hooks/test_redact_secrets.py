import importlib.util
import json
import subprocess
import unittest
from pathlib import Path

HOOK = Path(__file__).with_name("redact-secrets.py")
spec = importlib.util.spec_from_file_location("redact_secrets", HOOK)
hook = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hook)

FILTER = ".claude/hooks/redact-secrets.py --filter"


class DenialTest(unittest.TestCase):
    def test_denied(self):
        for command in (
            "incus config show",
            "incus config show grafana --expanded",
            "incus --project homelab config show grafana",
            "/usr/bin/incus config show",
            "INCUS_PROJECT=homelab incus config show grafana",
            "cd platform && incus config show | grep limits",
            "x=$(incus config show)",
            "for i in a b; do incus config show $i; done",
            "sh -c 'incus config show'",
            "incus config get acme.provider.environment",
            f"incus config get grafana environment.GF_X | {FILTER}",
            "incus list -c n,environment.GF_X",
            "incus query /1.0",
            "incus query '/1.0/instances?recursion=1' | jq .",
            "incus list --format json",
            "incus list -f yaml",
            "incus profile show homelab",
            "incus admin init --dump",
            "incus exec grafana -- env",
            "incus exec grafana -- cat /proc/1/environ",
            "ssh root@baka incus config show",
            "ssh root@baka 'incus config show'",
            "rtk ssh root@baka incus config show",
            "rtk bypass incus config show",
            f"incus config show | {FILTER}; incus config show grafana",
            f"incus config show | tee raw | {FILTER}",
            "sops decrypt secrets/production.sops.env",
            "rtk sops -d secrets/production.sops.env",
            "secretspec get -P production DOMAIN",
            "secretspec run -P production -S platform -- tofu show -json x.tfplan",
            "secretspec run -P production -S platform -- tofu state pull",
            "secretspec run -P production -S platform -- tofu state show incus_instance.grafana",
            "secretspec run -P production -S platform -- env",
            "echo grafana | xargs incus config show",
        ):
            with self.subTest(command):
                self.assertIsNotNone(hook.denial(command))

    def test_allowed(self):
        for command in (
            f"incus config show | {FILTER}",
            f"incus config show 2>&1 | {FILTER} | grep limits",
            f"ssh root@baka 'incus config show' | {FILTER}",
            f"incus list --format json | {FILTER} | jq '.[].config'",
            "incus list",
            "incus info grafana",
            "incus config get grafana limits.memory",
            "incus config device show grafana",
            "incus config trust list",
            "incus exec grafana -- ls /etc",
            "incus exec postgres -- pg_isready",
            "rg 'environment' platform",
            "secretspec run -P production -S platform -- tofu plan -input=false",
            "rtk git commit -m 'fix(platform): stop incus config show leaks'",
        ):
            with self.subTest(command):
                self.assertIsNone(hook.denial(command))


class RedactTest(unittest.TestCase):
    def test_yaml(self):
        self.assertEqual(
            hook.redact(
                "config:\n  acme.provider.environment: CF=FAKE\n  environment.CERT: |-\n    FAKE\n\n    FAKE\n"
                "  limits.memory: 1GiB\ndevices:\n  eth0:\n    type: nic\n"
            ),
            "config:\n  acme.provider.environment: [redacted]\n  environment.CERT: [redacted]\n"
            "  limits.memory: 1GiB\ndevices:\n  eth0:\n    type: nic\n",
        )

    def test_json(self):
        config = {
            "environment.A": 'FA"KE\n',
            "acme.provider.environment": "FAKE",
            "limits.cpu": "1",
        }
        expected = {
            "environment.A": "[redacted]",
            "acme.provider.environment": "[redacted]",
            "limits.cpu": "1",
        }
        for indent in (None, 2):
            self.assertEqual(
                json.loads(hook.redact(json.dumps(config, indent=indent))), expected
            )

    def test_tofu(self):
        self.assertEqual(
            hook.redact(
                '~ "environment.A" = "FAKE" -> "FAKE"\n  "limits.cpu" = "1" -> "2"\n'
            ),
            '~ "environment.A" = "[redacted]"\n  "limits.cpu" = "1" -> "2"\n',
        )

    def test_env(self):
        self.assertEqual(
            hook.redact("PATH=/bin\nGF_ADMIN_PASSWORD=FAKE\nCF_DNS_API_TOKEN=FAKE\n"),
            "PATH=/bin\nGF_ADMIN_PASSWORD=[redacted]\nCF_DNS_API_TOKEN=[redacted]\n",
        )
        self.assertEqual(
            hook.redact("PATH=/bin\0A_TOKEN=FAKE\0B=1"),
            "PATH=/bin\0A_TOKEN=[redacted]\0B=1",
        )


class HookTest(unittest.TestCase):
    def run_hook(self, event):
        output = subprocess.run(
            [HOOK], input=json.dumps(event), capture_output=True, text=True, check=True
        ).stdout
        return json.loads(output)["hookSpecificOutput"] if output else None

    def test_pre(self):
        event = {
            "hook_event_name": "PreToolUse",
            "tool_input": {"command": "incus config show"},
        }
        self.assertEqual(self.run_hook(event)["permissionDecision"], "deny")
        event["tool_input"]["command"] = "incus list"
        self.assertIsNone(self.run_hook(event))

    def test_post(self):
        response = {
            "stdout": "  environment.A: FAKE\n",
            "stderr": "",
            "interrupted": False,
            "isImage": False,
        }
        event = {
            "hook_event_name": "PostToolUse",
            "tool_input": {"command": "./script"},
            "tool_response": response,
        }
        self.assertEqual(
            self.run_hook(event)["updatedToolOutput"],
            response | {"stdout": "  environment.A: [redacted]\n"},
        )

    def test_antigravity(self):
        call = {"name": "run_command", "args": {"CommandLine": "incus list"}}
        self.assertEqual(hook.antigravity({"toolCall": call}), {})
        self.assertEqual(hook.antigravity({"toolCall": call, "result": "ok"}), {})
        self.assertEqual(
            hook.antigravity({"toolCall": call, "result": "  environment.A: FAKE\n"}),
            {"overwriteResult": "  environment.A: [redacted]\n"},
        )
        call["args"]["CommandLine"] = "incus config show"
        self.assertEqual(hook.antigravity({"toolCall": call})["decision"], "deny")


if __name__ == "__main__":
    unittest.main()
