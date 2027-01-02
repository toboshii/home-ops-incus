<div align="center">

  # Homelab

  **The Self-Hosted DevSecOps Platform**

  [![CI](https://img.shields.io/github/actions/workflow/status/toboshii/home-ops-incus/checks.yml?style=for-the-badge&logo=githubactions&logoColor=white&label=CI&labelColor=151C28&color=005577)](https://github.com/toboshii/home-ops-incus/actions/workflows/checks.yml)
  [![Security](https://img.shields.io/github/actions/workflow/status/toboshii/home-ops-incus/security.yml?style=for-the-badge&logo=githubactions&logoColor=white&label=Security&labelColor=151C28&color=005577)](https://github.com/toboshii/home-ops-incus/actions/workflows/security.yml)
  [![Release](https://img.shields.io/github/v/release/toboshii/home-ops-incus?style=for-the-badge&logo=github&logoColor=white&label=Release&labelColor=151C28&color=005577)](https://github.com/toboshii/home-ops-incus/releases/latest)

</div>

---

## Architecture

![Homelab architecture](.github/assets/diagram.png)

This repository defines how my homelab is built and operated. It brings host setup, application deployment, and day-to-day operations such as backups and recovery into one place, so the lab can be managed and rebuilt from version-controlled configuration.

Applications run as containers and virtual machines on a single NixOS host running Incus. Routers, switches and VLANs are managed outside this repository.

## Features

<details>
<summary><b>Infrastructure</b></summary>

- Declarative NixOS host installation and configuration with nixos-anywhere and disko.
- Samba file sharing from host ZFS datasets.
- Declarative provisioning of local and cloud resources.
- Per-workload CPU and memory limits.
- Workloads, configuration and data managed independently.
- Shared database and caching services.

</details>

<details>
<summary><b>Networking</b></summary>

- Dedicated management network.
- Internal DNS and service discovery.
- Reverse proxy and automated TLS certificates through Traefik.
- Public web access through Cloudflare Tunnel.
- Private application access and remote administration through Tailscale.

</details>

<details>
<summary><b>Security</b></summary>

- Centralized application SSO through Pocket ID and Tinyauth.
- Passkey-only sign-in.
- Group-based authorization and application role mapping.
- Certificate-based infrastructure administration.
- Incoming and outgoing workload traffic blocked unless explicitly allowed.
- Explicit service-to-service permissions and IP address filtering.
- Restricted Incus project and controlled device access.
- Application-specific database roles and access restrictions.
- DNSSEC, HTTPS enforcement and Cloudflare WAF.
- Secret management through SecretSpec and SOPS.
- Encrypted OpenTofu state and plans.

</details>

<details>
<summary><b>Storage & Recovery</b></summary>

- Mirrored ZFS storage with persistent volume deletion protection.
- Hourly snapshots with seven-day retention for selected volumes.
- Daily encrypted off-site backups through Borg and a NameCrane Crate.
- Logical PostgreSQL backups.
- Daily, weekly and monthly backup retention.
- Host and app volume snapshots replicated to the NAS pool with Sanoid and Syncoid.

</details>

<details>
<summary><b>Observability</b></summary>

- Metrics and log collection through Grafana Alloy, VictoriaMetrics and Loki.
- Host, workload, application, database and reverse proxy monitoring.
- Storage capacity and disk health monitoring.
- Application availability, DNS and internet connectivity probes.
- Network traffic, latency and Wi-Fi monitoring.
- Centralized Incus events and router logs.
- Grafana dashboards and alerting.
- Alert notifications through ntfy.

</details>

<details>
<summary><b>Development & CI</b></summary>

- Reproducible development environment with Nix.
- Automated dependency updates with Renovate.
- Code formatting, linting and configuration validation.
- Digest-pinned OCI images and GitHub Actions.

**Security pipeline**

- Container vulnerability, infrastructure misconfiguration and secret scanning with Trivy.
- Infrastructure policy enforcement and testing with Conftest.
- GitHub Actions security auditing with Zizmor.
- Pull request checks for new vulnerabilities and scheduled full inventory scans.
- CI gates for newly introduced high- and critical-severity vulnerabilities with available fixes.
- Time-limited vulnerability exceptions and tracking of inherited findings.
- Pull request reports, GitHub code scanning integration and historical vulnerability inventories.

</details>

## Repository Structure

| Directory | Description |
|---|---|
| `infrastructure/` | Host configuration and infrastructure provisioning. |
| `platform/` | Workload definitions and service configuration. |
| `operations/` | Taskfiles and operational scripts. |
| `security/` | Security policies, tests and scanner configuration. |
| `secrets/` | Encrypted production secrets. |

## Operations

[Task](https://taskfile.dev/) provides a cli for all the homelab operations.

### Restore a Backup

Run these on baka as root. `borg-job-crate` is Borg with the Crate's address and passphrase already set. This example restores Sonarr.

1. Get the files from the Crate:

   ```sh
   mkdir -p /tank/backups/restore && cd /tank/backups/restore
   borg-job-crate list
   borg-job-crate extract --numeric-ids ::ARCHIVE incus/homelab_sonarr
   ```

   Or from the copies on `tank`, which go back seven days:

   ```sh
   zfs list -t snapshot tank/backups/incus/homelab_sonarr
   mkdir -p /tank/backups/restore/incus/homelab_sonarr && cd /tank/backups/restore
   mount -t zfs tank/backups/incus/homelab_sonarr@SNAPSHOT incus/homelab_sonarr
   ```

2. Save the current data, then replace it:

   ```sh
   incus storage volume snapshot create data sonarr before-restore --project homelab
   incus stop sonarr --project homelab
   mount -t zfs ssdtank/incus/custom/homelab_sonarr /mnt &&
     find /mnt -mindepth 1 -delete &&
     cp -a incus/homelab_sonarr/. /mnt/
   umount /mnt
   incus start sonarr --project homelab
   ```

For a PostgreSQL database, stop its app, extract `tank/backups/postgres` from the archive and load the dump:

```sh
incus exec -T postgres --project homelab -- sh -c 'PGPASSWORD=$POSTGRES_PASSWORD pg_restore -U postgres --clean --if-exists -d silo' <tank/backups/postgres/silo.dump
```

Documents are in `documents` in each archive. Without baka, use Borg with the Crate's master login and `BORG_PASSPHRASE`.

## Before the First Deploy

Find every placeholder with `grep -rnE 'REPLACE_ME|example\.com|000000000000|00:00:00|"XX"' --exclude=README.md .`

| Value | Where |
|---|---|
| Domain | `DOMAIN` in `secrets/production.sops.env` |
| Cloudflare account ID | `CLOUDFLARE_ACCOUNT_ID` in `secrets/production.sops.env` (the zone ID is looked up from `DOMAIN`) |
| Allowed country (`XX`) | `infrastructure/cloudflare/locals.tf` |
| Boot disk and data disks | `infrastructure/nixos/disko.nix`, `infrastructure/nixos/disko-ssdtank.nix` |
| NameCrane Crate host, user and host key | `infrastructure/nixos/backup.nix` |
| age public key | `.sops.yaml` |
| Host address (`10.20.0.10`) and LAN (`10.20.0.0/24`) | `infrastructure/nixos/configuration.nix`, `platform/network_acls.tf`, `platform/locals.tf` |

`secrets/production.sops.env` is encrypted and only its owner can decrypt it. To use your own secrets, create an age key:

```sh
mkdir -p ~/.config/sops/age
age-keygen -o ~/.config/sops/age/keys.txt
```

Set its public key in `.sops.yaml`. In `secrets/production.sops.env`, replace the values with your own and delete the `sops_` lines, then encrypt it before committing:

```sh
sops --encrypt --in-place secrets/production.sops.env
```

Install the host from the NixOS installer with `task infra:host:install -- root@INSTALLER_IP`. Merges are applied automatically; `task infra:host:apply` applies changes by hand.

## Attribution

This repository is based on [Hovirix/homelab](https://github.com/Hovirix/homelab), used under the MIT License:

<details>
<summary>Original license</summary>

```text
MIT License

Copyright (c) 2026 Hovirix.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

</details>
