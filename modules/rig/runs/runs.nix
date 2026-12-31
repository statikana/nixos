# Ryan's own scripts and a few commands, from peckhamr.com/status/runs/ over Tailscale (site repo:
# src/lib/server/runner/runs.ts). rig_runs.py says how it works and who gets the GPU first.
#
# A script is Runs/<name>/run.sh or run.py in Cosmo. It runs as `rig-run`, which can see that folder,
# a cache of its own (/var/cache/rig-run: uv, pip, models), the internet and the GPU. Not the rest of
# Cosmo, the vault, the databases, any secret, the home network, or a service on this machine.
#
# Logs: journalctl -u rig-runs for the service, /var/lib/rig-runs/<id>.log for what a script said.
{ pkgs, ... }:
let
    sandbox = pkgs.writeText "rig-run-sandbox.json" (
        builtins.toJSON [
            "TemporaryFileSystem=/srv"
            "CacheDirectory=rig-run"
            "Environment=HOME=/var/cache/rig-run XDG_CACHE_HOME=/var/cache/rig-run/cache"
            "Environment=PATH=${
                pkgs.lib.makeBinPath (
                    with pkgs;
                    [
                        bashInteractive
                        coreutils
                        curl
                        ffmpeg-headless
                        findutils
                        gawk
                        gcc
                        git
                        gnugrep
                        gnumake
                        gnused
                        gnutar
                        gzip
                        imagemagick
                        jq
                        nodejs_24
                        poppler-utils
                        python3
                        unzip
                        uv
                        xz
                    ]
                )
            }:/run/current-system/sw/bin"
            # Python wheels and downloaded programs run as they are (gpu/ml.nix), and find the driver.
            "Environment=NIX_LD=/run/current-system/sw/share/nix-ld/lib/ld.so NIX_LD_LIBRARY_PATH=/run/current-system/sw/share/nix-ld/lib LD_LIBRARY_PATH=/run/opengl-driver/lib:/run/current-system/sw/share/nix-ld/lib"
            "UMask=0007"
            # the internet, and nothing at home
            "IPAddressDeny=127.0.0.0/8 ::1/128 10.0.0.0/8 100.64.0.0/10 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 fc00::/7 fe80::/10"
            "RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK"
            # Games, the site and jobs come first.
            "Nice=15"
            "IOWeight=20"
            "CPUWeight=20"
            "CPUQuota=1000%" # 10 of the 16 threads: the case gets hot when the GPU works too
            "MemoryMax=20G"
            "TasksMax=4096"
            "OOMScoreAdjust=700"
            "RuntimeMaxSec=7d"
            # the usual walls
            "InaccessiblePaths=-/mnt -/var/lib/peckhamr -/var/lib/peckhamr-deploy -/var/lib/magic -/var/lib/magic-before-names -/var/lib/rig-runs -/run/secrets -/run/secrets.d -/run/rig-files -/run/rig-runs -/run/rig-gpu -/run/peckhamr-door -/run/dbus -/run/tailscale -/nix/var/nix/daemon-socket"
            "ProtectSystem=strict"
            "ProtectHome=yes"
            "PrivateTmp=yes"
            "ProtectProc=invisible"
            "ProtectKernelTunables=yes"
            "ProtectKernelModules=yes"
            "ProtectKernelLogs=yes"
            "ProtectControlGroups=yes"
            "ProtectClock=yes"
            "ProtectHostname=yes"
            "NoNewPrivileges=yes"
            "CapabilityBoundingSet="
            "RestrictSUIDSGID=yes"
            "RestrictNamespaces=yes"
            "LockPersonality=yes"
        ]
    );
in
{
    users.users.rig-run = {
        isSystemUser = true;
        group = "rig-run";
        description = "Ryan's own scripts, from Status > Runs";
        home = "/var/cache/rig-run";
    };
    users.groups.rig-run = { };

    systemd.tmpfiles.rules = [
        "d /run/rig-runs 0755 root root -"
        "d /run/rig-runs/ask 0770 root peckhamr -" # what the site asks for
        "d /var/lib/rig-runs 0750 root peckhamr -" # what it may read
    ];

    systemd.services.rig-runs = {
        description = "Ryan's scripts and commands, from Status";
        wantedBy = [ "multi-user.target" ];
        after = [
            "rig-gpu.service"
            "srv-cosmo.mount"
        ];
        path = [
            pkgs.acl
            pkgs.coreutils
            pkgs.systemd
            "/run/current-system/sw" # nvidia-smi
        ];
        environment.RIG_RUNS_SANDBOX = "${sandbox}";
        serviceConfig = {
            ExecStart = "${pkgs.python3}/bin/python3 -u ${./rig_runs.py}";
            Restart = "always";
            RestartSec = 5;
            UMask = "0027";
            Group = "peckhamr"; # so the site can read what it writes
        };
    };

    systemd.services.peckhamr.serviceConfig.ReadWritePaths = [ "-/run/rig-runs/ask" ];
}
