# The Obsidian vault's hub: /srv/vault. The vault is the source of truth for notes; this copy is the
# one everything else on the rig uses.
#
#   laptop   Obsidian edits ~/obsidian/umich, Syncthing keeps it and /srv/vault the same
#            (home/laptop/vault.nix)
#   iPhone   Obsidian's Remotely Save plugin, over WebDAV at https://rig.moose-hoki.ts.net:8444
#            (never on the laptop as well: two sync tools on one folder)
#   GitHub   vault-git, every 15 minutes (statikana/obsidian, private)
#   chat     vault-search keeps Open WebUI's #vault in step; vault-service has its tools
#   photos and lectures   vault-service files what the rig's jobs wrote (~/statikana/rig-runner/vault)
#   website  reads classes/ and "Lecture Data"/ and nothing else (below)
#
# All of it is tailnet only and runs as the user `vault`. Its group may read. Undo: old versions in
# /var/lib/vault/versions (90 days), snapshots in /srv/vault-snapshots, git history on GitHub.
{
    config,
    inputs,
    lib,
    pkgs,
    ...
}:
let
    root = "/srv/vault";
    state = "/var/lib/vault";
    webdavPort = 8090;
    syncPort = 22000;
    rigIp = "100.101.139.22"; # fixed Tailscale address
    peers = import ../../../lib/vault-sync.nix;

    asVault = {
        User = "vault";
        Group = "vault";
        UMask = "0027";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ReadWritePaths = [
            root
            state
        ];
    };
    needsVault = {
        unitConfig.RequiresMountsFor = [ root ];
        after = [
            "vault-folder.service"
            "network-online.target"
        ];
        requires = [ "vault-folder.service" ];
        wants = [ "network-online.target" ];
    };
in
{
    users.users.vault = {
        isSystemUser = true;
        group = "vault";
        home = state;
    };
    users.groups.vault = { };
    users.users.ryan.extraGroups = [ "vault" ]; # to read; edits belong in Obsidian

    systemd.services.vault-folder = {
        description = "The vault's folder and who may read it";
        wantedBy = [ "multi-user.target" ];
        path = [ pkgs.btrfs-progs ];
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
        };
        script = ''
            # Subvolumes of their own, for the snapshots.
            [ -e ${root} ] || btrfs subvolume create ${root}
            mkdir -p ${root}-snapshots ${state}/versions
            chmod 0700 ${root}-snapshots
            chown vault:vault ${root} ${state} ${state}/versions
            chmod 2750 ${root}
            chmod 0700 ${state}
        '';
    };

    # ---------------------------------------------------------------- laptop
    services.syncthing = {
        enable = true;
        user = "vault";
        group = "vault";
        dataDir = state;
        configDir = "${state}/syncthing";
        guiAddress = "127.0.0.1:8384";
        overrideDevices = true;
        overrideFolders = true;
        settings = lib.recursiveUpdate peers.settings {
            options.listenAddresses = [ "tcp://${rigIp}:${toString syncPort}" ];
            devices.laptop = {
                id = peers.ids.laptop;
                addresses = [ "dynamic" ]; # it calls us
            };
            folders.vault = {
                path = root;
                devices = [ "laptop" ];
                versioning = {
                    type = "staggered";
                    fsPath = "${state}/versions";
                    params.maxAge = toString (90 * 86400);
                };
            };
        };
    };
    systemd.services.syncthing = lib.mkMerge [
        needsVault
        { serviceConfig.UMask = lib.mkForce "0027"; }
    ];

    # ---------------------------------------------------------------- iPhone
    # RCLONE_USER and RCLONE_PASS; the password alone is vault-webdav-password in the same file.
    sops.secrets.vault-webdav-env.restartUnits = [ "vault-webdav.service" ];
    systemd.services.vault-webdav = lib.mkMerge [
        needsVault
        {
            description = "The vault for Obsidian on the iPhone (WebDAV)";
            wantedBy = [ "multi-user.target" ];
            serviceConfig = asVault // {
                EnvironmentFile = config.sops.secrets.vault-webdav-env.path;
                Environment = "RCLONE_CONFIG=/dev/null";
                ExecStart = lib.concatStringsSep " " [
                    # Remotely Save always works in a folder named after the vault, so the vault has to be
                    # served as /umich. Served at the top, it makes a second copy inside the vault.
                    "${lib.getExe pkgs.rclone} serve webdav \":combine,upstreams='umich=${root}':\""
                    "--addr 127.0.0.1:${toString webdavPort}"
                    # Changes from the laptop must show at once.
                    "--dir-cache-time 1s --poll-interval 0"
                    "--exclude '/umich/.st*/**' --exclude '/umich/.stignore'"
                ];
                Restart = "always";
                RestartSec = 5;
            };
        }
    ];
    systemd.services.tailscale-serve-vault = {
        description = "Serve the vault's WebDAV on the tailnet over HTTPS";
        wantedBy = [ "multi-user.target" ];
        wants = [ "tailscaled.service" ];
        after = [
            "tailscaled.service"
            "tailscale-serve-webui.service"
            "tailscale-serve-site.service"
        ];
        path = [ config.services.tailscale.package ];
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
        };
        script = ''
            for _ in $(seq 60); do
                tailscale status >/dev/null 2>&1 && break
                sleep 2
            done
            tailscale serve --bg --https=8444 http://127.0.0.1:${toString webdavPort}
        '';
    };

    # ---------------------------------------------------------------- GitHub
    # A deploy key that opens statikana/obsidian only.
    sops.secrets.vault-github-key.owner = "vault";
    systemd.services.vault-git = lib.mkMerge [
        needsVault
        {
            description = "Save the vault to GitHub";
            path = [
                pkgs.git
                pkgs.openssh
            ];
            environment = {
                VAULT = root;
                GIT_DIR = "${state}/git"; # outside the vault: nothing that syncs it should see this
                GIT_WORK_TREE = root;
                GIT_SSH_COMMAND = "ssh -i ${config.sops.secrets.vault-github-key.path} -o IdentitiesOnly=yes -o UserKnownHostsFile=${../../../lib/github-known-hosts} -o StrictHostKeyChecking=yes";
            };
            serviceConfig = asVault // {
                Type = "oneshot";
                ExecStart = "${pkgs.bash}/bin/bash ${./vault-git.sh}";
                TimeoutStartSec = "5min";
            };
        }
    ];
    systemd.timers.vault-git = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
            OnBootSec = "4min";
            OnUnitActiveSec = "15min";
        };
    };

    # ---------------------------------------------------------------- chat
    systemd.services.vault-search = lib.mkMerge [
        needsVault
        {
            description = "Keep the chat's #vault search in step with the vault";
            path = [ config.services.tailscale.package ];
            environment = {
                AUTO_VAULT_ROOT = root;
                HOME = state;
            };
            serviceConfig = asVault // {
                Type = "oneshot";
                ExecStart = "${lib.getExe pkgs.python3} ${./vault_search.py}";
                TimeoutStartSec = "30min";
            };
        }
    ];
    systemd.timers.vault-search = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
            OnBootSec = "6min";
            OnUnitActiveSec = "15min";
        };
    };

    # ---------------------------------------------------------------- writing
    # The one program here that writes notes: tools for the chat models on 127.0.0.1:8765, and a
    # socket where the website can hand in a finished page or lecture. Group vault may use the socket.
    systemd.services.vault-service = lib.mkMerge [
        needsVault
        {
            description = "Writes notes in the vault, for the chat models and the website";
            wantedBy = [ "multi-user.target" ];
            before = [ "peckhamr.service" ];
            environment = {
                VAULT_ROOT = root;
                VAULT_STATE = "${state}/service"; # backups and edits.log
                VAULT_SOCKET = "/run/vault/sock";
                PYTHONDONTWRITEBYTECODE = "1";
            };
            serviceConfig = asVault // {
                ExecStart = "${
                    pkgs.python3.withPackages (ps: [
                        ps.mcp
                        ps.uvicorn
                        ps.starlette
                    ])
                }/bin/python ${inputs.rig-runner}/vault/service.py";
                RuntimeDirectory = "vault";
                RuntimeDirectoryMode = "0750";
                Restart = "always";
                RestartSec = 5;
            };
        }
    ];

    # ---------------------------------------------------------------- snapshots
    services.btrbk.instances.vault = {
        onCalendar = "hourly";
        settings = {
            snapshot_preserve_min = "2h";
            snapshot_preserve = "48h 60d";
            volume."/srv" = {
                snapshot_dir = "vault-snapshots";
                subvolume."vault" = { };
            };
        };
    };
    systemd.services.btrbk-vault.after = [ "vault-folder.service" ];

    # ---------------------------------------------------------------- website
    # Class notes only, and only to read. The rest of the vault opens in Cosmo over Tailscale,
    # through rig-files, like the rig's disks (files.nix).
    systemd.services.peckhamr = {
        after = [ "vault-folder.service" ];
        environment.VAULT_ROOT = root;
        environment.VAULT_SOCKET = "/run/vault/sock";
        serviceConfig = {
            SupplementaryGroups = [ "vault" ];
            TemporaryFileSystem = [ "${root}:ro" ];
            BindReadOnlyPaths = [
                "-${root}/classes"
                ''"-${root}/Lecture Data"''
            ];
            InaccessiblePaths = [
                "-${root}-snapshots"
                "-${state}"
            ];
        };
    };
    systemd.services.rig-files.serviceConfig = {
        SupplementaryGroups = [ "vault" ];
        InaccessiblePaths = [ "-${state}" ];
    };
}
