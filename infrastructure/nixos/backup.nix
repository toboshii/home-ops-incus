# Copies app volumes to tank, backs up to a NameCrane Crate, and lets aho pull snapshots.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Volumes that cannot be rebuilt from this repository, as PROJECT_VOLUME.
  volumes = [
    "homelab_bazarr"
    "homelab_grafana"
    "homelab_jellyfin"
    "homelab_pocket-id"
    "homelab_postgres"
    "homelab_prowlarr"
    "homelab_qbittorrent"
    "homelab_radarr"
    "homelab_sabnzbd"
    "homelab_seerr"
    "homelab_silo"
    "homelab_sonarr"
  ];
  dataset = volume: "ssdtank/incus/custom/${volume}";

  # A sub-user with the append-only option, so baka cannot delete its backups.
  crate = {
    host = "cg8va6t7.crates.workspace.org";
    user = "cg8va6t7-homelab";
    hostPublicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFSsOTeNAogT3PkCNGGXAdlkikAcD3x8N+xo2sSvi1d9";
  };
  # Created on baka. Add its public half to the sub-user.
  sshKey = "/var/lib/borgbackup/id_ed25519";
  dumps = "/tank/backups/postgres";
  status = "/var/lib/borgbackup-status";
in
{
  # Mirrors the hourly Incus snapshots, including their expiry.
  services.syncoid.commands = lib.listToAttrs (
    map (
      volume:
      lib.nameValuePair (dataset volume) {
        target = "tank/backups/incus/${volume}";
        recvOptions = "u";
        localTargetAllow = config.services.syncoid.localTargetAllow ++ [ "destroy" ];
        extraArgs = [
          "--no-sync-snap"
          "--delete-target-snapshots"
        ];
      }
    ) volumes
  );

  programs.ssh.knownHosts.crate = {
    hostNames = [ crate.host ];
    publicKey = crate.hostPublicKey;
  };

  # `borg-job-crate` runs Borg with these settings, for example to list or extract archives.
  services.borgbackup.jobs.crate = {
    repo = "ssh://${crate.user}@${crate.host}/./baka";
    encryption = {
      mode = "repokey-blake2";
      passCommand = "${pkgs.writeShellScript "borg-passphrase" ''
        SOPS_AGE_SSH_PRIVATE_KEY_FILE=/etc/ssh/ssh_host_ed25519_key exec ${pkgs.sops}/bin/sops decrypt --extract '["BORG_PASSPHRASE"]' ${../../secrets/production.sops.env}
      ''}";
    };
    environment.BORG_RSH = "ssh -i ${sshKey} -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o ServerAliveInterval=30";
    compression = "auto,zstd";
    persistentTimer = true;
    paths = [
      "documents"
      "incus"
      dumps
    ];
    readWritePaths = [ dumps ];
    preHook = ''
      umask 077
      INCUS_CONF=$(mktemp -d)
      export INCUS_CONF

      postgres() {
        incus exec -T postgres --project homelab -- sh -c 'PGPASSWORD=$POSTGRES_PASSWORD exec "$@"' sh "$@" </dev/null
      }
      databases=$(postgres psql -XAt -U postgres -c 'SELECT datname FROM pg_database WHERE NOT datistemplate')
      # A failed dump leaves the previous ones in place.
      rm -rf ${dumps}/new
      mkdir ${dumps}/new
      postgres pg_dumpall -U postgres --globals-only >${dumps}/new/globals.sql
      for database in $databases; do
        postgres pg_dump -U postgres -Fc -Z0 "$database" >"${dumps}/new/$database.dump"
      done
      rm -f ${dumps}/*.dump
      mv ${dumps}/new/* ${dumps}/
      rmdir ${dumps}/new

      # Snapshots hold still while Borg reads them. The mounts disappear with the service.
      mount_newest_snapshot() {
        mkdir -p "$2"
        mount -t zfs "$(zfs list -H -t snapshot -o name -s creation "$1" | tail -n 1)" "$2"
      }
      cd "$RUNTIME_DIRECTORY"
      mount_newest_snapshot tank/documents documents
      ${lib.concatMapStrings (volume: ''
        mount_newest_snapshot ${dataset volume} incus/${volume}
      '') (lib.remove "homelab_postgres" volumes)}
    '';
    # The space is only freed when the Crate's master login runs `borg compact`.
    prune.keep = {
      daily = 7;
      weekly = 4;
      monthly = 12;
    };
    # The node exporter reports the file's age, which a reboot does not reset.
    postPrune = ''
      install -m 644 /dev/null ${status}/crate.prom
    '';
  };

  systemd.services.borgbackup-key = {
    wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionPathExists = "!${sshKey}";
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "borgbackup";
      StateDirectoryMode = "0700";
    };
    script = ''
      ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -C baka-crate -f ${sshKey}
    '';
  };

  systemd.services.borgbackup-job-crate = {
    after = [
      "borgbackup-key.service"
      "incus.service"
      "zfs-datasets.service"
    ];
    path = [
      config.boot.zfs.package
      config.virtualisation.incus.clientPackage
      pkgs.util-linux
    ];
    serviceConfig = {
      RuntimeDirectory = "borgbackup";
      RuntimeDirectoryMode = "0700";
      StateDirectory = "borgbackup-status";
    };
  };

  # aho pulls with this account, which can only send these datasets.
  users.groups.aho = { };
  users.users.aho = {
    isSystemUser = true;
    group = "aho";
    useDefaultShell = true;
    # Created on aho.
    openssh.authorizedKeys.keys = [
      ''from="10.20.0.11",restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA/tYvreVUb7xjAi5V1a2fu79Qcq9Co+lXWikEPPLsvp aho-backup''
    ];
  };
  systemd.services.aho-send = {
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs-datasets.service" ];
    requires = [ "zfs-datasets.service" ];
    serviceConfig.Type = "oneshot";
    path = [ config.boot.zfs.package ];
    script = ''
      for dataset in tank/share tank/documents tank/backups/incus tank/backups/postgres; do
        zfs allow aho send "$dataset"
      done
    '';
  };

  services.prometheus.exporters.node = {
    enabledCollectors = [ "systemd" ];
    extraFlags = [
      "--collector.systemd.unit-include=(borgbackup-job|syncoid)-.+[.]service"
      "--collector.textfile.directory=${status}"
    ];
  };
}
