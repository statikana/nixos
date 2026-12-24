# The rig's health for peckhamr.com/status (owner only): every 30 s, rig_status.py writes GPU,
# memory, load, disk and service states to /run/rig-status/status.json, with temperatures, failed
# units and drive health for the site's phone alerts (website.nix: RIG_ALERTS). It runs as root because
# the site's sandbox (website.nix) can't see the GPU or other units; the site only reads the file.
{ config, pkgs, ... }:
let
    services = [
        "peckhamr"
        "magic"
        "cloudflared-rig"
        "rig-files"
        "rig-runner"
        "ollama"
        "open-webui"
        "courses-mcp"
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

    systemd.timers.rig-status = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
            OnBootSec = "20s";
            OnUnitActiveSec = "30s";
            AccuracySec = "5s";
        };
    };
}
