# Switchable DNS / routing modes, driven by the bar's privacy panel
# (home/laptop/scripts/privacy/route.sh -> `sudo systemctl start dns-proxy-<mode>.service`):
#
#   off     NetworkManager DHCP DNS, direct routing
#   direct  dnscrypt-proxy (Cloudflare DoH) on 127.0.0.1. The one it starts in
#   warp    direct + Cloudflare WARP WireGuard full tunnel (warp0)
#   tor     Tor transparent TCP proxy + DoH over Tor + .onion DNSPort
#
# exit-node-rig and exit-node-off send everything through the rig, or not. One way out at a time:
# the rig ends warp and tor, and those two end the rig. Tailscale remembers it over a reboot.
{
    config,
    pkgs,
    lib,
    ...
}:
let
    tailscale = lib.getExe config.services.tailscale.package;
    # Tailscale not running is no reason to fail: then there's no exit node either.
    leaveRig = "${tailscale} set --exit-node= || true";
    # It keeps its connection to Cloudflare, and that one hangs for seconds when the way out changes.
    freshDns = "/run/current-system/sw/bin/systemctl try-restart dnscrypt-proxy-direct.service";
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
        };
    };

    systemd.services = {
        # Keep Tor stopped at boot to save battery; started on-demand by dns-proxy-tor.service
        tor.wantedBy = lib.mkForce [ ];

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

        # Oneshot mode-switching targets invoked by Waybar (sudoers below)
        dns-proxy-off = {
            description = "DNS Proxy Mode: Off (Restore NetworkManager DHCP DNS & Direct Routing)";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = pkgs.writeShellScript "dns-proxy-off" ''
                    ${stopTorTransProxy}
                    ${stopWarpTunnel}
                    /run/current-system/sw/bin/resolvconf -d lo.dnscrypt -f || true
                    /run/current-system/sw/bin/systemctl stop dnscrypt-proxy-direct.service dnscrypt-proxy-tor.service tor.service || true
                '';
            };
        };

        dns-proxy-direct = {
            description = "DNS Proxy Mode: Direct (Cloudflare DoH on 127.0.0.1, Direct IP)";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = pkgs.writeShellScript "dns-proxy-direct" ''
                    ${stopTorTransProxy}
                    ${stopWarpTunnel}
                    /run/current-system/sw/bin/systemctl stop dnscrypt-proxy-tor.service tor.service || true
                    /run/current-system/sw/bin/systemctl start dnscrypt-proxy-direct.service
                    ${waitDnsPort53}
                    printf "nameserver 127.0.0.1\n" | /run/current-system/sw/bin/resolvconf -a lo.dnscrypt -x
                '';
            };
        };

        # A unit of its own that stays active, so it runs once per boot. A rebuild would start
        # dns-proxy-direct again, and end the mode that was picked since.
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

        dns-proxy-warp = {
            description = "DNS Proxy Mode: Cloudflare WARP (WireGuard Full Tunnel + Cloudflare DoH)";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = pkgs.writeShellScript "dns-proxy-warp" ''
                    ${leaveRig}
                    ${stopTorTransProxy}
                    /run/current-system/sw/bin/systemctl stop dnscrypt-proxy-tor.service tor.service || true
                    /run/current-system/sw/bin/systemctl start dnscrypt-proxy-direct.service
                    ${waitDnsPort53}
                    printf "nameserver 127.0.0.1\n" | /run/current-system/sw/bin/resolvconf -a lo.dnscrypt -x
                    ${startWarpTunnel}
                '';
            };
        };

        dns-proxy-tor = {
            description = "DNS Proxy Mode: Tor (Transparent TCP Proxy + .onion DNSPort + Cloudflare DoH)";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = pkgs.writeShellScript "dns-proxy-tor" ''
                    ${leaveRig}
                    ${stopWarpTunnel}
                    /run/current-system/sw/bin/systemctl stop dnscrypt-proxy-direct.service || true
                    /run/current-system/sw/bin/systemctl start tor.service
                    # Wait for Tor to bind TransPort (127.0.0.1:9040 = 0100007F:2350)
                    for _ in $(seq 1 50); do
                        if grep -q "0100007F:2350" /proc/net/tcp 2>/dev/null; then
                            break
                        fi
                        sleep 0.1
                    done
                    ${startTorTransProxy}
                    /run/current-system/sw/bin/systemctl start dnscrypt-proxy-tor.service
                    ${waitDnsPort53}
                    printf "nameserver 127.0.0.1\n" | /run/current-system/sw/bin/resolvconf -a lo.dnscrypt -x
                '';
            };
        };

        exit-node-rig = {
            description = "Everything through the rig (Tailscale exit node)";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = [
                    "/run/current-system/sw/bin/systemctl start dns-proxy-direct.service"
                    "${tailscale} set --exit-node=rig"
                    freshDns
                ];
            };
        };

        exit-node-off = {
            description = "Nothing through the rig any more";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = [
                    "${tailscale} set --exit-node="
                    freshDns
                ];
            };
        };
    };

    security.sudo.extraRules = [
        (sudo.allowSystemctl "power_ctl" (
            map (unit: "start ${unit}.service") [
                "dns-proxy-off"
                "dns-proxy-direct"
                "dns-proxy-warp"
                "dns-proxy-tor"
                "exit-node-rig"
                "exit-node-off"
            ]
        ))
    ];
}
