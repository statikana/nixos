# A large library of shows and movies, downloaded and streamed from this machine.
#
#   prowlarr (9696)  finds torrents on public indexers (Jackett-style, no accounts needed)
#   sonarr   (8989)  TV: watches shows, grabs new episodes, renames into /srv/hdd/media/tv
#   radarr   (7878)  movies: same idea, into /srv/hdd/media/movies
#   qbittorrent (8085 web, 51413 torrents) downloads for all three, into /srv/hdd/media/_torrents
#   jellyfin (8096)  streams the finished library to phones, TVs, browsers
#
# Four of the five run as one user, `media` (Prowlarr runs as DynamicUser and never
# touches the media tree), and all read and write under /srv/hdd/media, so no
# permissions are needed between them. Their own config stays on the NVMe at
# /var/lib/<service> (snapshotted, see disk.nix); the media itself lives on the 4 TB HDD.
#
# Why one user instead of the defaults (jellyfin/sonarr/...): a torrent client that cannot
# move its files into the library, or a library the players cannot read, is the usual way
# this setup breaks. Sharing one user and one folder avoids that.
#
# Ports are tailnet and home only: firewall.trustedInterfaces already covers tailscale0,
# and the rig's firewall only opens 22 publicly. No Cloudflare, no public Jellyfin.
# To reach them: http://192.168.1.47:<port> at home, http://100.101.139.22:<port> over Tailscale.
#
# qBittorrent's login is admin with the password set 2026-12-31 (see the
# Password_PBKDF2 hash in Nix below). Change it in the Web UI, then copy the new
# hash back into Nix. Its download folder is already /srv/hdd/media/_torrents, set
# in Nix above. The *arr services use /srv/hdd/media/_torrents as their download client
# root folder,
# /srv/hdd/media/tv and /srv/hdd/media/movies as their root folders, and Jellyfin gets
# one library per folder. Add indexers in Prowlarr (Settings > Indexers > Add > Public),
# then link Prowlarr into Sonarr and Radarr (Settings > Indexers > + > Prowlarr) and
# add qBittorrent as a download client in both.
#
# No VPN is set up: the torrent client talks to the internet directly. If the ISP gets
# picky, run qbittorrent behind a VPN tunnel or a proxy and leave everything else alone.
{
    pkgs,
    ...
}:
let
    media = "/srv/hdd/media";
    user = "media";
    group = "media";

in
{
    users.users.media = {
        isSystemUser = true;
        inherit group;
        description = "Downloads and streams the media library";
        # A real home: Sonarr/Radarr run as .NET apps and want one (HOME=/var/empty
        # is Prowlarr's, not theirs).
        home = "/var/lib/media";
        createHome = true;
    };
    users.groups.media = { };

    # btrfs mounts with root:root 0700, so the media user cannot enter /srv/hdd
    # at all. Open the mount point itself to the media group (once, after the
    # mount) and build the media tree below it. This must be a service, not
    # systemd.tmpfiles: tmpfiles-setup runs before srv-hdd.mount is mounted.
    systemd.services.media-open-hdd = {
        description = "Let the media user enter /srv/hdd and build the media tree";
        after = [ "srv-hdd.mount" ];
        unitConfig.RequiresMountsFor = [ "/srv/hdd" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig.Type = "oneshot";
        serviceConfig.RemainAfterExit = true;
        script = ''
            ${pkgs.coreutils}/bin/chgrp media /srv/hdd
            ${pkgs.coreutils}/bin/chmod 2770 /srv/hdd
            # 2770 (setgid) so files Sonarr/Radarr move in keep the media group.
            for dir in ${media} ${media}/_torrents ${media}/_torrents/.incomplete ${media}/tv ${media}/movies; do
                ${pkgs.coreutils}/bin/install -d -m 2770 -o media -g media "$dir"
            done
        '';
    };

    # The media tree itself is built by media-open-hdd above (after the mount).
    # Only the NVMe-side state dirs go through tmpfiles here.
    systemd.tmpfiles.settings.media = {
        "/var/lib/media"."d" = {
            mode = "0700";
            inherit user group;
        };
    };

    # The HDD mount can be slow at boot; everything waits for it rather than failing
    # and retrying blindly.
    systemd.services.jellyfin.after = [ "srv-hdd.mount" ];
    systemd.services.jellyfin.unitConfig.RequiresMountsFor = [ "${media}" ];
    systemd.services.sonarr.after = [ "srv-hdd.mount" ];
    systemd.services.sonarr.unitConfig.RequiresMountsFor = [ "${media}" ];
    systemd.services.radarr.after = [ "srv-hdd.mount" ];
    systemd.services.radarr.unitConfig.RequiresMountsFor = [ "${media}" ];
    systemd.services.qbittorrent.after = [ "srv-hdd.mount" ];
    systemd.services.qbittorrent.unitConfig.RequiresMountsFor = [ "${media}" ];

    services.jellyfin = {
        enable = true;
        inherit user group;
        # NVENC on the RTX 4090: hardware decode + encode, so a 4K HDR file on a
        # phone does not eat a CPU core. Needs /dev/nvidia* (DeviceAllow via the
        # module's hardwareAcceleration block below).
        hardwareAcceleration = {
            enable = true;
            type = "nvenc";
            device = "/dev/nvidia0";
        };
        # Encoding settings are written on first start; changing them in the
        # Jellyfin UI after that wins until forceEncodingConfig is turned on.
        transcoding.enableToneMapping = true;
        transcoding.enableSubtitleExtraction = true;
        # Jellyfin's default 8096 is free on the rig (8080 is Open WebUI, 8090 is
        # the vault's WebDAV). The *arr ports are their own defaults.
        openFirewall = false; # LAN + tailnet only, via trustedInterfaces
    };

    services.sonarr = {
        enable = true;
        inherit user group;
        openFirewall = false;
    };

    services.radarr = {
        enable = true;
        inherit user group;
        openFirewall = false;
    };

    # Prowlarr has no user/group option: it runs as DynamicUser with its own
    # /var/lib/private/prowlarr state. It only talks to the other *arrs, so it
    # never needs to touch the media tree.
    services.prowlarr = {
        enable = true;
        openFirewall = false;
    };

    services.qbittorrent = {
        enable = true;
        inherit user group;
        # 8080 is Open WebUI on this rig; 51413 is the default torrenting port.
        webuiPort = 8085;
        torrentingPort = 51413;
        openFirewall = false; # torrenting port stays off the public firewall
        extraArgs = [ "--confirm-legal-notice" ];
        serverConfig = {
            LegalNotice.Accepted = true;
            Preferences = {
                General.Locale = "en";
                Downloads = {
                    SavePath = "${media}/_torrents";
                    TempPath = "${media}/_torrents/.incomplete";
                    TempPathEnabled = true;
                };
            };
            # WebUI auth goes in the [WebUI] section, not Preferences.WebUI. The
            # password is a PBKDF2 hash (generated once in the Web UI, 2026-12-31),
            # because qBittorrent ignores a plaintext Password and prints a random
            # temporary one instead. Change it in the Web UI, then copy the new
            # Password_PBKDF2 value back here.
            WebUI = {
                Username = "admin";
                Password_PBKDF2 = "@ByteArray(HsEXg4qT/aIsscTtUi4k6A==:1Ij4xrxt3bufqICUMcnvT3tRlMlda/4OGlkOfACvQiUa19w5orlYIMJkaQOO6gX4HV5zNZJYyEMdeVe0U1r/PA==)";
            };
        };
    };

    # Keep the download client and the library in step: a completed torrent in
    # _torrents is moved into tv/ or movies/ by Sonarr/Radarr, and Jellyfin
    # rescans on its own. Nothing here needs a cron job.
}
