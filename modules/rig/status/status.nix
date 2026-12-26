# The rig's health for peckhamr.com/status (owner only): every 30 s, rig_status.py writes GPU,
# memory, load, disk and service states to /run/rig-status/status.json, with temperatures, failed
# units and drive health for the site's phone alerts (website.nix: RIG_ALERTS). It runs as root because
# the site's sandbox (website.nix) can't see the GPU or other units; the site only reads the file.
#
# Beside it, for the same page: rig-storage measures what fills every disk (rig_storage.py), and
# rig-speed tests the internet connection (rig_speed.py), a few times a day each. The site keeps
# the history of all of it.
{ config, pkgs, ... }:
let
    services = [
        "front-door"
        "peckhamr"
        "peckhamr-public"
        "magic"
        "courses"
        "cloudflared-rig"
        "rig-files"
        "rig-runner"
        "rig-runs"
        "ollama"
        "open-webui"
        "chat-tools"
        "searx"
        "tailscaled"
        "syncthing"
        "vault-webdav"
        "vault-service"
    ];
in
{
    systemd.services.rig-status = {
        description = "Write the rig's health for peckhamr.com/status";
        path = [
            config.hardware.nvidia.package.bin # nvidia-smi
            pkgs.systemd
            pkgs.smartmontools
            pkgs.btrfs-progs
        ];
        environment = {
            RIG_STATUS_FILE = "/run/rig-status/status.json";
            RIG_STATUS_SERVICES = toString services;
            RIG_STATUS_DISKS = "/ /var/lib/peckhamr/files"; # the NVMe, and the hard disk with Cosmo's files
            RIG_STATUS_DRIVES = "The main disk=/dev/nvme0n1=/;Cosmo's disk=/dev/sda=/var/lib/peckhamr/files";
        };
        serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.python3}/bin/python3 ${./rig_status.py}";
            RuntimeDirectory = "rig-status";
            RuntimeDirectoryMode = "0755";
            RuntimeDirectoryPreserve = true;
            Nice = 10;
        };
    };

    systemd.services.rig-storage = {
        description = "Measure what fills the rig's disks";
        path = [
            pkgs.btrfs-progs
            pkgs.compsize
            pkgs.coreutils
            pkgs.findutils
            pkgs.util-linux # lsblk
        ];
        serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.python3}/bin/python3 ${./rig_storage.py}";
            RuntimeDirectory = "rig-status";
            RuntimeDirectoryMode = "0755";
            RuntimeDirectoryPreserve = true;
            # Reads a lot; everyone else's work goes first.
            Nice = 19;
            IOSchedulingClass = "idle";
        };
    };
    systemd.timers.rig-storage = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
            OnBootSec = "6min";
            OnUnitActiveSec = "6h";
        };
    };

    systemd.services.rig-speed = {
        description = "Test the rig's internet speed";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        path = [
            pkgs.curl
            config.services.tailscale.package
        ];
        serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.python3}/bin/python3 ${./rig_speed.py}";
            RuntimeDirectory = "rig-status";
            RuntimeDirectoryMode = "0755";
            RuntimeDirectoryPreserve = true;
        };
    };
    systemd.timers.rig-speed = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
            OnBootSec = "10min";
            OnUnitActiveSec = "4h";
            RandomizedDelaySec = "20min";
        };
    };

    systemd.timers.rig-status = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
            OnBootSec = "20s";
            OnUnitActiveSec = "30s";
            AccuracySec = "5s";
        };
    };
}
