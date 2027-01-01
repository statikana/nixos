# Nothing weaker than a chosen minimum leaves this laptop. The kernel rejects it, whatever the way out
# is set to and whatever broke: a tunnel that fell over, a new Wi-Fi, a restart. "Lock" in the bar's
# Privacy tab sets it (home/laptop/scripts/privacy/route.sh lock LEVEL).
#
#   off      no lock
#   tls      outside a tunnel no DNS on port 53, and none of the protocols that are always cleartext
#   tunnel   only what a tunnel sends: the rig, WARP or Tor
#   mullvad  only through the rig and from there through Mullvad, or Tor. The rig does the second half
#            (lib/vpn-only-dscp.nix)
#   tor      only Tor
#
# At every level: the tailnet, which is WireGuard, and the local network except its DNS, which would be
# passed on to the ISP. Docker's containers are held to it too.
#
# A table of its own in nftables, next to the firewall's: what one of them rejects, the other can't let
# through. Try it: nix build .#checks.x86_64-linux.egress-lock -L
{
    config,
    lib,
    pkgs,
    ...
}:
let
    sudo = import ../../../../lib/sudo.nix;
    dscp = toString (import ../../../../lib/vpn-only-dscp.nix);

    tor = "meta skuid ${toString config.ids.uids.tor} accept";
    lan4 = "{ 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255 }";
    lan6 = "{ fe80::/10, fc00::/7, ff00::/8 }";
    lan = ''
        meta l4proto { tcp, udp } th dport 53 goto no
        ip daddr ${lan4} accept
        ip6 daddr ${lan6} accept
    '';
    # A DHCP server can have a public address, at a university for one.
    nothingElse = ''
        udp sport 68 udp dport 67 accept
        udp sport 546 udp dport 547 accept
        icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit } accept
        goto no
    '';

    levels = {
        off = null;
        tls = ''
            oifname { "tailscale0", "warp0" } accept
            ${tor}
            ${lan}
            # FTP, Telnet, SMTP, HTTP, POP3, IMAP, LDAP
            tcp dport { 21, 23, 25, 80, 110, 143, 389 } goto no
        '';
        # 51820 is wg-quick's mark on what warp0 itself sends.
        tunnel = ''
            oifname { "tailscale0", "warp0" } accept
            meta mark 51820 udp dport 2408 accept
            ${tor}
            ${lan}
            ${nothingElse}
        '';
        mullvad = ''
            oifname "tailscale0" ip daddr != ${lan4} ip dscp set ${dscp} accept
            oifname "tailscale0" ip6 daddr != ${lan6} ip6 dscp set ${dscp} accept
            ${tor}
            ${lan}
            ${nothingElse}
        '';
        tor = ''
            oifname "tailscale0" goto no
            ${tor}
            ${lan}
            ${nothingElse}
        '';
    };

    # Loaded in one go, so changing the level leaves no gap.
    ruleset = rules: ''
        table inet egress-lock
        delete table inet egress-lock
        ${lib.optionalString (rules != null) ''
            table inet egress-lock {
                chain no {
                    meta l4proto tcp reject with tcp reset
                    reject with icmpx admin-prohibited
                }
                chain lock {
                    oifname "lo" accept
                    # What's turned around into Tor: its interface is still the one it was headed for.
                    ip daddr 127.0.0.0/8 accept
                    oifname "tailscale0" ip daddr 100.64.0.0/10 accept
                    oifname "tailscale0" ip6 daddr fd7a:115c:a1e0::/48 accept
                    # tailscaled's own packets
                    meta mark & 0xff0000 == 0x80000 accept
                    ${rules}
                }
                chain out {
                    type filter hook output priority filter + 10
                    jump lock
                }
                chain through {
                    type filter hook forward priority filter + 10
                    jump lock
                }
            }
        ''}
    '';
    rulesets = pkgs.linkFarm "egress-lock" (
        lib.mapAttrs (level: rules: pkgs.writeText level (ruleset rules)) levels
    );

    # /run says what's in the kernel, for who_knows.py. /var/lib is for after a restart.
    lock = pkgs.writeShellScript "egress-lock" ''
        set -eu
        level=$1
        if [ "$level" = keep ]; then level=$(cat /var/lib/egress-lock/level 2>/dev/null || echo off); fi
        ${lib.getExe pkgs.nftables} -f ${rulesets}/"$level"
        for file in /run/egress-lock/level /var/lib/egress-lock/level; do
            mkdir -p "$(dirname "$file")"
            echo "$level" > "$file.new"
            sync "$file.new"
            mv "$file.new" "$file"
        done
    '';
in
{
    systemd.services = {
        # Before there's a network, so nothing gets out ahead of it. Never stopped, only done again: a
        # rebuild leaves no gap.
        egress-lock = {
            description = "Nothing weaker than the chosen minimum gets out";
            wantedBy = [ "multi-user.target" ];
            wants = [ "network-pre.target" ];
            before = [ "network-pre.target" ];
            serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                ExecStart = "${lock} keep";
            };
        };
        "egress-lock@" = {
            description = "Lock what gets out to at least: %i";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = "${lock} %i";
            };
        };
    };

    security.sudo.extraRules = [
        (sudo.allowSystemctl "power_ctl" (
            map (level: "start egress-lock@${level}.service") (lib.attrNames levels)
        ))
    ];
}
