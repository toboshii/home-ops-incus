{ config, lib, ... }:
let
  # Set to true after the cutover recreates ssdtank with disko-ssdtank.nix.
  ssdtankRecreated = true;

  # `create` applies only when a dataset is created; `set` is reapplied on every boot.
  pool = {
    atime = "off";
    compression = "lz4";
    xattr = "sa";
    acltype = "posixacl";
    dnodesize = "auto";
  };

  datasets = {
    rpool.set = pool;
    "rpool/incus".create.mountpoint = "none";
    tank.set = pool;
    "tank/share" = {
      set.recordsize = "1M";
      shared = true;
    };
    # Downloads and libraries share a dataset because hardlinks cannot cross datasets.
    "tank/share/media" = {
      set.recordsize = "1M";
      shared = true;
    };
    "tank/documents" = {
      set = {
        compression = "zstd";
        copies = "2";
      };
      shared = true;
    };
    "tank/backups".set.compression = "zstd";
    "tank/backups/baka" = { };
    "tank/backups/incus".create.mountpoint = "none";
    "tank/backups/postgres" = { };
    "tank/incus".create.mountpoint = "none";
  }
  // lib.optionalAttrs ssdtankRecreated {
    ssdtank.set = pool;
    "ssdtank/incus".create.mountpoint = "none";
  };

  hostState = [
    "rpool/root"
    "rpool/var"
  ];

  opts = attrs: lib.concatStringsSep " " (lib.mapAttrsToList (k: v: "-o ${k}=${v}") attrs);
  props = attrs: lib.concatStringsSep " " (lib.mapAttrsToList (k: v: "${k}=${v}") attrs);
in
{
  # SATA link power saving can cause CRC errors on the WTR PRO. 1 = max_performance.
  boot.kernelParams = [ "ahci.mobile_lpm_policy=1" ];

  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.extraPools = [ "tank" ] ++ lib.optional ssdtankRecreated "ssdtank";
  networking.hostId = "346d1fd3";

  services.zfs = {
    autoScrub.enable = true;
    trim.enable = true;
  };

  systemd.services.zfs-datasets = {
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs-mount.service" ];
    before = [
      "incus.service"
      "samba-smbd.service"
      "sanoid.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [ config.boot.zfs.package ];
    script = lib.concatStrings (
      lib.mapAttrsToList (name: ds: ''
        if ! zfs list ${name} >/dev/null 2>&1; then
          zfs create ${opts ((ds.create or { }) // (ds.set or { }))} ${name}
          ${lib.optionalString (ds.shared or false) "chown fifty6k:fifty6k /${name} && chmod 2775 /${name}"}
        fi
        ${lib.optionalString ((ds.set or { }) != { }) "zfs set ${props ds.set} ${name}"}
      '') datasets
    );
  };

  services.sanoid = {
    enable = true;
    templates = {
      nas = {
        hourly = 24;
        daily = 30;
        monthly = 12;
        autosnap = true;
        autoprune = true;
      };
      media = {
        hourly = 0;
        daily = 7;
        monthly = 0;
        autosnap = true;
        autoprune = true;
      };
      host = {
        hourly = 24;
        daily = 7;
        monthly = 0;
        autosnap = true;
        autoprune = true;
      };
      # Taken after the nightly dumps, for aho to pull.
      dumps = {
        hourly = 0;
        daily = 7;
        daily_hour = 3;
        daily_min = 0;
        monthly = 0;
        autosnap = true;
        autoprune = true;
      };
      # Replicated host snapshots on tank are pruned, never taken.
      replica = {
        hourly = 0;
        daily = 30;
        monthly = 0;
        autosnap = false;
        autoprune = true;
      };
    };
    datasets =
      lib.genAttrs [ "tank/share" "tank/documents" ] (_: {
        useTemplate = [ "nas" ];
      })
      // lib.genAttrs hostState (_: {
        useTemplate = [ "host" ];
      })
      // {
        "tank/share/media".useTemplate = [ "media" ];
        "tank/backups/postgres".useTemplate = [ "dumps" ];
        "tank/backups/baka" = {
          useTemplate = [ "replica" ];
          recursive = true;
        };
      };
  };

  # Host state survives a boot disk failure; /nix is rebuilt from the flake.
  services.syncoid = {
    enable = true;
    commands = lib.genAttrs hostState (source: {
      target = "tank/backups/baka/${baseNameOf source}";
    });
  };
}
