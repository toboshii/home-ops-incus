#!/usr/bin/env python3
"""Applies the newest home-ops-incus commit on main that passed CI, and reports drift.

NixOS and the OpenTofu stacks are applied when a merge changed them.
"""

import difflib
import hashlib
import json
import os
import re
import socket
import subprocess
import sys
import time
import traceback
import urllib.error
import urllib.request
from datetime import UTC, datetime
from http.client import HTTPException
from pathlib import Path

REPO = "toboshii/home-ops-incus"
GIT_URL = f"https://github.com/{REPO}.git"
API_URL = f"https://api.github.com/repos/{REPO}"
OWNER = "toboshii"
NTFY_URL = "http://10.100.0.20:8080/homeops"
SECRETS_FILE = os.environ.get("SECRETS_FILE", "")
STATE = Path("/var/lib/homeops-deploy")
CURRENT_SYSTEM = Path("/run/current-system")
BOOTED_SYSTEM = Path("/run/booted-system")
SYSTEM_PROFILE = Path("/nix/var/nix/profiles/system")
HOST = "10.20.0.10"
HOST_PATHS = (
    "flake.lock",
    "flake.nix",
    "infrastructure/nixos",
    "operations/scripts/check-deletions.py",
    "secrets",
)
# Longer than a switch, the health checks and the check of the new homeops-deploy together.
ROLLBACK_AFTER = "30min"
# The webhook touches this file.
TRIGGER = Path("/run/webhook/homeops")
# In the order they are applied. Pocket ID runs on the platform.
STACKS = {
    "tailscale": ("infrastructure/tailscale", "infrastructure"),
    "incus": ("infrastructure/incus", "infrastructure"),
    "cloudflare": ("infrastructure/cloudflare", "infrastructure"),
    "platform": ("platform", "platform"),
    "pocketid": ("infrastructure/pocketid", "infrastructure"),
}
# A change to one of these can change every stack.
SHARED = ("operations/scripts/restart-instance.sh", "secrets", "secretspec.toml")
# A new version can upgrade the data in this volume, which an older version may not read.
STATEFUL = {
    "incus_instance.grafana": "grafana",
    "incus_instance.ntfy": "postgres",
    "incus_instance.pocket_id": "pocket-id",
    "incus_instance.postgres": "postgres",
}
# The image remotes of the platform stack.
REGISTRIES = {"docker": "https://docker.io", "ghcr": "https://ghcr.io"}
CHECK_DELETIONS = os.environ.get("CHECK_DELETIONS", "")
EXPORTS = Path("/tank/backups/homeops-deploy")
CHECK_INTERVAL = 3600
FAILING_AFTER = 900
HEALTH_TIMEOUT = 300
# A stopped instance does not come back by itself.
STOPPED_TIMEOUT = 60
HEALTH_INTERVAL = 10
# An instance that restarts in a loop is running at most checks, but never for long.
MIN_UPTIME = 60
# settle() checks three times, so it also rejects loops that are a bit slower.
LOOP_UPTIME = MIN_UPTIME + 3 * HEALTH_INTERVAL
ROUTER_TIMEOUT = 1800
CI_TIMEOUT = 60
CI_INTERVAL = 5

SECRETS = {}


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


def remove(name):
    (STATE / name).unlink(missing_ok=True)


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
        input=options.pop("input", ""),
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


def load_secrets(file=SECRETS_FILE):
    return json.loads(run("sops", "decrypt", "--output-type", "json", file).stdout)


def redact(text):
    """OpenTofu hides values marked as sensitive. This also covers error messages."""
    lines = {line for value in SECRETS.values() for line in str(value).splitlines()}
    for line in sorted(lines, key=len, reverse=True):
        if len(line) >= 8:
            text = text.replace(line, "[redacted]")
    return text


def http(url, token, data=None, headers=None, timeout=30, method=None):
    request = urllib.request.Request(url, data, headers or {}, method=method)
    request.add_unredirected_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def github(path, data=None, method=None):
    token = SECRETS["HOMEOPS_DEPLOY_GITHUB_TOKEN"]
    body = json.dumps(data).encode() if data else None
    return json.loads(http(f"{API_URL}/{path}", token, body, method=method))


def notify(priority, title, message, attachment="", commit="main", url=""):
    """Queues the notification, because an apply can restart ntfy."""
    headers = {
        "Priority": priority,
        "Title": title,
        "Click": url or f"https://github.com/{REPO}/commit/{commit}",
    }
    if url:
        headers["Actions"] = f"view, Review, {url}"
    message, body = redact(message), redact(attachment)
    if attachment:
        headers["Message"] = message.replace("\n", "\\n")
        headers["Filename"] = "details.txt"
    (STATE / "outbox").mkdir(exist_ok=True)
    write(f"outbox/{time.time_ns()}", json.dumps([headers, body or message]))
    send_notifications()


def send_notifications():
    for file in sorted((STATE / "outbox").glob("[0-9]*[0-9]")):
        headers, body = json.loads(file.read_text())
        try:
            token = SECRETS["NTFY_HOMEOPS_TOKEN"]
            http(NTFY_URL, token, body.encode(), headers, timeout=10)
        except (OSError, HTTPException, ValueError, KeyError) as error:
            print(f"Could not send the notification: {error}")
            return
        file.unlink()


def report(commit, state, description):
    """Sets the commit status once, which also works while ntfy is down."""
    if read("status") != f"{commit} {description}":
        status = {"context": "baka", "state": state, "description": description[:140]}
        github(f"statuses/{commit}", status)
        write("status", f"{commit} {description}")


def record(commit, state, line=""):
    """Adds the result of a stack to the GitHub deployment of the commit."""
    deployment = json.loads(read("deployment") or "{}")
    if deployment.get("commit") != commit:
        deployment = {"commit": commit, "id": None, "lines": []}
    if line:
        deployment["lines"].append(line)
    deployment |= {"state": state, "sent": False}
    write("deployment", json.dumps(deployment))
    send_deployment()


def send_deployment():
    """An apply must not depend on this record, so the next run tries again."""
    deployment = json.loads(read("deployment") or "{}")
    if not deployment or deployment["sent"]:
        return
    try:
        if not deployment["id"]:
            request = {
                "ref": deployment["commit"],
                "environment": "baka",
                "production_environment": True,
                "auto_merge": False,
                # CI has passed. The status of baka itself is still pending.
                "required_contexts": [],
            }
            deployment["id"] = github("deployments", request)["id"]
            write("deployment", json.dumps(deployment))
        description = redact("; ".join(deployment["lines"]))[:140]
        status = {"state": deployment["state"], "description": description}
        github(f"deployments/{deployment['id']}/statuses", status)
    except (OSError, HTTPException, ValueError, KeyError) as error:
        print(f"Could not record the deployment: {error}")
        return
    write("deployment", json.dumps(deployment | {"sent": True}))


def git(*args, **options):
    return run("git", "-C", STATE / "repo", *args, **options).stdout.strip()


def fetch():
    """Returns the newest commit on main."""
    token = SECRETS["HOMEOPS_DEPLOY_GITHUB_TOKEN"]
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


def passed_ci(commit):
    query = f"head_sha={commit}&branch=main&event=push&status=success&per_page=1"
    return github(f"actions/workflows/checks.yml/runs?{query}")["total_count"] > 0


def triggered():
    """Returns the time of the last webhook."""
    return TRIGGER.stat().st_mtime if TRIGGER.exists() else 0


def wait_for_ci(commit):
    """GitHub can send the webhook before its API lists the successful run."""
    while not passed_ci(commit):
        if time.time() - triggered() > CI_TIMEOUT:
            return False
        time.sleep(CI_INTERVAL)
    return True


def checkout(commit):
    git("checkout", "--quiet", "--force", "--detach", commit)


def changed(paths, old, new):
    """Tells whether the commits between the two changed the paths."""
    command = ("git", "-C", STATE / "repo", "diff", "--quiet", old, new, "--", *paths)
    # Other exit codes mean that the old commit is gone.
    return subprocess.run(command, check=False).returncode != 0


def tofu(name, *args, ok=(0,), timeout=900):
    """Runs OpenTofu in the development shell of the checkout."""
    directory, scope = STACKS[name]
    data = STATE / "tofu" / name
    data.mkdir(parents=True, exist_ok=True)
    return run(
        *("nix", "develop", STATE / "repo", "--command"),
        *("env", "INCUS_REMOTE=local", "INCUS_PROJECT=homelab", f"TF_DATA_DIR={data}"),
        *("secretspec", "run", "-P", "production", "-S", scope, "--", "tofu", *args),
        cwd=STATE / "repo" / directory,
        ok=ok,
        timeout=timeout,
    )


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


def check_hidden(name):
    if name not in ("incus", "platform"):
        return []
    state = json.loads(tofu(name, "show", "-json").stdout)
    resources = state["values"]["root_module"].get("resources", [])
    return [*check_images(resources), *check_files(resources)]


def plan_file(name):
    return STATE / "tofu" / name / "apply.tfplan"


def plan(name, *options):
    """Returns the plan as text, which is empty without changes."""
    if not options:
        tofu(
            *(name, "init", "-input=false", "-lockfile=readonly", "-reconfigure"),
            "-no-color",
        )
    command = (
        *(name, "plan", "-input=false", "-no-color", "-concise", "-lock-timeout=5m"),
        *("-detailed-exitcode", f"-out={plan_file(name)}", *options),
    )
    try:
        result = tofu(*command, ok=(0, 2))
    except RuntimeError as error:
        # A reboot during an apply leaves the lock behind. Runs on baka never overlap.
        lock = re.search(r"\bID:\s+(\S+)", str(error))
        if not lock or not re.search(r"\bWho:\s+root@baka\b", str(error)):
            raise
        tofu(name, "force-unlock", "-force", lock[1])
        result = tofu(*command, ok=(0, 2))
    if result.returncode == 0:
        return ""
    if not options and (stuck := stuck_instances(planned(name))):
        return plan(name, *(f"-replace={address}" for address in stuck))
    return result.stdout


def stuck_instances(plan_json):
    """The provider starts a stopped instance before it updates it, so a broken one never starts."""
    return [
        change["address"]
        for change in json.loads(plan_json).get("resource_changes", [])
        if change["type"] == "incus_instance"
        and change["change"]["actions"] == ["update"]
        and change["change"]["before"]["status"] == "Stopped"
        and any(
            change["change"]["before"][key] != change["change"]["after"].get(key)
            for key in ("config", "device", "profiles")
        )
    ]


def summarize(text):
    found = re.search(r"^Plan: (.*)\.$", text, re.MULTILINE)
    return found[1] if found else "output changes"


def planned(name):
    """Returns the plan as JSON, which contains secrets."""
    return tofu(name, "show", "-json", plan_file(name)).stdout


def deletions(plan_json, approved=()):
    """Returns the data that the plan deletes without approval."""
    result = run(CHECK_DELETIONS, *approved, input=plan_json, ok=(0, 1))
    blocked = result.stdout.splitlines()
    if result.returncode and not blocked:
        raise RuntimeError(f"Could not check for deletions\n{result.stderr}")
    return blocked


def pull_images(changes):
    """The provider deletes an instance before it downloads the image of the new one."""
    delete = ("incus", "delete", "--force", "--project", "homelab", "homeops-pull")
    for address, change in changes.items():
        if not address.startswith("incus_instance.") or not (
            {"create", "delete"} <= set(change["actions"])
        ):
            continue
        remote, _, alias = change["after"]["image"].partition(":")
        if remote not in REGISTRIES:
            continue
        # Incus only expires images that it downloaded for an instance.
        instance = {
            "name": "homeops-pull",
            "type": "container",
            "profiles": [],
            "devices": {"root": {"type": "disk", "path": "/", "pool": "data"}},
            "source": {
                "type": "image",
                "mode": "pull",
                "protocol": "oci",
                "server": REGISTRIES[remote],
                "alias": alias,
            },
        }
        # A stopped run can leave it behind.
        run(*delete, ok=range(256))
        run(
            *("incus", "query", "--wait", "--request", "POST"),
            *("--data", json.dumps(instance), "/1.0/instances?project=homelab"),
        )
        run(*delete)


def wait_for_router(changes):
    """An apply must not stop netops-deploy while it changes the router."""
    if not any("netops_deploy" in address for address in changes):
        return
    deadline = time.monotonic() + ROUTER_TIMEOUT
    command = ("incus", "exec", "netops-deploy", "--project", "homelab", "--")
    while "deploy.py" in run(
        *command, "sh", "-c", "cat /proc/[0-9]*/cmdline", ok=range(256)
    ).stdout.replace("\0", " "):
        if time.monotonic() > deadline:
            raise TimeoutError("netops-deploy is still changing the router")
        time.sleep(HEALTH_INTERVAL)


def snapshot(volumes, commit):
    for volume in volumes:
        name = f"homeops-{commit[:7]}"
        result = run(
            *("incus", "storage", "volume", "snapshot", "create", "--project"),
            *("homelab", "data", volume, name),
            ok=(0, 1),
        )
        if result.returncode and "already in use" not in result.stderr:
            raise RuntimeError(f"Could not snapshot {volume}\n{result.stderr}")


def export(plan_json, addresses, commit):
    """Copies the volumes that are about to be deleted to the NAS pool."""
    for change in json.loads(plan_json)["resource_changes"]:
        if (
            change["address"] not in addresses
            or change["type"] != "incus_storage_volume"
        ):
            continue
        volume = change["change"]["before"]
        EXPORTS.mkdir(mode=0o700, exist_ok=True)
        file = EXPORTS / f"{volume['name']}-{commit[:7]}.tar.gz"
        run(
            *("incus", "storage", "volume", "export", "--quiet", "--force"),
            *("--volume-only", "--project", volume["project"] or "default"),
            *(volume["pool"], volume["name"], file),
        )
        file.chmod(0o600)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


def stopped(min_uptime=0):
    """Also returns the instances that started less than min_uptime seconds ago."""
    url = "/1.0/instances?project=homelab&recursion=1"
    instances = json.loads(run("incus", "query", url).stdout)
    now = datetime.now(UTC)
    return {
        item["name"]
        for item in instances
        if item["status"] != "Running"
        # Incus sets this at every start, also when boot.autorestart is the cause.
        or (now - datetime.fromisoformat(item["last_used_at"])).total_seconds()
        < min_uptime
    }


def unhealthy(min_uptime=MIN_UPTIME):
    """Returns the stopped and restarting instances and the apps that Traefik cannot reach."""
    problems = stopped(min_uptime)
    routes = (STATE / "repo/platform/files/traefik/routes.yml").read_text()
    opener = urllib.request.build_opener(NoRedirect)
    for host in set(re.findall(r"^[^#\n]*Host\(`([^`]+)`\)", routes, re.MULTILINE)):
        host = host.replace("example.com", SECRETS["DOMAIN"])
        try:
            status = opener.open(f"https://{host}/", timeout=10).status
        except urllib.error.HTTPError as error:
            status = error.code
        except (OSError, HTTPException):
            status = 0
        if status in (0, 404) or status >= 500:
            problems.add(host)
    return problems


class Unhealthy(RuntimeError):
    pass


def is_tailscale_online():
    status = json.loads(run("tailscale", "status", "--json").stdout)
    return status["BackendState"] == "Running" and status["Self"]["Online"]


def is_ssh_open():
    socket.create_connection((HOST, 22), timeout=10).close()
    return True


CONNECTIONS = {
    "GitHub": lambda: github("commits/main"),
    "Tailscale": is_tailscale_online,
    "SSH": is_ssh_open,
}


def host_problems(min_uptime=MIN_UPTIME):
    """Also returns the failed units and the lost connections of the host."""
    try:
        problems = unhealthy(min_uptime)
    except RuntimeError:
        # The switch can restart Incus.
        problems = {"Incus"}
    units = run("systemctl", "list-units", "--failed", "--plain", "--no-legend").stdout
    problems |= {line.split()[0] for line in units.splitlines() if line.strip()}
    for name, works in CONNECTIONS.items():
        try:
            if not works():
                problems.add(name)
        except (OSError, HTTPException, ValueError, KeyError, RuntimeError):
            problems.add(name)
    return problems


def problems_before(check):
    """Waits for instances that have just started, so only a restart loop is ignored later."""
    deadline = time.monotonic() + LOOP_UPTIME
    while (problems := check(LOOP_UPTIME)) and time.monotonic() < deadline:
        time.sleep(HEALTH_INTERVAL)
    return problems


def settle(name, before):
    """Waits until everything that was healthy before the apply is healthy again."""
    check = host_problems if name == "host" else unhealthy
    if name == "platform":
        initialize = "/docker-entrypoint-initdb.d/initialize.sh"
        run("incus", "exec", "postgres", "--project", "homelab", "--", initialize)
        # An app can stop when its database password was not changed yet.
        for instance in stopped() - before:
            run("incus", "start", "--project", "homelab", instance, ok=range(256))
    started = time.monotonic()
    healthy = 0
    while healthy < 3:
        time.sleep(HEALTH_INTERVAL)
        problems = check() - before
        healthy = 0 if problems else healthy + 1
        waited = time.monotonic() - started
        if problems and (
            waited > HEALTH_TIMEOUT or (waited > STOPPED_TIMEOUT and stopped() - before)
        ):
            raise Unhealthy(f"Not healthy: {', '.join(sorted(problems))}")


def is_upgrade(change):
    before, after = change["before"] or {}, change["after"] or {}
    return before.get("image") != after.get("image")


def apply(name, approved, seen):
    """Applies the saved plan. Records in seen what it creates and which data it can upgrade."""
    plan_json = planned(name)
    if blocked := deletions(plan_json, approved):
        raise RuntimeError(f"Not approved: {', '.join(blocked)}")
    changes = {
        change["address"]: change["change"]
        for change in json.loads(plan_json).get("resource_changes", [])
        if change["change"]["actions"] not in (["no-op"], ["read"])
    }
    pull_images(changes)
    wait_for_router(changes)
    seen["created"] |= {
        key for key, change in changes.items() if change["actions"] == ["create"]
    }
    # A second attempt replaces what the first one could not finish creating.
    upgraded = {key for key, change in changes.items() if is_upgrade(change)}
    volumes = {STATEFUL[key] for key in upgraded - seen["created"] if key in STATEFUL}
    snapshot(volumes - seen["upgraded"], seen["commit"])
    seen["upgraded"] |= volumes
    # Without a timeout, because a killed apply can leave objects that are not in the state.
    options = ("-input=false", "-no-color")
    return tofu(name, "apply", *options, plan_file(name), timeout=None).stdout


def roll_back(name, commit, good, before, created):
    """Applies the last good commit. It may delete only what the failed apply created."""
    checkout(good)
    try:
        if plan(name):
            seen = {"commit": commit, "created": set(), "upgraded": set()}
            apply(name, created, seen)
        settle(name, before)
    finally:
        checkout(commit)


def deploy(name, commit, good, text, approved):
    """Applies the saved plan of a stack, and undoes it when that fails."""
    summary = summarize(text)
    subject = git("log", "-1", "--format=%s", commit)
    log = [text]
    before = problems_before(unhealthy)
    seen = {"commit": commit, "created": set(), "upgraded": set()}
    # Until the apply has succeeded, the next commit has to be applied in any case.
    write(f"unfinished-{name}", commit)
    record(commit, "in_progress")
    for attempt in range(2):
        try:
            # A second attempt helps when a download or a cloud API failed.
            if attempt == 0 or plan(name):
                log.append(apply(name, approved, seen))
            settle(name, before)
        except Unhealthy as error:
            log.append(str(error))
            break
        except RuntimeError as error:
            log.append(str(error))
        else:
            write(f"applied-{name}", commit)
            remove(f"unfinished-{name}")
            message = f"{subject}\n{summary}"
            record(commit, "success", f"{name}: {summary}")
            notify("low", f"Applied {name}", message, "\n\n".join(log), commit)
            return None

    if seen["upgraded"]:
        volumes = ", ".join(sorted(seen["upgraded"]))
        result = "failed and was not rolled back"
        advice = (
            f"Its data may be upgraded. Snapshot homeops-{commit[:7]} is on: {volumes}."
        )
    else:
        try:
            roll_back(name, commit, good, before, seen["created"])
            result, advice = "failed and was rolled back", f"Back to {good[:7]}."
        except RuntimeError as error:
            log.append(f"Rollback failed\n{error}")
            result, advice = "failed, and so did the rollback", "Check baka."
    write(f"failed-{name}", commit)
    record(commit, "failure", f"{name} {result}")
    print(redact("\n\n".join(log)))
    message = f"{subject}\n{advice} The next merge is applied again."
    notify("high", f"{name} {result}", message, "\n\n".join(log), commit)
    return "failed", result, ""


def close_issue(name, reason):
    if pending := read(f"approval-{name}"):
        number = json.loads(pending)["number"]
        update = {"state": "closed", "state_reason": reason}
        github(f"issues/{number}", update, "PATCH")
        remove(f"approval-{name}")


def is_approved(name):
    pending = read(f"approval-{name}")
    if not pending:
        return False
    number = json.loads(pending)["number"]
    return any(
        comment["user"]["login"] == OWNER
        and comment["body"].strip().lower() == "approve"
        for comment in github(f"issues/{number}/comments?per_page=100")
    )


def request_approval(name, commit, blocked, text):
    """Returns whether the deletions are approved. Asks once for each set of deletions."""
    pending = read(f"approval-{name}")
    if pending and set(blocked) <= set(json.loads(pending)["addresses"]):
        return is_approved(name)
    close_issue(name, "not_planned")
    items = "\n".join(f"- `{address}`" for address in blocked)
    body = f"""## Goal

Delete this data, which {commit} removes from `{name}`:

{items}

## Context

`{name}` is not applied until this is decided. Volumes are first exported to `{EXPORTS}`. Storage pools and projects are not.

Plan: {summarize(text)}.

## Done when

- `approve` is commented here, or
- the change is reverted on `main`.
"""
    issue = github(
        "issues",
        {"title": f"chore(platform): approve data deletion in {name}", "body": body},
    )
    pending = {"number": issue["number"], "addresses": blocked}
    write(f"approval-{name}", json.dumps(pending))
    notify(
        "high",
        f"{name} wants to delete data",
        "\n".join(blocked),
        text,
        url=issue["html_url"],
    )
    return False


def check_stack(name, commit, blocker):
    """Applies the stack when a merge changed it. Returns the state, a summary and the details."""
    if not read(f"applied-{name}"):
        write(f"applied-{name}", read("commit") or commit)
    good = read(f"applied-{name}")
    text = plan(name)
    if not text:
        if read(f"unfinished-{name}") == commit:
            record(commit, "success", f"{name}: completed after an interruption")
        write(f"applied-{name}", commit)
        remove(f"failed-{name}")
        remove(f"unfinished-{name}")
        close_issue(name, "not_planned")
    elif read(f"failed-{name}") == commit:
        return "failed", "failed earlier", ""
    elif read(f"unfinished-{name}") or changed(
        (STACKS[name][0], *SHARED), good, commit
    ):
        if blocker:
            return "waiting", f"waits for {blocker}", ""
        plan_json = planned(name)
        blocked = deletions(plan_json)
        if blocked:
            if not request_approval(name, commit, blocked, text):
                return "waiting", "waits for approval", ""
            export(plan_json, blocked, commit)
        if result := deploy(name, commit, good, text, blocked):
            return result
        close_issue(name, "completed")
        text = ""
    hidden = check_hidden(name)
    summary = [summarize(text)] if text else []
    summary += [line.splitlines()[0] for line in hidden]
    if not summary:
        return None
    return "drift", ", ".join(summary), "\n".join([text, *hidden])


def build_host():
    flake = f"{STATE}/repo#nixosConfigurations.baka.config.system.build.toplevel"
    command = ("nix", "build", "--no-link", "--print-out-paths", flake)
    return Path(run(*command, timeout=7200).stdout.strip())


def compare_systems(old, new):
    packages = run("nix", "store", "diff-closures", old, new).stdout
    # Exit code 2 also means a broken link, which both systems can have.
    files = run("diff", "-ru", f"{old}/etc", f"{new}/etc", ok=(0, 1, 2)).stdout
    return f"{packages}\n{files}"


def needs_reboot(old, new):
    """NixOS lists the parts that must not change while the system runs, such as D-Bus."""
    before, after = (
        json.loads((system / "switch-inhibitors").read_text()) for system in (old, new)
    )
    return any(after.get(key, value) != value for key, value in before.items())


def waits_for_reboot(old, new):
    """Returns the changes that the running system does not use yet."""
    parts = [
        part
        for part in ("kernel", "initrd", "kernel-modules")
        if (BOOTED_SYSTEM / part).resolve() != (new / part).resolve()
    ]
    # systemd-networkd does not change devices that exist, such as the VLAN.
    netdevs = [
        {
            file.name: file.read_text()
            for file in (system / "etc/systemd/network").glob("*.netdev")
        }
        for system in (old, new)
    ]
    return parts + ["network devices"] * (netdevs[0] != netdevs[1])


def switch(system, action):
    """Runs outside this service, so the switch goes on when this service stops."""
    return run(
        *("systemd-run", "--unit=homeops-switch", "--wait", "--pipe", "--collect"),
        *("--quiet", "--service-type=exec", "--property=RuntimeMaxSec=5min"),
        *(system / "bin/switch-to-configuration", action),
        ok=range(256),
    )


def set_boot_default(system):
    run("nix-env", "--profile", SYSTEM_PROFILE, "--set", system)
    result = switch(system, "boot")
    if result.returncode:
        raise RuntimeError(f"Could not set the boot default\n{result.stderr}")


def cancel_rollback():
    units = ("homeops-rollback.timer", "homeops-rollback.service")
    run("systemctl", "stop", *units, ok=range(256))
    run("systemctl", "reset-failed", *units, ok=range(256))


def fail_host(commit, result, advice, log):
    write("failed-host", commit)
    print(redact("\n\n".join(log)))
    record(commit, "failure", f"host {result}")
    subject = git("log", "-1", "--format=%s", commit)
    message = f"{subject}\n{advice} The next merge is applied again."
    notify("high", f"host {result}", message, "\n\n".join(log), commit)
    return "failed", result, ""


def deploy_host(commit, old, new):
    """Activates the system, and makes it the boot default only when everything still works."""
    log = [compare_systems(old, new)]
    before = problems_before(host_problems)
    write("unfinished-host", commit)
    record(commit, "in_progress")
    cancel_rollback()
    # Also brings the old system back when this service or the network stops working.
    run(
        *("systemd-run", "--unit=homeops-rollback", f"--on-active={ROLLBACK_AFTER}"),
        *(old / "bin/switch-to-configuration", "test"),
    )
    try:
        result = switch(new, "test")
        log.append(f"{result.stdout}\n{result.stderr}")
        # 4 means that a unit failed. That counts only when it worked before.
        if result.returncode not in (0, 4):
            raise RuntimeError(f"The switch exited {result.returncode}")
        settle("host", before)
        # A broken homeops-deploy could not apply its own fix.
        run("systemctl", "start", "homeops-deploy-check.service")
        cancel_rollback()
        set_boot_default(new)
    except RuntimeError as error:
        log.append(str(error))
        result = switch(old, "test")
        log.append(f"Rollback\n{result.stdout}\n{result.stderr}")
        try:
            if SYSTEM_PROFILE.resolve() != old:
                set_boot_default(old)
            if CURRENT_SYSTEM.resolve() != old:
                raise RuntimeError("The old system is not active")
            settle("host", before)
        except RuntimeError as problem:
            log.append(f"Rollback failed\n{problem}")
            return fail_host(
                commit, "failed, and so did the rollback", "Check baka.", log
            )
        cancel_rollback()
        return fail_host(
            commit, "failed and was rolled back", "The old system runs.", log
        )

    write("applied-host", commit)
    remove("unfinished-host")
    remove("failed-host")
    record(commit, "success", "host: new system")
    message = git("log", "-1", "--format=%s", commit)
    if parts := waits_for_reboot(old, new):
        message += f"\nReboot baka to use the new {', '.join(parts)}."
    notify(
        "default" if parts else "low",
        "Applied host",
        message,
        "\n\n".join(log),
        commit,
    )
    return None


def check_host(commit):
    """Applies NixOS when a merge changed it. Returns the same as check_stack()."""
    if not read("applied-host"):
        write("applied-host", read("commit") or commit)
    if read("failed-host") == commit:
        return "failed", "failed earlier", ""
    if read("unfinished-host") == commit:
        return fail_host(
            commit,
            "was interrupted",
            f"The old system returns within {ROLLBACK_AFTER} or after a reboot.",
            ["homeops-deploy stopped during the switch."],
        )
    merged = changed(HOST_PATHS, read("applied-host"), commit)
    try:
        new = build_host()
    except RuntimeError as error:
        if not merged:
            raise
        return fail_host(commit, "could not be built", "Nothing changed.", [str(error)])
    old = CURRENT_SYSTEM.resolve()
    if new == old:
        # A revert must also undo a system that still waits for a reboot.
        if merged and SYSTEM_PROFILE.resolve() != new:
            set_boot_default(new)
        write("applied-host", commit)
        remove("failed-host")
        remove("unfinished-host")
        return None
    if SYSTEM_PROFILE.resolve() == new:
        return "waiting", "waits for a reboot", ""
    if not merged and not read("unfinished-host"):
        return "drift", "the system differs", compare_systems(new, old)
    if needs_reboot(old, new):
        set_boot_default(new)
        write("applied-host", commit)
        remove("unfinished-host")
        record(commit, "success", "host: new system after a reboot")
        message = f"{git('log', '-1', '--format=%s', commit)}\nIt cannot be activated while baka runs, so it was not tested."
        notify(
            "high",
            "Reboot baka to apply host",
            message,
            compare_systems(old, new),
            commit,
        )
        return "waiting", "waits for a reboot", ""
    if failed := deploy_host(commit, old, new):
        return failed
    # The new system can have a newer version of this file, which has to apply the rest.
    run(
        *("systemd-run", "--collect", "--on-active=5s", "--timer-property"),
        *("AccuracySec=1s", "systemctl", "start", "homeops-deploy.service"),
    )
    sys.exit()


def reconcile():
    send_notifications()
    send_deployment()
    newest = fetch()
    commit = read("commit")
    if newest != commit and wait_for_ci(newest):
        commit = newest
    if not commit:
        return
    checked = age("checked")
    if (
        commit == read("commit")
        and checked is not None
        and checked < CHECK_INTERVAL
        and not any(is_approved(name) for name in STACKS)
    ):
        return
    # A commit that crashed keeps its failure until a run finishes.
    if not read("status").startswith(commit):
        try_report(commit, "pending", "Applying")
    try:
        apply_commit(commit)
    except Exception:
        # The error is only in the journal and in ntfy, because it can contain private data.
        try_report(commit, "failure", "Failed: homeops-deploy stopped with an error")
        raise


def try_report(commit, state, description):
    """An apply must not depend on GitHub, and a crash must keep its own error."""
    try:
        report(commit, state, description)
    except (OSError, HTTPException, ValueError, KeyError) as error:
        print(f"Could not report the status: {error}")


def apply_commit(commit):
    checkout(commit)
    # The checkout can have newer secrets than this service.
    newer = load_secrets(STATE / "repo/secrets/production.sops.env")
    SECRETS.update({f"new {key}": value for key, value in newer.items()})

    results = {}
    blocker = ""
    if host := check_host(commit):
        results["host"] = host
        if host[0] == "failed":
            blocker = "host"
    for name in STACKS:
        if result := check_stack(name, commit, blocker):
            results[name] = result
            if result[0] == "failed":
                blocker = name

    def named(state):
        return [name for name, result in results.items() if result[0] == state]

    drift = named("drift")
    message = "\n".join(f"{name}: {results[name][1]}" for name in drift)
    details = "\n\n".join(
        f"===== {name} =====\n{results[name][2].strip()}" for name in drift
    )
    print(redact("\n".join(f"{key}: {value[1]}" for key, value in results.items())))
    write("commit", commit)
    known = read("known")
    found = hashlib.sha256(details.encode()).hexdigest() if drift else ""
    if drift and found != known:
        notify("default", "baka differs from main", message, details, commit)
    elif known and not results:
        notify("low", "baka matches main", f"Checked {commit[:7]}", commit=commit)
    write("known", found)

    descriptions = [
        f"{label}: {', '.join(named(state))}"
        for label, state in (
            ("Failed", "failed"),
            ("Waiting", "waiting"),
            ("Differs", "drift"),
        )
        if named(state)
    ]
    deployment = json.loads(read("deployment") or "{}")
    if not results and deployment.get("commit") == commit:
        descriptions = [f"Applied {'; '.join(deployment['lines'])}"]
    state = "failure" if named("failed") else "pending" if results else "success"
    report(commit, state, "; ".join(descriptions) or "Applied")
    write("checked", "")


def main():
    """Reports runs that keep failing, and their recovery."""
    try:
        SECRETS.update(load_secrets())
        reconcile()
    except Exception:  # noqa: BLE001
        error = redact(traceback.format_exc())
        print(error)
        failing = age("failing")
        if failing is None:
            write("failing", "")
        elif failing >= FAILING_AFTER and age("failing-notified") is None:
            message = error.strip().splitlines()[-1][:300]
            notify("high", "Merges are not applied to baka", message, error)
            write("failing-notified", "")
        return 1
    remove("failing")
    if age("failing-notified") is not None:
        notify("default", "Merges are applied to baka again", "The last run worked.")
        remove("failing-notified")
    return 0


if __name__ == "__main__":
    if "--check" in sys.argv:
        # Proves that this version can apply the next merge.
        SECRETS.update(load_secrets())
        passed_ci(fetch())
        sys.exit()
    while True:
        started = time.time()
        code = main()
        # systemd ignores a webhook that arrives during a run.
        if triggered() <= started:
            sys.exit(code)
