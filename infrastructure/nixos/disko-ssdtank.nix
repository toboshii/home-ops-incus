# Run once on baka after the ssdtank data is copied to tank:
#   disko --mode destroy disko-ssdtank.nix && disko --mode format disko-ssdtank.nix
# Then set ssdtankRecreated = true in storage.nix and run `task infra:host:apply`.
{
  disko.devices = {
    disk = {
      ssdtank0 = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-TEAM_TM8FPK002T_TPBF2503280040201068_1";
        content = {
          type = "gpt";
          partitions.zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "ssdtank";
            };
          };
        };
      };
      ssdtank1 = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-TEAM_TM8FPK002T_TPBF2503280040201342_1";
        content = {
          type = "gpt";
          partitions.zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "ssdtank";
            };
          };
        };
      };
    };

    zpool.ssdtank = {
      type = "zpool";
      mode = "mirror";
      options.ashift = "12";
      rootFsOptions = {
        mountpoint = "none";
        atime = "off";
        compression = "lz4";
        xattr = "sa";
        acltype = "posixacl";
        dnodesize = "auto";
      };
    };
  };
}
