# Disk layout (disko). The NVMe also holds Windows 11 and a games volume, so disko
# never touches the partition table: it only formats and mounts two partitions that
# hosts/rig/install.sh adds in the free space (~700 GB), found by their GPT labels.
#
#   rig-esp    1 GiB  vfat   /boot   NixOS's own ESP (Windows keeps its own)
#   rig-nixos  rest   btrfs          subvolumes below, all zstd-compressed
#
# disko formats a partition only if it has no filesystem yet, and destroy = false
# keeps `disko --mode destroy` away from both. Windows' partitions aren't listed.
#
# The 4 TB hard disk (Seagate ST4000DM004) holds one btrfs volume, `rig-hdd`, over the two
# partitions on either side of Windows' old `code` partition (NTFS, 300 GiB):
#
#   rig-hdd-2  2.7 TiB  btrfs    was Windows' `steam` until 2026-12-23
#   (code)     300 GiB  ntfs     Windows', mounted read-only by modules/rig/site/files.nix
#   rig-hdd    632 GiB  btrfs    one subvolume per use, mounted below
#
# It isn't in disko, so an install never touches it: what's on it survives a reinstall.
# Made by hand (sfdisk --append, mkfs.btrfs -L rig-hdd, later `btrfs device add` for rig-hdd-2).
# Mounting either partition mounts the whole volume, once udev has seen both.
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
                    # AI datasets and checkpoints, capped by modules/rig/system/storage.nix so a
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

    # Cosmo Drive's files (modules/rig/site/cosmo.nix), and the volume itself for its snapshots.
    fileSystems."/srv/cosmo" = {
        device = "/dev/disk/by-partlabel/rig-hdd";
        fsType = "btrfs";
        options = opts ++ [
            "subvol=@cosmo"
            "nofail"
            "x-systemd.device-timeout=30s"
        ];
    };
    fileSystems."/srv/hdd" = {
        device = "/dev/disk/by-partlabel/rig-hdd";
        fsType = "btrfs";
        options = opts ++ [
            "subvolid=5"
            "nofail"
            "x-systemd.device-timeout=30s"
        ];
    };

    # Shows and films (modules/rig/media). A mount of its own, because whoever gets into /srv/hdd can
    # read the site's nightly dumps. The service makes the subvolume when it isn't there yet.
    fileSystems."/srv/media" = {
        device = "/dev/disk/by-partlabel/rig-hdd";
        fsType = "btrfs";
        options = opts ++ [
            "subvol=@media"
            "nofail"
            "x-systemd.device-timeout=30s"
            "x-systemd.requires=media-folder.service"
        ];
    };

    # peckhamr.com's file bucket: note images, uploads, Studio files, nightly dumps. The
    # databases stay on the NVMe (modules/rig/site/website.nix). nofail: the rig still boots without
    # the disk, and the site stays stopped rather than start with an empty drive.
    fileSystems."/var/lib/peckhamr/files" = {
        device = "/dev/disk/by-partlabel/rig-hdd";
        fsType = "btrfs";
        options = opts ++ [
            "subvol=@peckhamr-files"
            "nofail"
            "x-systemd.device-timeout=30s"
        ];
    };
}
