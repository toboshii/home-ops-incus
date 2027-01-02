# Pulls baka's NAS data and backups once a day. Deletions on baka do not carry over.
{ config, pkgs, ... }:
let
  baka = "10.20.0.10";
  sshKey = "/var/lib/syncoid/id_ed25519";
  status = "/var/lib/backup-status";

  pull =
    source: target: extra:
    {
      source = "aho@${baka}:${source}";
      target = "backup/baka/${target}";
      # Keeps large and compressed blocks as they are on baka.
      sendOptions = "Lc";
      recvOptions = "u";
    }
    // extra;
  # Hourly snapshots stay on baka.
  daily = [ "--include-snaps=^autosnap_.*_(daily|monthly)$" ];

  # Sanoid only prunes its own snapshots. Keep the newest 30 of each app volume.
  prune = pkgs.writeShellScript "backup-prune" ''
    set -euo pipefail
    PATH=/run/booted-system/sw/bin:$PATH
    for volume in $(zfs list -H -o name -r -d 1 backup/baka/incus | tail -n +2); do
      zfs list -H -t snapshot -o name -S creation -d 1 "$volume" | tail -n +31 | while read -r snapshot; do
        zfs destroy "$snapshot"
      done
    done
  '';

  # Reports the age of the data, because Syncoid also succeeds when there is nothing new.
  report = pkgs.writeShellScript "backup-report" ''
    set -euo pipefail
    PATH=/run/booted-system/sw/bin:$PATH
    new=$(mktemp ${status}/XXXXXX)
    zfs list -Hp -t snapshot -o name,creation -s creation -r backup/baka | ${pkgs.gawk}/bin/awk '
      { sub(/@.*/, "", $1); newest[$1] = $2 }
      END { for (d in newest) printf "backup_newest_snapshot_seconds{dataset=\"%s\"} %s\n", d, newest[d] }
    ' >"$new"
    chmod 644 "$new"
    mv "$new" ${status}/backup.prom
  '';
in
{
  services.syncoid = {
    enable = true;
    interval = "04:00";
    inherit sshKey;
    commonArgs = [
      "--no-sync-snap"
      # By default, losing recent snapshots on baka also destroys them here.
      "--no-rollback"
    ];
    commands = {
      share = pull "tank/share" "share" {
        recursive = true;
        extraArgs = daily;
      };
      documents = pull "tank/documents" "documents" { extraArgs = daily; };
      postgres = pull "tank/backups/postgres" "postgres" { extraArgs = daily; };
      # App volumes have hourly Incus snapshots. Only the newest is pulled.
      incus = pull "tank/backups/incus" "incus" {
        recursive = true;
        extraArgs = [
          "--skip-parent"
          "--no-stream"
        ];
        service.serviceConfig.ExecStopPost = [ "+${prune}" ];
      };
    };
    # Runs as root, also when a pull fails.
    service.serviceConfig.ExecStopPost = [ "+${report}" ];
  };

  services.sanoid = {
    enable = true;
    templates.pulled = {
      hourly = 0;
      daily = 30;
      monthly = 12;
      autosnap = false;
      autoprune = true;
    };
    datasets = {
      "backup/baka/share".useTemplate = [ "pulled" ];
      "backup/baka/share/media" = {
        useTemplate = [ "pulled" ];
        daily = 14;
        monthly = 0;
      };
      "backup/baka/documents".useTemplate = [ "pulled" ];
      "backup/baka/postgres" = {
        useTemplate = [ "pulled" ];
        monthly = 0;
      };
    };
  };

  systemd.services.backup-setup = {
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs.target" ];
    serviceConfig.Type = "oneshot";
    path = [
      config.boot.zfs.package
      pkgs.openssh
    ];
    script = ''
      if [ ! -e ${sshKey} ]; then
        install -d -m 700 -o syncoid -g syncoid "$(dirname ${sshKey})"
        ssh-keygen -q -t ed25519 -N "" -C aho-backup -f ${sshKey}
        chown syncoid:syncoid ${sshKey} ${sshKey}.pub
      fi
      for dataset in backup/baka backup/baka/incus; do
        zfs list "$dataset" >/dev/null 2>&1 || zfs create -o readonly=on "$dataset"
      done
      # The Syncoid jobs revoke each other's rights on backup/baka when they end.
      zfs allow syncoid create,mount,receive backup
    '';
  };
  systemd.tmpfiles.rules = [ "d ${status} 0755 root root -" ];

  programs.ssh.knownHosts.baka = {
    hostNames = [ baka ];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL/U5WgO9ylKE6lUfjmlI6HQ6Zhuk0LVFlXFphTaa6yR";
  };

  # Scraped by Alloy, which reaches aho from baka's address.
  services.prometheus.exporters = {
    node = {
      enable = true;
      enabledCollectors = [ "systemd" ];
      extraFlags = [
        "--collector.systemd.unit-include=syncoid-.+[.]service"
        "--collector.textfile.directory=${status}"
      ];
    };
    smartctl = {
      enable = true;
      # SMART reads during disk I/O reset the USB enclosure, so its drives are left out.
      devices = [ "/dev/nvme0" ];
    };
    zfs.enable = true;
    zfs-siebenmann = {
      enable = true;
      depth = 2;
    };
  };
  networking.firewall.extraInputRules = ''
    ip saddr ${baka} tcp dport { 9100, 9134, 9633, 9700 } accept
  '';
}
