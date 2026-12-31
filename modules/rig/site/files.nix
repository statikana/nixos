# The rig's files in the browser: in Cosmo at peckhamr.com/cosmo (site repo: server/files/main.ts).
#
#   browser -> peckhamr.service (who is asking? src/lib/server/rig/files.ts)
#           -> /run/rig-files/sock -> rig-files.service (what may be read? .../rig/fs.ts)
#
# rig-files is its own unprivileged user with no network and a read-only view of the system, so it
# sees what any ordinary user would: not sops secrets, SSH host keys, /etc/shadow or the site's
# databases. Three things are opened up for it: ryan's home (an ACL on the top folder; anything
# private inside keeps its own mode), the Windows disks (group rig-disks, below), and the snapshots of
# Cosmo's folder (an ACL in cosmo.nix), for earlier versions of a file.
# The site is in group rig-files, which gets it the socket and nothing else.
#
# Over Tailscale the site also answers on https://rig.moose-hoki.ts.net:8443. That address uses its
# own local port (tailnetPort), which is how the site knows a request came over Tailscale.
{
    config,
    lib,
    pkgs,
    peckhamrSite,
    ...
}:
let
    tailnetPort = 3001;
    disksGid = 3070; # the mounts need the number

    # Windows' own partitions, by the names they get under /mnt.
    windowsDisks = {
        code = "E1D626CCCC59B343"; # hard disk
        games = "1A22B08F22B0717D"; # NVMe
        windows = "5C0E313D0E31118E"; # NVMe, C:
    };
    socket = "/run/rig-files/sock";
    # Whose Tailscale account the rig is on: at the address above, that's who needs no sign-in (site
    # repo, src/lib/server/auth/door.ts). Asked of Tailscale, because this repo is public.
    ownerFile = "/run/peckhamr-door/owner";
    places = [
        {
            label = "Vault";
            path = "/srv/vault";
            note = "All of Obsidian: classes, backpack, career, archive";
        }
        {
            label = "Hard disk: code";
            path = "/mnt/code";
            note = "Old Windows projects";
        }
        {
            label = "Windows games";
            path = "/mnt/games";
        }
        {
            label = "Windows C:";
            path = "/mnt/windows";
        }
        {
            label = "Home";
            path = "/home/ryan";
            note = "Leftovers and caches";
        }
        {
            label = "System";
            path = "/";
            note = "NixOS";
        }
    ];
in
{
    # The site believes whoever knocks there came over Tailscale (system/tailscale-only.nix).
    rig.tailscaleOnly = [
        tailnetPort
        8443
    ];

    users.users.rig-files = {
        isSystemUser = true;
        group = "rig-files";
        description = "May look at the disks, not write";
        extraGroups = [ "rig-disks" ];
    };
    users.groups.rig-files = { };
    users.groups.rig-disks.gid = disksGid;
    users.users.ryan.extraGroups = [ "rig-disks" ];

    # Read-only on purpose: writing to them while Windows is hibernated, or was shut down with Fast
    # Startup, can corrupt them. Closed to other users: C: holds a whole Windows profile.
    fileSystems = lib.mapAttrs' (
        name: uuid:
        lib.nameValuePair "/mnt/${name}" {
            device = "/dev/disk/by-uuid/${uuid}";
            fsType = "ntfs3";
            options = [
                "ro"
                "nofail"
                "x-systemd.device-timeout=30s"
                "noexec"
                "nosuid"
                "nodev"
                "uid=0"
                "gid=${toString disksGid}"
                "umask=0027"
            ];
        }
    ) windowsDisks;

    # Reading and entering /home/ryan itself, nothing below it.
    systemd.tmpfiles.rules = [
        "a+ /home/ryan - - - - u:rig-files:r-x"
        "d /srv/cosmo-snapshots 0755 root root -" # empty; rig-files has the snapshots there
    ];

    systemd.services.rig-files = {
        description = "Read-only file browser backend for the rig in Cosmo";
        unitConfig.ConditionPathExists = "${peckhamrSite}/build/rig-files.mjs"; # see website.nix
        wantedBy = [ "multi-user.target" ];
        environment = {
            RIG_FILES_SOCKET = socket;
            RIG_FILES_PLACES = builtins.toJSON places;
            UV_THREADPOOL_SIZE = "8";
        };
        serviceConfig = {
            ExecStart = "${pkgs.nodejs_24}/bin/node ${peckhamrSite}/build/rig-files.mjs";
            User = "rig-files";
            Group = "rig-files";
            RuntimeDirectory = "rig-files";
            RuntimeDirectoryMode = "0750";
            UMask = "0007";
            Restart = "always";
            RestartSec = 3;
            # Walking a big disk must not get in the way of the site or a game.
            Nice = 5;
            IOWeight = 50;
            MemoryMax = "2G";
            # read-only, no network, no privileges
            ProtectSystem = "strict";
            ProtectHome = "read-only";
            # /srv/hdd itself stays closed: the site's own files, database dumps included, are in it
            # too. Only Cosmo's snapshots belong in this folder.
            BindReadOnlyPaths = [ "-/srv/hdd/snapshots:/srv/cosmo-snapshots" ];
            InaccessiblePaths = [
                "-/srv/cosmo-snapshots/@peckhamr-files.before-plain-folders"
                "-/run/secrets"
                "-/run/secrets.d"
                "-/run/secrets-for-users.d"
                "-/var/lib/peckhamr"
                "-/root"
                "-/boot"
            ];
            PrivateTmp = true;
            PrivateDevices = true;
            PrivateNetwork = true;
            RestrictAddressFamilies = [ "AF_UNIX" ];
            CapabilityBoundingSet = "";
            NoNewPrivileges = true;
            ProtectProc = "invisible";
            ProcSubset = "pid";
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            RestrictNamespaces = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            SystemCallArchitectures = "native";
            SystemCallFilter = [ "@system-service" ];
        };
    };

    systemd.services.peckhamr = {
        environment = {
            RIG_FILES_SOCKET = socket;
            TAILNET_PORT = toString tailnetPort;
            RIG_TAILNET_URL = "https://rig.moose-hoki.ts.net:8443";
            TAILNET_OWNER_FILE = ownerFile;
            PUBLIC_ORIGIN = "https://peckhamr.com";
        };
        serviceConfig = {
            SupplementaryGroups = [ "rig-files" ];
            InaccessiblePaths = [ "-/mnt" ];
        };
    };

    systemd.services.tailscale-serve-site = {
        description = "Serve peckhamr.com on the tailnet, where the rig's files open";
        wantedBy = [ "multi-user.target" ];
        wants = [ "tailscaled.service" ];
        after = [
            "tailscaled.service"
            "peckhamr.service"
            "tailscale-serve-webui.service"
        ];
        path = [
            config.services.tailscale.package
            pkgs.jq
        ];
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            RuntimeDirectory = "peckhamr-door";
        };
        script = ''
            for _ in $(seq 60); do
                tailscale status >/dev/null 2>&1 && break
                sleep 2
            done
            tailscale status --json | jq -er '.User[.Self.UserID | tostring].LoginName' > ${ownerFile}
            tailscale serve --bg --https=8443 http://127.0.0.1:${toString tailnetPort}
        '';
    };
}
