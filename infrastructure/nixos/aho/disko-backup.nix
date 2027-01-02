# The two drives in the USB enclosure, apart from disko.nix so installs never touch them.
# Run once on aho, with blank drives: disko --mode format disko-backup.nix
{
  disko.devices = {
    disk = {
      backup0 = {
        type = "disk";
        device = "/dev/disk/by-id/ata-ST24000DM001-3Y7103_ZXA0KN7V";
        content = {
          type = "gpt";
          partitions.zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "backup";
            };
          };
        };
      };
      backup1 = {
        type = "disk";
        device = "/dev/disk/by-id/ata-ST24000DM001-3Y7103_ZXA0L3S4";
        content = {
          type = "gpt";
          partitions.zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "backup";
            };
          };
        };
      };
    };

    zpool.backup = {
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
