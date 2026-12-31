# The public side of peckhamr.com: the same build as peckhamr.service (website.nix), for everyone who
# isn't Ryan (front-door.nix decides). It has a user, an empty database and a folder of its own, and
# that folder, /srv/public, holds only copies of what's published. peckhamr.service fills it (site
# repo, src/lib/server/public/publish.ts).
#
# So a mistake in a public page can't show or change anything private: this program can't see Cosmo,
# the vault, the databases, the rig's disks or any secret. The updater (deploy.nix) starts both.
{
    pkgs,
    peckhamrSite,
    ...
}:
{
    systemd.tmpfiles.rules = [ "d /srv/public 0755 peckhamr peckhamr -" ];

    rig.walls.peckhamr-public = [ ]; # it answers, and asks nobody (system/home-walls.nix)

    systemd.services.peckhamr-public = {
        description = "Public pages of peckhamr.com, with only what's published";
        wantedBy = [ "multi-user.target" ];
        after = [
            "network-online.target"
            "peckhamr.service"
        ];
        wants = [ "network-online.target" ];
        unitConfig.ConditionPathExists = "${peckhamrSite}/build/server.mjs"; # see website.nix
        environment = {
            SITE_ROLE = "public";
            PORT = "3004";
            HOST = "127.0.0.1";
            PECKHAMR_DATA = "/var/lib/peckhamr-public"; # its own index of that folder; can be deleted
            COSMO_ROOT = "/srv/public/cosmo";
            VAULT_ROOT = "/srv/public/vault";
            # set by the front door
            PROTOCOL_HEADER = "x-forwarded-proto";
            HOST_HEADER = "x-peckhamr-host";
            ADDRESS_HEADER = "x-peckhamr-client-ip";
            NODE_ENV = "production";
        };
        serviceConfig = {
            ExecStart = "${pkgs.nodejs_24}/bin/node ${peckhamrSite}/build/server.mjs";
            WorkingDirectory = peckhamrSite;
            User = "peckhamr-public";
            Group = "peckhamr-public";
            StateDirectory = "peckhamr-public";
            Restart = "always"; # also the first time, until there's something in the folder
            RestartSec = 3;
            MemoryMax = "1G";
            # Of /srv it sees only this one folder.
            TemporaryFileSystem = [ "/srv:ro" ];
            BindReadOnlyPaths = [ "/srv/public" ];
            InaccessiblePaths = [
                "-/var/lib/peckhamr"
                "-/var/lib/peckhamr-deploy"
                "-/var/lib/magic"
                "-/var/lib/magic-before-names"
                "-/mnt"
                "-/run/rig-files"
                "-/run/secrets"
                "-/run/secrets.d"
                "-/run/peckhamr-door"
            ];
            IPAddressAllow = "localhost";
            IPAddressDeny = "any";
            RestrictAddressFamilies = [
                "AF_INET"
                "AF_UNIX"
            ];
            CapabilityBoundingSet = "";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectProc = "invisible";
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
        };
    };
}
