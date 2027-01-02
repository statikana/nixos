# The way out, Tor and DNS, driven by the bar's privacy panel
# (home/laptop/scripts/privacy/route.sh -> `sudo systemctl start <unit>.service`):
#
#   exit-node-rig, exit-node-off  everything through the rig, or not. Tailscale remembers it over a reboot
#   warp-on, warp-off             Cloudflare WARP WireGuard full tunnel (warp0)
#   tor-on, tor-off               Tor transparent TCP proxy + DoH over Tor + .onion DNSPort. On top of
#                                 whichever tunnel is on, if one is
#   tor, tor-daemon-off           only the daemon, for Tor Browser
#   dns-proxy-direct              dnscrypt-proxy (Cloudflare DoH) on 127.0.0.1. The one it starts in
#   dns-proxy-off                 NetworkManager DHCP DNS
#
# Each does one thing. Which ones go together, and in which order: who_knows.py, plan().
{
    config,
    pkgs,
    lib,
    ...
}:
let
    tailscale = lib.getExe config.services.tailscale.package;
    systemctl = "/run/current-system/sw/bin/systemctl";
    resolvconf = "/run/current-system/sw/bin/resolvconf";
    # They keep their connections, and those hang when the way out changes. (Tor takes its DNS along.)
    fresh = "${systemctl} try-restart tor.service dnscrypt-proxy-direct.service";
    useDnscrypt = ''
        ${waitDnsPort53}
        printf "nameserver 127.0.0.1\n" | ${resolvconf} -a lo.dnscrypt -x
    '';
    oneshot = description: script: {
        inherit description;
        serviceConfig = {
            Type = "oneshot";
            ExecStart = pkgs.writeShellScript "way-out" ("set -e\n" + script);
        };
    };
    sudo = import ../../../../lib/sudo.nix;
    inherit (import ./scripts.nix { inherit pkgs; })
        dnscryptDirectConf
        dnscryptTorConf
        waitDnsPort53
        stopTorTransProxy
        startTorTransProxy
        stopWarpTunnel
        startWarpTunnel
        ;
in
{
    # Tor SOCKS5 client (127.0.0.1:9050), transparent TCP proxy (127.0.0.1:9040),
    # and local UDP DNSPort (127.0.0.1:9053) for .onion AutomapHostsOnResolve.
    # Not started on boot (wantedBy cleared below).
    services.tor = {
        enable = true;
        client.enable = true;
        settings = {
            TransPort = [ 9040 ];
            DNSPort = [ 9053 ];
            VirtualAddrNetworkIPv4 = "10.192.0.0/10";
            AutomapHostsOnResolve = true;
            # For Tor Browser (home/laptop/scripts/privacy/tor-browser.sh), with what it asks of its own Tor:
            # it signs in with another name for each site, and each name gets a circuit of its own.
            SOCKSPort = [
                {
                    addr = "127.0.0.1";
                    port = 9150;
                    flags = [ "ExtendedErrors" ]; # has no option here
                    IPv6Traffic = true;
                    PreferIPv6 = true;
                    KeepAliveIsolateSOCKSAuth = true;
                }
            ];
        };
    };

    systemd.services = {
        # Keep Tor stopped at boot to save battery; started on-demand by tor-on.service, and for Tor Browser
        tor.wantedBy = lib.mkForce [ ];
        # A rebuild restarts it, which takes its DNS along. Stopped and then started, it came back alone.
        tor.stopIfChanged = false;

        # Daemon units for Direct DoH vs Tor-routed DoH + .onion DNSPort forwarding
        dnscrypt-proxy-direct = {
            description = "DNSCrypt-Proxy (Direct Cloudflare DoH)";
            conflicts = [ "dnscrypt-proxy-tor.service" ];
            serviceConfig = {
                Type = "simple";
                DynamicUser = true;
                StateDirectory = "dnscrypt-proxy";
                AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
                CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
                Restart = "on-failure";
                RestartSec = "2s";
                ExecStart = "${pkgs.dnscrypt-proxy}/bin/dnscrypt-proxy -config ${dnscryptDirectConf}";
            };
        };

        dnscrypt-proxy-tor = {
            description = "DNSCrypt-Proxy (Cloudflare DoH over Tor + .onion DNSPort)";
            requires = [ "tor.service" ];
            after = [ "tor.service" ];
            conflicts = [ "dnscrypt-proxy-direct.service" ];
            serviceConfig = {
                Type = "simple";
                DynamicUser = true;
                StateDirectory = "dnscrypt-proxy";
                AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
                CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
                Restart = "on-failure";
                RestartSec = "2s";
                ExecStart = "${pkgs.dnscrypt-proxy}/bin/dnscrypt-proxy -config ${dnscryptTorConf}";
            };
        };

        # What route.sh starts (sudoers below)
        dns-proxy-off = oneshot "DNS: whatever the network hands out" ''
            ${resolvconf} -d lo.dnscrypt -f || true
            ${systemctl} stop dnscrypt-proxy-direct.service
        '';

        dns-proxy-direct = oneshot "DNS: Cloudflare DoH on 127.0.0.1" ''
            ${systemctl} start dnscrypt-proxy-direct.service
            ${useDnscrypt}
        '';

        # A unit of its own that stays active, so it runs once per boot. A rebuild would start
        # dns-proxy-direct again, and end what was picked since.
        dns-proxy-default = {
            description = "Encrypted DNS from the start";
            wantedBy = [ "multi-user.target" ];
            restartIfChanged = false;
            serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                ExecStart = "/run/current-system/sw/bin/systemctl start dns-proxy-direct.service";
            };
        };

        tor-on = oneshot "All TCP and DNS through Tor, on top of the tunnel that's on" ''
            ${systemctl} stop dnscrypt-proxy-direct.service || true
            ${systemctl} start tor.service
            # Wait for Tor to bind TransPort (127.0.0.1:9040 = 0100007F:2350)
            for _ in $(seq 1 50); do
                if grep -q "0100007F:2350" /proc/net/tcp 2>/dev/null; then
                    break
                fi
                sleep 0.1
            done
            ${startTorTransProxy}
            ${systemctl} start dnscrypt-proxy-tor.service
            ${useDnscrypt}
        '';

        tor-off = oneshot "Nothing through Tor any more" ''
            ${stopTorTransProxy}
            ${systemctl} stop dnscrypt-proxy-tor.service || true
            ${systemctl} start dnscrypt-proxy-direct.service
            ${useDnscrypt}
        '';

        # By itself tor.service carries only who asks it to: Tor Browser
        tor-daemon-off = oneshot "No Tor left running" "${systemctl} stop tor.service";

        warp-on = oneshot "Everything through Cloudflare WARP (WireGuard)" ''
            ${startWarpTunnel}
            ${fresh}
        '';

        warp-off = oneshot "Nothing through WARP any more" ''
            [ -d /sys/class/net/warp0 ] || exit 0
            ${stopWarpTunnel}
            ${fresh}
        '';

        exit-node-rig = oneshot "Everything through the rig (Tailscale exit node)" ''
            ${tailscale} set --exit-node=rig
            ${fresh}
        '';

        # Tailscale not running is no reason to fail: then there's no exit node either.
        exit-node-off = oneshot "Nothing through the rig any more" ''
            ${tailscale} set --exit-node= || true
            ${fresh}
        '';
    };

    security.sudo.extraRules = [
        (sudo.allowSystemctl "power_ctl" (
            map (unit: "start ${unit}.service") [
                "dns-proxy-off"
                "dns-proxy-direct"
                "warp-on"
                "warp-off"
                "tor"
                "tor-daemon-off"
                "tor-on"
                "tor-off"
                "exit-node-rig"
                "exit-node-off"
            ]
        ))
    ];
}
