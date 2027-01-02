# The rig's traffic through Mullvad, hidden from the ISP. How it works, and the kill switch: the top of
# rig_vpn.py. Which traffic, and the city, are settings that are changed while it runs (`rig-vpn`, or the
# Rig tab in the laptop's bar), so they're in /var/lib/rig-vpn with the key and not here.
{
    config,
    lib,
    pkgs,
    ...
}:
let
    cfg = config.rig.vpn;
    dscp = toString (import ../../../lib/vpn-only-dscp.nix);
    rigVpn = pkgs.writeShellScriptBin "rig-vpn" ''
        export PATH=${
            lib.makeBinPath [
                pkgs.coreutils
                pkgs.curl
                pkgs.iproute2
                pkgs.util-linux
                pkgs.wireguard-tools
            ]
        }
        export RIG_VPN_CONFIG=${
            pkgs.writeText "rig-vpn.json" (
                builtins.toJSON {
                    inherit (cfg)
                        direct
                        torrents
                        only
                        resolvers
                        ;
                }
            )
        }
        exec ${pkgs.python3}/bin/python3 ${./rig_vpn.py} "$@"
    '';
    # Loaded in one go, so a rebuild leaves no moment without it.
    vpnOnly = pkgs.writeText "vpn-only" ''
        *filter
        :vpn-only - [0:0]
        -A vpn-only -o lo -j RETURN
        -A vpn-only -o mullvad0 -j RETURN
        # The tunnel itself: what it wraps still counts as the sender's. Only root can set the mark (MARK in
        # rig_vpn.py).
        -A vpn-only -m mark --mark 0xca6c -j RETURN
        # Answers to whoever connected here, like a TV that plays something.
        -A vpn-only -m conntrack --ctdir REPLY -j RETURN
        # Names: Tailscale looks them up.
        -A vpn-only -o tailscale0 -p udp --dport 53 -j RETURN
        -A vpn-only -o tailscale0 -p tcp --dport 53 -j RETURN
        ${lib.concatMapStringsSep "\n" (
            user: "-A vpn-only -m owner --uid-owner ${user} -j REJECT"
        ) cfg.only}
        COMMIT
    '';
    remove = ''
        iptables -D OUTPUT -o mullvad0 -j rig-vpn 2>/dev/null || true
        iptables -F rig-vpn 2>/dev/null || true
        iptables -X rig-vpn 2>/dev/null || true
        iptables -D FORWARD -i mullvad0 -m conntrack ! --ctstate ESTABLISHED,RELATED -j DROP 2>/dev/null || true
        iptables -D OUTPUT -o mullvad-dead -j rig-vpn-dead 2>/dev/null || true
        iptables -D FORWARD -o mullvad-dead -j rig-vpn-dead 2>/dev/null || true
        iptables -F rig-vpn-dead 2>/dev/null || true
        iptables -X rig-vpn-dead 2>/dev/null || true
        ip46tables -D FORWARD -m dscp --dscp ${dscp} ! -o mullvad0 -j REJECT 2>/dev/null || true
        iptables -t mangle -D POSTROUTING -o mullvad0 -m dscp --dscp ${dscp} -j DSCP --set-dscp 0 2>/dev/null || true
    '';
in
{
    options.rig.vpn = {
        direct = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Users whose traffic never goes through the VPN.";
        };
        torrents = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Users that go through the VPN in the mode `torrents`.";
        };
        only = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Users that get out through the VPN or not at all, also in the mode `off`. They belong in `torrents` too.";
        };
        resolvers = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Where Tailscale looks up names for this machine. That goes through the VPN too in the mode `all`, and in `torrents` while exit-node traffic does.";
        };
    };

    config = {
        environment.systemPackages = [ rigVpn ];

        # Before there's a network, so nothing gets out ahead of it. Never stopped, only done again: a
        # rebuild leaves no gap.
        systemd.services.rig-vpn = {
            description = "Traffic through Mullvad, and nowhere if that's down";
            wantedBy = [ "multi-user.target" ];
            wants = [ "network-pre.target" ];
            before = [ "network-pre.target" ];
            unitConfig.ConditionPathExists = "/var/lib/rig-vpn/device.json";
            serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                ExecStart = "${lib.getExe rigVpn} up";
            };
        };

        systemd.services.rig-vpn-watch = {
            description = "Another Mullvad server when this one stops answering";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = "${lib.getExe rigVpn} watch";
            };
        };
        systemd.timers.rig-vpn-watch = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
                OnBootSec = "1min";
                OnUnitInactiveSec = "1min";
                AccuracySec = "10s";
            };
        };

        networking.networkmanager.unmanaged = [ "interface-name:mullvad*" ];

        networking.firewall = {
            # Connections from before a switch still have the home address, and would hang in the tunnel:
            # end them, so programs make new ones. And nobody comes in from Mullvad's side.
            extraCommands = remove + ''
                iptables -N rig-vpn
                # (Whatever address the tunnel has now. Mullvad gives them out from all over 10.0.0.0/8.)
                iptables -A rig-vpn -m addrtype --src-type LOCAL --limit-iface-out -j RETURN
                iptables -A rig-vpn -p tcp -j REJECT --reject-with tcp-reset
                iptables -A rig-vpn -j REJECT
                iptables -I OUTPUT -o mullvad0 -j rig-vpn
                iptables -I nixos-fw -i mullvad0 -m conntrack ! --ctstate ESTABLISHED,RELATED -j DROP
                iptables -I FORWARD -i mullvad0 -m conntrack ! --ctstate ESTABLISHED,RELATED -j DROP
                # The kill switch: at once, so programs don't sit and wait.
                iptables -N rig-vpn-dead
                iptables -A rig-vpn-dead -p tcp -j REJECT --reject-with tcp-reset
                iptables -A rig-vpn-dead -j REJECT
                iptables -I OUTPUT -o mullvad-dead -j rig-vpn-dead
                iptables -I FORWARD -o mullvad-dead -j rig-vpn-dead
                # The laptop, locked to Mullvad: whatever is set here, it goes out that way or not at all.
                ip46tables -I FORWARD -m dscp --dscp ${dscp} ! -o mullvad0 -j REJECT
                iptables -t mangle -A POSTROUTING -o mullvad0 -m dscp --dscp ${dscp} -j DSCP --set-dscp 0
                # rig.vpn.only. Stays when the firewall is stopped.
                for t in iptables ip6tables; do
                    $t-restore -w --noflush ${vpnOnly}
                    $t -w -C OUTPUT -j vpn-only 2>/dev/null || $t -w -I OUTPUT -j vpn-only
                done
            '';
            extraStopCommands = remove;
        };
    };
}
