#!/usr/bin/env python3
"""Claude Code and Antigravity hook. With --filter, redacts stdin: incus config show | redact-secrets.py --filter"""

import json
import re
import sys

KEY = r"(?:acme\.provider\.environment|(?:environment|user|cloud-init|systemd\.credential(?:-binary)?)\.[\w.-]+)"
NAME = r"(?:TF_VAR_\w+|[A-Z0-9_]*(?:PASS|SECRET|TOKEN|KEY|HASH|DATABASE_URL|AUTH_USERS)[A-Z0-9_]*)"
STRING = r'"(?:\\.|[^"\\])*"'
REDACTIONS = [
    # JSON and OpenTofu, then YAML with its continuation lines, then env output.
    (rf'("{KEY}"\s*[:=]\s*){STRING}(?:\s*->\s*{STRING})?', r'\1"[redacted]"'),
    (
        rf"(?m)^(([ \t]*){KEY}:)[^\n]*(?:\n(?:\2[ \t]+[^\n]*|[ \t]*(?=\n)))*",
        r"\1 [redacted]",
    ),
    (rf"(?m)(^|\0)((?:export )?{NAME}=)(?!\"?\$)[^\n\0]+", r"\1\2[redacted]"),
]

# Where a command can start, including inside ssh and quotes.
START = (
    r"(?:^|[;&|({`'\"\n]|\b(?:ssh|sudo|timeout|xargs|nix|secretspec\s+run)\s(?:[^;&|\n]*?\s)?"
    r"|\b(?:rtk|bypass|command|exec|time|do|then|else)\s|\w=\S*\s)\s*"
)
ARGS = r"[^;&|\n]*?"
INCUS = rf"{START}(?:\S*/)?incus\s{ARGS}"
# The output names its secrets, so the filter can redact them.
DUMP = (
    rf"{INCUS}\b(?:(?:config|profile|snapshot)(?!\s+(?:device|trust|metadata|template)\b)\s{ARGS}\bshow\b"
    rf"|query\b|admin\s+(?:init|sql)\b|(?:list|ls)\b{ARGS}\b(?:json|yaml)\b"
    rf"|exec\b{ARGS}(?:\benv\b|\bprintenv\b|/environ\b))"
    rf"|{START}tofu\s{ARGS}\bshow\b"
)
FILTERED = r"(?:[^;&|\n]|2>&1)*\|\s*\S*redact-secrets\.py --filter"
# The output is the bare secret, or does not name it.
BARE = (
    rf"{INCUS}\b(?:get|list|ls)\b{ARGS}\b{KEY}"
    rf"|{START}sops\s{ARGS}(?:\bdecrypt\b|\s?-d\b|--decrypt\b|\bexec-)"
    rf"|{START}secretspec\s+(?:(?:get|export)\b|run\s{ARGS}\s(?:env|printenv)\b)"
    rf"|{START}tofu\s{ARGS}(?:\bshow\b{ARGS}-json\b|\bstate\s+pull\b|\boutput\b{ARGS}-(?:json|raw)\b)"
)


def redact(text):
    for pattern, replacement in REDACTIONS:
        text = re.sub(pattern, replacement, text)
    return text


def denial(command):
    if re.search(BARE, command):
        return "This prints a secret. Ask the user to run it."
    if re.search(rf"(?:{DUMP})(?!{FILTERED})", command):
        return (
            "This prints secrets. Pipe it straight into the filter, then into anything else: "
            f"incus config show | {__file__} --filter"
        )
    return None


def antigravity(event):
    if "result" in event:
        redacted = redact(event["result"])
        return {} if redacted == event["result"] else {"overwriteResult": redacted}
    reason = denial(event["toolCall"]["args"].get("CommandLine", ""))
    return {"decision": "deny", "reason": reason} if reason else {}


def main():
    if sys.argv[1:] == ["--filter"]:
        sys.stdout.write(redact(sys.stdin.read()))
        return
    event = json.load(sys.stdin)
    if "toolCall" in event:
        print(json.dumps(antigravity(event)))
        return
    output = {"hookEventName": event["hook_event_name"]}
    if event["hook_event_name"] == "PreToolUse":
        reason = denial(event["tool_input"].get("command", ""))
        if not reason:
            return
        output |= {"permissionDecision": "deny", "permissionDecisionReason": reason}
    else:
        response = event["tool_response"]
        redacted = response | {
            key: redact(response[key]) for key in ("stdout", "stderr")
        }
        if redacted == response:
            return
        output["updatedToolOutput"] = redacted
    print(json.dumps({"hookSpecificOutput": output}))


if __name__ == "__main__":
    main()
