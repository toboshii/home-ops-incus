#!/usr/bin/env python3
"""Compares baka with the newest home-ops-incus commit on main that passed CI. Changes nothing yet."""

import difflib
import hashlib
import json
import os
import re
import subprocess
import sys
import time
import traceback
import urllib.request
from http.client import HTTPException
from pathlib import Path

REPO = "toboshii/home-ops-incus"
GIT_URL = f"https://github.com/{REPO}.git"
API_URL = f"https://api.github.com/repos/{REPO}"
NTFY_URL = "http://10.100.0.20:8080/homeops"
SECRETS_FILE = os.environ.get("SECRETS_FILE", "")
STATE = Path("/var/lib/homeops-deploy")
CURRENT_SYSTEM = Path("/run/current-system")
# In the order they are applied. Pocket ID runs on the platform.
STACKS = {
    "tailscale": ("infrastructure/tailscale", "infrastructure"),
    "incus": ("infrastructure/incus", "infrastructure"),
    "cloudflare": ("infrastructure/cloudflare", "infrastructure"),
    "platform": ("platform", "platform"),
    "pocketid": ("infrastructure/pocketid", "infrastructure"),
}
CHECK_INTERVAL = 3600
FAILING_AFTER = 900


def read(name):
    try:
        return (STATE / name).read_text().strip()
    except FileNotFoundError:
        return ""


def write(name, text):
    """Replaces the file at once, so a crash never leaves half of it."""
    new = STATE / f"{name}.new"
    new.write_text(f"{text}\n")
    new.replace(STATE / name)


def age(name):
    """Seconds since the file changed, or None without the file."""
    try:
        return time.time() - (STATE / name).stat().st_mtime
    except FileNotFoundError:
        return None


def run(*command, ok=(0,), **options):
    """Returns the result. An unexpected exit code raises an error with the output."""
    result = subprocess.run(
        command,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        errors="replace",
        check=False,
        **options,
    )
    if result.returncode not in ok:
        output = f"{result.stdout}\n{result.stderr}".strip()
        raise RuntimeError(f"{command[-1]} exited {result.returncode}\n{output}")
    return result


def load_secrets():
    result = run("sops", "decrypt", "--output-type", "json", SECRETS_FILE)
    return json.loads(result.stdout)


def redact(text, secrets):
    """OpenTofu hides values marked as sensitive. This also covers error messages."""
    lines = {line for value in secrets.values() for line in str(value).splitlines()}
    for line in sorted(lines, key=len, reverse=True):
        if len(line) >= 8:
            text = text.replace(line, "[redacted]")
    return text


def http(url, token, data=None, headers=None, timeout=30):
    request = urllib.request.Request(url, data, headers or {})
    request.add_unredirected_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def notify(secrets, priority, title, message, attachment="", commit="main"):
    headers = {
        "Priority": priority,
        "Title": title,
        "Click": f"https://github.com/{REPO}/commit/{commit}",
    }
    data = message.encode()
    if attachment:
        headers["Message"] = message.replace("\n", "\\n")
        headers["Filename"] = "details.txt"
        data = attachment.encode()
    try:
        http(NTFY_URL, secrets["NTFY_HOMEOPS_TOKEN"], data, headers, timeout=10)
    except (OSError, HTTPException, ValueError, KeyError) as error:
        print(f"Could not send the notification: {error}")
        return False
    return True


def report(secrets, commit, state, description):
    """Sets the commit status, which also works while ntfy is down."""
    status = {"context": "baka", "state": state, "description": description[:140]}
    token = secrets["HOMEOPS_DEPLOY_GITHUB_TOKEN"]
    http(f"{API_URL}/statuses/{commit}", token, json.dumps(status).encode())


def git(*args, **options):
    return run("git", "-C", STATE / "repo", *args, **options).stdout.strip()


def fetch(token):
    """Returns the newest commit on main."""
    run("git", "init", "--quiet", STATE / "repo")
    # Runs never overlap, so a lock is always left over from a stopped run.
    for lock in (STATE / "repo/.git").rglob("*.lock"):
        lock.unlink()
    helper = "!f() { echo username=x-access-token; echo password=$GITHUB_TOKEN; }; f"
    git(
        *("-c", f"credential.helper={helper}", "fetch", "--quiet"),
        *(GIT_URL, "+main:refs/remotes/origin/main"),
        env={**os.environ, "GITHUB_TOKEN": token},
        timeout=120,
    )
    return git("rev-parse", "origin/main")


def passed_ci(token, commit):
    query = f"head_sha={commit}&branch=main&event=push&status=success&per_page=1"
    url = f"{API_URL}/actions/workflows/checks.yml/runs?{query}"
    return json.loads(http(url, token))["total_count"] > 0


def tool(directory, *command, ok=(0,)):
    """Runs a command in the development shell of the checkout."""
    return run(
        *("nix", "develop", STATE / "repo", "--command"),
        *("env", "INCUS_REMOTE=local", "INCUS_PROJECT=homelab"),
        *command,
        cwd=STATE / "repo" / directory,
        ok=ok,
        timeout=900,
    )


def check_host():
    flake = f"{STATE}/repo#nixosConfigurations.baka.config.system.build.toplevel"
    new = run(
        "nix", "build", "--no-link", "--print-out-paths", flake, timeout=1800
    ).stdout.strip()
    current = CURRENT_SYSTEM.resolve()
    if str(current) == new:
        return None
    packages = run("nix", "store", "diff-closures", current, new).stdout
    # Exit code 2 also means a broken link, which both systems can have.
    files = run("diff", "-ru", f"{current}/etc", f"{new}/etc", ok=(0, 1, 2)).stdout
    return "new system configuration", f"{packages}\n{files}"


def check_images(resources):
    """The provider never reads the image back."""
    for resource in resources:
        if resource["type"] != "incus_instance":
            continue
        values = resource["values"]
        name, project = values["name"], values["project"] or "default"
        digest = re.search(r"sha256:[0-9a-f]{64}", values["image"] or "")
        url = f"/1.0/instances/{name}?project={project}"
        live = json.loads(run("incus", "query", url).stdout)["config"]
        if digest and digest[0] not in live.get("image.id", digest[0]):
            yield f"{name} runs {live['image.id']} instead of {digest[0]}"


def check_files(resources):
    """The provider never reads the files in a volume back."""
    for resource in resources:
        if resource["type"] != "incus_storage_volume":
            continue
        values = resource["values"]
        sensitive = resource.get("sensitive_values", {}).get("file")
        for index, file in enumerate(values.get("file") or []):
            if file.get("content") is None:
                continue
            path = f"{values['name']}{file['target_path']}"
            result = run(
                *("incus", "storage", "volume", "file", "pull", "--quiet"),
                *("--project", values["project"] or "default", values["pool"]),
                *(path, "-"),
                ok=(0, 1),
            )
            if result.returncode:
                if "not found" not in result.stderr.lower():
                    raise RuntimeError(f"Could not read {path}\n{result.stderr}")
                yield f"{path} is missing"
            elif result.stdout != file["content"]:
                hidden = sensitive is True or (sensitive and sensitive[index])
                yield f"{path} changed" + (
                    " (content hidden)"
                    if hidden
                    else "\n"
                    + "\n".join(
                        difflib.unified_diff(
                            file["content"].splitlines(),
                            result.stdout.splitlines(),
                            "main",
                            "baka",
                            lineterm="",
                        )
                    )
                )


def check_stack(name):
    directory, scope = STACKS[name]
    data = STATE / "tofu" / name
    data.mkdir(parents=True, exist_ok=True)
    tofu = (
        *("env", f"TF_DATA_DIR={data}", "secretspec", "run", "-P", "production"),
        *("-S", scope, "--", "tofu"),
    )
    tool(
        *(directory, *tofu, "init", "-input=false", "-lockfile=readonly"),
        *("-reconfigure", "-no-color"),
    )
    plan = tool(
        *(directory, *tofu, "plan", "-input=false", "-no-color", "-concise"),
        *("-lock-timeout=5m", "-detailed-exitcode"),
        ok=(0, 2),
    )
    summary, details = [], []
    if plan.returncode == 2:
        found = re.search(r"^Plan: (.*)\.$", plan.stdout, re.MULTILINE)
        summary.append(found[1] if found else "output changes")
        details.append(plan.stdout)
    if name in ("incus", "platform"):
        state = json.loads(tool(directory, *tofu, "show", "-json").stdout)
        resources = state["values"]["root_module"].get("resources", [])
        hidden = [*check_images(resources), *check_files(resources)]
        summary += [line.splitlines()[0] for line in hidden]
        details += hidden
    return (", ".join(summary), "\n".join(details)) if summary else None


def reconcile(secrets):
    token = secrets["HOMEOPS_DEPLOY_GITHUB_TOKEN"]
    newest = fetch(token)
    commit = read("commit")
    if newest != commit and passed_ci(token, newest):
        commit = newest
    if not commit:
        return
    checked = age("checked")
    merged = commit != read("commit")
    if not merged and checked is not None and checked < CHECK_INTERVAL:
        return
    git("checkout", "--quiet", "--force", "--detach", commit)

    results = {"host": check_host(), **{name: check_stack(name) for name in STACKS}}
    differences = {name: result for name, result in results.items() if result}
    message = "\n".join(f"{name}: {line}" for name, (line, _) in differences.items())
    details = "\n\n".join(
        f"===== {name} =====\n{text.strip()}" for name, (_, text) in differences.items()
    )
    message, details = redact(message, secrets), redact(details, secrets)
    print(message or "baka matches main")

    known = read("known")
    found = hashlib.sha256(details.encode()).hexdigest() if differences else ""
    sent = True
    if differences and found != known:
        title = "Merged changes are not applied" if merged else "baka differs from main"
        sent = notify(secrets, "default", title, message, details, commit)
    elif known and not differences:
        sent = notify(
            secrets, "low", "baka matches main", f"Checked {commit[:7]}", "", commit
        )
    if merged or found != known:
        report(
            secrets,
            commit,
            "pending" if differences else "success",
            f"Not applied: {', '.join(differences)}" if differences else "Applied",
        )
    write("commit", commit)
    if sent:
        write("known", found)
        write("checked", "")


def main():
    """Reports runs that keep failing, and their recovery."""
    secrets = {}
    try:
        secrets = load_secrets()
        reconcile(secrets)
    except Exception:  # noqa: BLE001
        error = redact(traceback.format_exc(), secrets)
        print(error)
        failing = age("failing")
        if failing is None:
            write("failing", "")
        elif (
            failing >= FAILING_AFTER
            and age("failing-notified") is None
            and notify(
                secrets,
                "high",
                "baka cannot be compared with main",
                error.strip().splitlines()[-1][:300],
                error,
            )
        ):
            write("failing-notified", "")
        return 1
    (STATE / "failing").unlink(missing_ok=True)
    if age("failing-notified") is not None and notify(
        secrets, "default", "baka can be compared with main again", "Checks work again."
    ):
        (STATE / "failing-notified").unlink()
    return 0


if __name__ == "__main__":
    sys.exit(main())
