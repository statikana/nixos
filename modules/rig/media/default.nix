# Shows and films: found, downloaded, sorted and streamed from this machine.
#
#   prowlarr    keeps the list of indexers, and gives it to the next two
#   sonarr      shows: asks qBittorrent for episodes, renames them into /srv/media/tv
#   radarr      the same for films, into /srv/media/movies
#   qbittorrent downloads for both, into /srv/media/_torrents
#   jellyfin    streams the library to phones, TVs and browsers
#
# All but Prowlarr run as one user, `media`: a torrent client that can't move its files into the
# library, or a library the player can't read, is the usual way this setup breaks. Prowlarr never
# touches the files. Downloads and library are on one btrfs subvolume, so an import is a hard link
# and takes no extra space while the torrent is still shared.
#
# Jellyfin is open on the home network, for TVs without Tailscale. The rest is Tailscale only, and
# nothing here is on the internet. The torrent client takes no connections from it. All of it goes
# out through the VPN or not at all: with that off there are no searches, downloads or posters, and
# what's in the library still plays (rig.vpn.only, ../settings/default.nix).
#
# What's set in the apps themselves, once, and lives in /var/lib. They reach each other at
# 127.0.0.1, and only on the ports in rig.walls below:
#   - Sonarr and Radarr: a login, the root folder (tv, movies), renaming, qBittorrent as download client
#   - Prowlarr: a login, the indexers, Sonarr and Radarr under Apps
#   - Jellyfin: a login, a library for each folder, and a scan once the first file is in it: it
#     doesn't watch a folder that was empty
{
    config,
    lib,
    pkgs,
    ...
}:
let
    media = "/srv/media"; # the mount: hosts/rig/disk.nix
    user = "media";
    group = "media";
    ports = {
        jellyfin = 8096;
        sonarr = 8989;
        radarr = 7878;
        prowlarr = 9696;
        qbittorrent = 8085; # its own 8080 is Open WebUI here
    };
in
{
    # The torrent client talks to strangers, so none of this gets to the house, the tailnet or the
    # rest of the rig (system/home-walls.nix).
    rig.walls = {
        media = [
            ports.qbittorrent
            ports.prowlarr
        ];
        prowlarr = [
            ports.sonarr
            ports.radarr
        ];
    };

    users.users = {
        media = {
            description = "Downloads and streams shows and films";
            home = "/var/lib/media"; # .NET wants one
            createHome = true;
        };
        prowlarr.description = "Keeps the list of indexers";
    };

    # Before the mount, which needs the subvolume.
    systemd.services.media-folder = {
        description = "The library's folder on the hard disk, and who may enter";
        unitConfig.RequiresMountsFor = [ "/srv/hdd" ];
        path = [ pkgs.btrfs-progs ];
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
        };
        script = ''
            # Root only: the site's nightly dumps are in it, and readable to whoever gets this far.
            chown root:root /srv/hdd
            chmod u=rwx,go=,g-s /srv/hdd

            at=/srv/hdd/@media
            [ -e $at ] || btrfs subvolume create $at
            # setgid: what's put in by hand gets the group too.
            for dir in $at $at/_torrents $at/_torrents/.incomplete $at/tv $at/movies; do
                install -d -m 2770 -o ${user} -g ${group} $dir
            done
        '';
    };

    # Without the disk these stay stopped, instead of filling the folder under the mount.
    systemd.services.sonarr.unitConfig.RequiresMountsFor = [ media ];
    systemd.services.radarr.unitConfig.RequiresMountsFor = [ media ];

    services.jellyfin = {
        enable = true;
        inherit user group;
        # The 4090 decodes and encodes, so a 4K HDR film on a phone doesn't keep the processor busy.
        # Written on the first start; after that Jellyfin's own settings page decides.
        hardwareAcceleration = {
            enable = true;
            type = "nvenc";
            device = "/dev/nvidia0";
        };
        transcoding = {
            enableToneMapping = true;
            enableSubtitleExtraction = true;
            # Both are off unless asked for, and then the card does nothing.
            enableHardwareEncoding = true;
            hardwareDecodingCodecs = lib.genAttrs [
                "h264"
                "hevc"
                "hevc10bit"
                "vc1"
                "vp8"
                "vp9"
                "av1"
            ] (_: true);
        };
    };
    systemd.services.jellyfin = {
        unitConfig.RequiresMountsFor = [ media ];
        # The module allows the card alone, and NVENC opens these too.
        serviceConfig.DeviceAllow = [
            "/dev/nvidiactl rw"
            "/dev/nvidia-modeset rw"
            "/dev/nvidia-uvm rw"
            "/dev/nvidia-uvm-tools rw"
        ];
    };
    networking.firewall.allowedTCPPorts = [ ports.jellyfin ];

    services.sonarr = {
        enable = true;
        inherit user group;
        settings.server.port = ports.sonarr;
    };

    services.radarr = {
        enable = true;
        inherit user group;
        settings.server.port = ports.radarr;
    };

    services.prowlarr = {
        enable = true;
        settings.server.port = ports.prowlarr;
    };
    # A user that's always the same one: the walls go by whose connection it is.
    systemd.services.prowlarr.serviceConfig = {
        DynamicUser = lib.mkForce false;
        User = "prowlarr";
        Group = "prowlarr";
        StateDirectoryMode = "0700";
        # What DynamicUser came with.
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        RemoveIPC = true;
        RestrictSUIDSGID = true;
    };

    # Its config file is written again at every start, so a setting changed in the web page is gone
    # after a restart: change it here.
    services.qbittorrent = {
        enable = true;
        inherit user group;
        webuiPort = ports.qbittorrent;
        torrentingPort = 51413;
        extraArgs = [ "--confirm-legal-notice" ];
        serverConfig = {
            LegalNotice.Accepted = true;
            BitTorrent.Session = {
                DefaultSavePath = "${media}/_torrents";
                TempPath = "${media}/_torrents/.incomplete";
                TempPathEnabled = true;
                # Looks for others on the home network, which the walls refuse anyway.
                LSDEnabled = false;
            };
            Network.PortForwardingEnabled = false; # the same: asks the router for an open port
            Preferences.General.Locale = "en";
            WebUI = {
                Username = "admin";
                Password_PBKDF2 = ''"@password@"''; # filled in below
            };
        };
    };
    # The password itself is qbittorrent-password in the same file. The hash is PBKDF2 (SHA-512,
    # 100000 rounds, 16 bytes of salt, 64 of key): @ByteArray(<salt>:<key>), both in base64.
    sops.secrets.qbittorrent-password-hash = {
        owner = user;
        restartUnits = [ "qbittorrent.service" ];
    };
    systemd.services.qbittorrent = {
        unitConfig.RequiresMountsFor = [ media ];
        serviceConfig.ExecStartPre = lib.mkAfter [
            "${lib.getExe pkgs.replace-secret} @password@ ${config.sops.secrets.qbittorrent-password-hash.path} ${config.services.qbittorrent.profileDir}/qBittorrent/config/qBittorrent.conf"
        ];
    };
}
