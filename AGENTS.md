# Context

This is a desired-state homelab repository treated as production.

## Map

- `infrastructure/` manages infrastructure.
- `infrastructure/nixos/` contains the NixOS configuration of the host, baka.
- `infrastructure/nixos/aho/` contains the NixOS configuration of the second host, aho. It is applied by hand.
- `platform/` manages native Incus workloads and their files.
- `platform/vms/` contains guest provisioning playbooks.
- `operations/` contains Task workflows and worker scripts.
- `secrets/` contains encrypted production secrets.

- Infra = NixOS (ZFS, Samba, Tailscale), Incus, Cloudflare, Tailscale, NameCrane (backups)
- Platform = native Incus in the `homelab` project
- Operations = Taskfile

The native platform uses independent ZFS volumes in the `data` pool. NAS datasets on `tank` are bind-mounted into instances.
Routers, switches and VLANs are managed outside this repository.

## Philosophy

- GitOps
- KISS
- DRY
- Minimal dependencies
- No unnecessary documentation

## Code constraints

- Strictly minimal code
- Repetition and clarity > abstraction
- Upstream implementations > custom glue code
- Taskfiles call executable workers directly, without a `bash` or `python` prefix.
- Set working directories with Task's `dir` and register cleanup with `defer`. Workers should not locate the repository, change directories, or install cleanup traps.
- Task should orchestrate workers; workers should not call each other.

## Operator UX

- Keep operator wording concise and consistent with existing Task descriptions, prompts, and script output.

## Git

Prefix every git commands with rtk.

Use `type(scope): lowercase description` for commits, issues, and pull requests.

Allowed types: `feat`, `fix`, `refactor`, `chore`.

Allowed scopes: `infrastructure`, `platform`, `operations`, `security`, `secrets`, `tools`, `deps`.

Issues: use `Goal`, `Context`, and `Done when` headings.

Pull requests: use `What` and `Checks` headings in the body.
