# Disk layout (disko). The NVMe also holds Windows 11 and a games volume, so disko
# never touches the partition table: it only formats and mounts two partitions that
# hosts/rig/install.sh adds in the free space (~700 GB), found by their GPT labels.
#
#   rig-esp    1 GiB  vfat   /boot   NixOS's own ESP (Windows keeps its own)
#   rig-nixos  rest   btrfs          subvolumes below, all zstd-compressed
#
# disko formats a partition only if it has no filesystem yet, and destroy = false
# keeps `disko --mode destroy` away from both. Windows' partitions aren't listed.
{ ... }:
let
    opts = [
        "compress=zstd"
        "noatime"
    ];
in
{
    disko.devices.disk = {
        rig-esp = {
            type = "disk";
            device = "/dev/disk/by-partlabel/rig-esp";
            destroy = false;
            content = {
                type = "filesystem";
                format = "vfat";
                extraArgs = [
                    "-n"
                    "RIG-ESP"
                ];
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
            };
        };

        rig-nixos = {
            type = "disk";
            device = "/dev/disk/by-partlabel/rig-nixos";
            destroy = false;
            content = {
                type = "btrfs";
                extraArgs = [
                    "-L"
                    "rig-nixos"
                ];
                subvolumes = {
                    "@root" = {
                        mountpoint = "/";
                        mountOptions = opts;
                    };
                    "@nix" = {
                        mountpoint = "/nix";
                        mountOptions = opts;
                    };
                    "@home" = {
                        mountpoint = "/home";
                        mountOptions = opts;
                    };
                    # Service data (Magic SQLite, Jellyfin config, runner state). Its own
                    # subvolume so it can be snapshotted and backed up on its own.
                    "@var-lib" = {
                        mountpoint = "/var/lib";
                        mountOptions = opts;
                    };
                    "@log" = {
                        mountpoint = "/var/log";
                        mountOptions = opts;
                    };
                    # AI datasets and checkpoints, capped by modules/rig/storage.nix so a
                    # dataset can't fill the disk and stop services from writing.
                    "@srv-ml" = {
                        mountpoint = "/srv/ml";
                        mountOptions = opts;
                    };
                    "@snapshots" = {
                        mountpoint = "/.snapshots";
                        mountOptions = opts;
                    };
                };
            };
        };
    };

    # NixOS creates users' home folders before systemd mounts the other filesystems, so
    # without this a new user's home lands on @root and the @home mount hides it.
    fileSystems."/home".neededForBoot = true;
}
