#!/usr/bin/env python3
"""Applies the newest home-netops commit on main to the router, once its CI has passed."""

import json
import os
import subprocess
import sys
import time
import traceback
import urllib.request
from http.client import HTTPException
from pathlib import Path

REPO = "toboshii/home-netops"
GIT_URL = f"https://github.com/{REPO}.git"
API_URL = f"https://api.github.com/repos/{REPO}"
NTFY_URL = "http://ntfy.homelab.internal:8080/netops"
SECRETS = Path("/etc/netops-deploy-secrets")
STATE = Path("/var/lib/netops-deploy")
HTTP_ERRORS = (OSError, HTTPException, ValueError)
CI_TIMEOUT = 60
CI_INTERVAL = 5


def read(name):
    try:
        return (STATE / name).read_text().strip()
    except FileNotFoundError:
        return ""


def write(name, text):
    """Replaces the file at once, so a restart never leaves half of it."""
    new = STATE / f"{name}.new"
    with new.open("w") as file:
        file.write(f"{text}\n")
        file.flush()
        os.fsync(file.fileno())
    new.replace(STATE / name)


def remove(name):
    (STATE / name).unlink(missing_ok=True)


def age(name):
    """Seconds since the file changed, or None without the file."""
    try:
        return time.time() - (STATE / name).stat().st_mtime
    except FileNotFoundError:
        return None


def http(url, token, data=None, headers=None, timeout=30):
    request = urllib.request.Request(url, data, headers or {})
    secret = (SECRETS / token).read_text().strip()
    request.add_unredirected_header("Authorization", f"Bearer {secret}")
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def notify(priority, title, message="", commit="main"):
    """Publishes inside the Incus network, so it works while the router is down."""
    message = message or f"home-netops {commit[:7]}"
    headers = {
        "Priority": priority,
        "Title": title,
        "Click": f"https://github.com/{REPO}/commit/{commit}",
    }
    try:
        http(NTFY_URL, "ntfy_token", message.encode(), headers, timeout=5)
    except HTTP_ERRORS as error:  # A lost notification must not fail the deploy.
        print(f"Could not send the notification: {error}")
        return False
    return True


def notify_once(name, priority, title, message, commit):
    if read(name) != commit and notify(priority, title, message, commit):
        write(name, commit)


def report(commit, state, description):
    """Sets the commit status. The router may have just restarted the network."""
    print(f"{commit}: {description}")
    status = {"context": "router", "state": state, "description": description}
    for delay in (0, 1, 2, 4, 8, 16):
        time.sleep(delay)
        try:
            http(
                f"{API_URL}/statuses/{commit}",
                "github_token",
                json.dumps(status).encode(),
            )
            return
        except HTTP_ERRORS as error:  # A lost report must not fail the deploy.
            print(f"Could not report the result: {error}")


def finish(commit, state, description, priority):
    write("handled", commit)
    notify(priority, description, commit=commit)
    report(commit, state, description)


def git(*args):
    return subprocess.run(
        ["git", "-C", STATE / "repo", *args],
        check=True,
        stdout=subprocess.PIPE,
        text=True,
    ).stdout.strip()


def fetch():
    """Returns the newest commit on main."""
    subprocess.run(["git", "init", "--quiet", STATE / "repo"], check=True)
    # Runs never overlap, so a lock is always left over from a stopped container.
    for lock in (STATE / "repo/.git").rglob("*.lock"):
        lock.unlink()
    helper = f"!f() {{ echo username=x-access-token; echo password=$(cat {SECRETS}/github_token); }}; f"
    subprocess.run(
        ["timeout", "120", "git", "-c", f"credential.helper={helper}"]
        + ["fetch", "--quiet", GIT_URL, "+main:refs/remotes/origin/main"],
        cwd=STATE / "repo",
        check=True,
    )
    return git("rev-parse", "origin/main")


def is_ancestor(old, new):
    command = ["git", "merge-base", "--is-ancestor", old, new]
    return subprocess.run(command, cwd=STATE / "repo", check=False).returncode == 0


def passed_ci(commit):
    # A failed run is checked again too, because it can be re-run.
    query = f"head_sha={commit}&branch=main&event=push&status=success&per_page=1"
    url = f"{API_URL}/actions/workflows/check.yml/runs?{query}"
    return json.loads(http(url, "github_token"))["total_count"] > 0


def wait_for_ci(commit, webhook):
    """GitHub can send the webhook before its API lists the successful run."""
    deadline = time.monotonic() + CI_TIMEOUT
    while not passed_ci(commit):
        if not webhook or time.monotonic() > deadline:
            return False
        time.sleep(CI_INTERVAL)
    return True


def task(name, prefix=(), **options):
    return subprocess.run(
        [*prefix, "nix", "develop", "--command"]
        + ["task", "--yes", "--exit-code", name],
        cwd=STATE / "repo",
        env={
            **os.environ,
            "ROUTER_HOST": "10.20.0.1",
            "ROUTER_SSH_KEY": f"{SECRETS}/ssh_key",
            "SOPS_AGE_SSH_PRIVATE_KEY_FILE": f"{SECRETS}/ssh_key",
        },
        check=False,
        **options,
    )


def drift_message(paths):
    """Adds the redacted diff to the paths. The alert must not depend on it."""
    message = paths
    result = task("drift-diff", ["timeout", "600"], stdout=subprocess.PIPE)
    if result.returncode == 5:
        message += "\n\n" + result.stdout.decode(errors="replace").strip()
    else:
        print("Could not show the drift")
    # ntfy rejects messages over 4096 bytes.
    if len(message.encode()) > 3000:
        message = message.encode()[:2980].decode(errors="ignore") + "\n[truncated]"
    return message


def check_drift():
    """Compares the router hourly with the checkout, which only ever holds commits that passed CI."""
    checked = age("drift-checked")
    if checked is not None and checked < 3600:
        return
    try:
        commit = git("rev-parse", "--verify", "--quiet", "HEAD")
    except subprocess.CalledProcessError:
        return  # Nothing is checked out yet.
    (STATE / "drift-checked").touch()
    known = read("drift")
    result = task("drift", ["timeout", "600"], stdout=subprocess.PIPE)
    paths = sorted(set(result.stdout.decode(errors="replace").split("\n")) - {""})
    drift = "\n".join(paths)
    if result.returncode == 0:
        if known and notify("low", "Router drift is gone", commit=commit):
            remove("drift")
    elif result.returncode == 5 and drift:
        if drift != known and notify(
            "default", "Router configuration drifted", drift_message(drift), commit
        ):
            write("drift", drift)
    else:
        print("Could not check for drift")


def deploy(webhook):
    commit = fetch()
    handled = read("handled")
    if commit == handled:
        return check_drift()
    if handled and not is_ancestor(handled, commit):
        return finish(commit, "failure", "Not applied: main was rewritten", "high")
    if not wait_for_ci(commit, webhook):
        return check_drift()

    git("checkout", "--quiet", "--force", "--detach", commit)
    # Still set when the container stopped during the flash of this commit.
    interrupted = read("flashing") == commit
    success, priority = "Applied to the router", "low"
    result = task("apply").returncode
    if interrupted:
        success, priority = "Flashed the router", "default"
        if result == 3:
            return finish(
                commit, "failure", "Flash interrupted: check the router", "high"
            )
    elif result == 3:
        # Merging approves the flash.
        notify_once(
            "flash-notified",
            "default",
            "Flashing the router",
            "The network drops for about 5 minutes once the firmware is built.",
            commit,
        )
        write("flashing", commit)
        success, priority = "Flashed the router", "default"
        result = task("deploy").returncode
        # A killed task cannot tell whether it changed the router.
        if 0 < result < 128 and result != 4:
            remove("flashing")

    if result == 0:
        finish(commit, "success", success, priority)
    elif result == 4:
        failure = "Failed, refused or rolled back: check the router"
        finish(commit, "failure", failure, "high")
    else:
        retry = "Router not changed, retrying"
        notify_once("retry-notified", "default", retry, "", commit)
        report(commit, "pending", retry)


def main(webhook=False):
    """Also reports runs that keep failing before they reach a result, and their recovery."""
    try:
        deploy(webhook)
    except Exception:  # noqa: BLE001
        traceback.print_exc()
        failing = age("failing")
        if failing is None:
            (STATE / "failing").touch()
        elif (
            failing >= 1800
            and age("failing-notified") is None
            and notify(
                "high",
                "Router deploys failing for 30 minutes",
                "Merged changes are not applied. Check the GitHub token and the internet connection.",
            )
        ):
            (STATE / "failing-notified").touch()
        return 1
    remove("failing")
    if age("failing-notified") is not None and notify(
        "default", "Router deploys work again", "Merged changes are applied again."
    ):
        remove("failing-notified")
    return 0


if __name__ == "__main__":
    sys.exit(main("--webhook" in sys.argv))
