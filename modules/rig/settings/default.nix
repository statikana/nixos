# What can be changed on the rig while it runs: `rig-config`, and the Rig tab in the laptop's bar, which
# runs it over SSH as root. What the settings are, and where they're kept: the top of rig_config.py.
{
    lib,
    pkgs,
    ...
}:
let
    rigConfig = pkgs.writeShellScriptBin "rig-config" ''
        export PATH=${lib.makeBinPath [ pkgs.efibootmgr ]}:/run/current-system/sw/bin
        exec ${pkgs.python3}/bin/python3 ${./rig_config.py} "$@"
    '';
    canBeOff = [
        "qbittorrent"
        "jellyfin"
        "cloudflared-rig"
    ];
in
{
    imports = [ ./vpn.nix ];

    # The site's tunnel is encrypted already, and peckhamr.com shouldn't hang on a VPN. da-check signs in
    # to a work account, and those get locked when they turn up from a VPN's address.
    rig.vpn.direct = [
        "cloudflared-rig"
        "da-check"
    ];
    # The same as in Tailscale's admin page, under DNS. Others there would go around the VPN.
    rig.vpn.resolvers = [
        "1.1.1.1"
        "1.0.0.1"
    ];
    rig.vpn.torrents = [
        "media"
        "prowlarr"
    ];
    # Everyone in a torrent sees the address it comes from, and so do the sites it's found on.
    rig.vpn.only = [
        "media"
        "prowlarr"
    ];

    environment.systemPackages = [ rigConfig ];
    systemd.tmpfiles.rules = [ "d /var/lib/rig-config 0755 root root -" ];

    systemd.services = {
        rig-config = {
            description = "Puts the settings from rig-config back after a restart";
            wantedBy = [ "multi-user.target" ];
            after = [ "nvidia-persistenced.service" ];
            unitConfig.ConditionPathExists = "/var/lib/rig-config/settings.json";
            serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                ExecStart = "${lib.getExe rigConfig} put-back";
            };
        };
    }
    // lib.genAttrs canBeOff (unit: {
        unitConfig.ConditionPathExists = "!/var/lib/rig-config/off/${unit}";
    });
}
