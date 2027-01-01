# Helper scripts and configs for the DNS proxy modes (imported by ./default.nix).
{ pkgs }:
rec {
    # Base DNSCrypt-Proxy configuration using Cloudflare's static DoH stamp so
    # it starts answering queries on 127.0.0.1:53 immediately without needing an
    # unencrypted bootstrap fetch of public-resolvers.md first.
    dnscryptBaseToml = ''
        listen_addresses = ["127.0.0.1:53", "[::1]:53"]
        server_names = ["cloudflare", "cloudflare-backup"]
        ipv4_servers = true
        ipv6_servers = false
        doh_servers = true
        require_dnssec = false
        require_nolog = true
        require_nofilter = false
        ignore_system_dns = true
        netprobe_timeout = 0
        cache = true
        cache_size = 4096
        cache_min_ttl = 2400
        cache_max_ttl = 86400
        cache_neg_min_ttl = 60
        cache_neg_max_ttl = 600
    '';

    # Unpinned DoH stamps for 1.1.1.1 and 1.0.0.1 (dns.cloudflare.com/dns-query)
    # so dnscrypt-proxy validates TLS against the system CA bundle instead of failing
    # on expired DigiCert certificate hashes.
    dnscryptCloudflareStatic = ''
        [static.cloudflare]
        stamp = "sdns://AgcAAAAAAAAABzEuMS4xLjEAEmRucy5jbG91ZGZsYXJlLmNvbQovZG5zLXF1ZXJ5"

        [static.cloudflare-backup]
        stamp = "sdns://AgcAAAAAAAAABzEuMC4wLjEAEmRucy5jbG91ZGZsYXJlLmNvbQovZG5zLXF1ZXJ5"
    '';

    # Forward .onion and .exit queries over UDP directly to Tor's DNSPort (127.0.0.1:9053)
    # so AutomapHostsOnResolve maps them into VirtualAddrNetworkIPv4 (10.192.0.0/10).
    torOnionForwarding = pkgs.writeText "tor-onion-forwarding.txt" ''
        onion 127.0.0.1:9053
        exit 127.0.0.1:9053
    '';

    dnscryptDirectConf = pkgs.writeText "dnscrypt-proxy-direct.toml" ''
        ${dnscryptBaseToml}
        dnscrypt_servers = true
        timeout = 5000
        keepalive = 30

        ${dnscryptCloudflareStatic}
    '';

    # In Tor mode, DoH HTTPS (TCP/443) is transparently routed through Tor TransPort 9040
    # by TOR_PROXY, while omitting `proxy`/`force_tcp` keeps forwarding_rules on UDP so
    # Tor's UDP-only DNSPort (127.0.0.1:9053) resolves .onion domains cleanly.
    dnscryptTorConf = pkgs.writeText "dnscrypt-proxy-tor.toml" ''
        ${dnscryptBaseToml}
        dnscrypt_servers = false
        timeout = 10000
        keepalive = 30
        forwarding_rules = "${torOnionForwarding}"

        ${dnscryptCloudflareStatic}
    '';

    # Wait up to 5s for dnscrypt-proxy to bind 127.0.0.1:53 (0100007F:0035) before
    # pointing /etc/resolv.conf or running wgcf bootstrap queries against it.
    waitDnsPort53 = pkgs.writeShellScript "wait-dns-port-53" ''
        for _ in $(seq 1 50); do
            if grep -q "0100007F:0035" /proc/net/udp /proc/net/tcp 2>/dev/null; then
                exit 0
            fi
            sleep 0.1
        done
    '';

    # Helper script to remove Tor transparent proxy iptables/ip6tables chains
    stopTorTransProxy = pkgs.writeShellScript "stop-tor-transproxy" ''
        ${pkgs.iptables}/bin/iptables -t nat -D OUTPUT -p tcp -j TOR_PROXY 2>/dev/null || true
        ${pkgs.iptables}/bin/iptables -t nat -F TOR_PROXY 2>/dev/null || true
        ${pkgs.iptables}/bin/iptables -t nat -X TOR_PROXY 2>/dev/null || true

        ${pkgs.iptables}/bin/iptables -t filter -D OUTPUT -j TOR_FILTER 2>/dev/null || true
        ${pkgs.iptables}/bin/iptables -F TOR_FILTER 2>/dev/null || true
        ${pkgs.iptables}/bin/iptables -X TOR_FILTER 2>/dev/null || true

        ${pkgs.iptables}/bin/ip6tables -t filter -D OUTPUT -j TOR_FILTER6 2>/dev/null || true
        ${pkgs.iptables}/bin/ip6tables -F TOR_FILTER6 2>/dev/null || true
        ${pkgs.iptables}/bin/ip6tables -X TOR_FILTER6 2>/dev/null || true
    '';

    # Tor can run inside the tunnels, so what they send themselves can't go into Tor: tailscaled's mark,
    # and wg-quick's on warp0.
    aroundTor = iptables: chain: ''
        ${pkgs.iptables}/bin/${iptables} -A ${chain} -m mark --mark 0x80000/0xff0000 -j RETURN
        ${pkgs.iptables}/bin/${iptables} -A ${chain} -m mark --mark 51820 -j RETURN
    '';

    # Helper script to enable Tor transparent TCP proxy (TransPort 9040) + block UDP/IPv6/keepalive leaks
    startTorTransProxy = pkgs.writeShellScript "start-tor-transproxy" ''
        ${stopTorTransProxy}

        # 1. NAT chain: DNAT Tor's automapped .onion range (10.192.0.0/10) BEFORE the
        #    RFC1918 10.0.0.0/8 LAN exemption, then DNAT all non-LAN outbound TCP to TransPort 9040
        ${pkgs.iptables}/bin/iptables -t nat -N TOR_PROXY
        ${pkgs.iptables}/bin/iptables -t nat -A TOR_PROXY -m owner --uid-owner tor -j RETURN
        ${aroundTor "iptables -t nat" "TOR_PROXY"}
        ${pkgs.iptables}/bin/iptables -t nat -A TOR_PROXY -d 10.192.0.0/10 -p tcp -m tcp --syn -j DNAT --to-destination 127.0.0.1:9040
        for net in 127.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16 224.0.0.0/4 240.0.0.0/4; do
            ${pkgs.iptables}/bin/iptables -t nat -A TOR_PROXY -d "$net" -j RETURN
        done
        ${pkgs.iptables}/bin/iptables -t nat -A TOR_PROXY -p tcp -m tcp --syn -j DNAT --to-destination 127.0.0.1:9040
        ${pkgs.iptables}/bin/iptables -t nat -A OUTPUT -p tcp -j TOR_PROXY

        # 2. Filter chain:
        #    - Allow traffic owned by tor and traffic destined to 127.0.0.0/8 (including DNAT'd 127.0.0.1:9040)
        #    - Reject non-DNAT'd (e.g. UDP) packets to 10.192.0.0/10 before the 10.0.0.0/8 LAN exemption
        #    - Reject pre-existing ESTABLISHED direct TCP sockets with TCP RST so browsers immediately
        #      open a fresh connection through Tor TransPort 9040 (changing your IP without tab reloads)
        #    - Reject non-LAN outbound UDP (e.g. QUIC UDP:443) so browsers fall back to TCP over Tor
        ${pkgs.iptables}/bin/iptables -t filter -N TOR_FILTER
        ${pkgs.iptables}/bin/iptables -t filter -A TOR_FILTER -m owner --uid-owner tor -j RETURN
        ${aroundTor "iptables -t filter" "TOR_FILTER"}
        ${pkgs.iptables}/bin/iptables -t filter -A TOR_FILTER -d 127.0.0.0/8 -j RETURN
        ${pkgs.iptables}/bin/iptables -t filter -A TOR_FILTER -d 10.192.0.0/10 -j REJECT --reject-with icmp-port-unreachable
        for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16 224.0.0.0/4 255.255.255.255/32; do
            ${pkgs.iptables}/bin/iptables -t filter -A TOR_FILTER -d "$net" -j RETURN
        done
        ${pkgs.iptables}/bin/iptables -t filter -A TOR_FILTER -p tcp -j REJECT --reject-with tcp-reset
        ${pkgs.iptables}/bin/iptables -t filter -A TOR_FILTER -p udp -j REJECT --reject-with icmp-port-unreachable
        ${pkgs.iptables}/bin/iptables -t filter -A OUTPUT -j TOR_FILTER

        # 3. IPv6 filter chain: reject non-local IPv6 traffic so dual-stack connections
        # use IPv4 TCP through Tor TransPort 9040 instead of leaking IPv6 address
        ${pkgs.iptables}/bin/ip6tables -t filter -N TOR_FILTER6
        ${pkgs.iptables}/bin/ip6tables -t filter -A TOR_FILTER6 -m owner --uid-owner tor -j RETURN
        ${aroundTor "ip6tables -t filter" "TOR_FILTER6"}
        ${pkgs.iptables}/bin/ip6tables -t filter -A TOR_FILTER6 -d ::1/128 -j RETURN
        ${pkgs.iptables}/bin/ip6tables -t filter -A TOR_FILTER6 -d fe80::/10 -j RETURN
        ${pkgs.iptables}/bin/ip6tables -t filter -A TOR_FILTER6 -p tcp -j REJECT --reject-with tcp-reset
        ${pkgs.iptables}/bin/ip6tables -t filter -A TOR_FILTER6 -j REJECT --reject-with icmp6-adm-prohibited
        ${pkgs.iptables}/bin/ip6tables -t filter -A OUTPUT -j TOR_FILTER6
    '';

    # Helper script to tear down Cloudflare WARP WireGuard interface (warp0)
    stopWarpTunnel = pkgs.writeShellScript "stop-warp-tunnel" ''
        export PATH="${pkgs.iproute2}/bin:${pkgs.iptables}/bin:${pkgs.wireguard-tools}/bin:${pkgs.openresolv}/bin:${pkgs.procps}/bin:${pkgs.coreutils}/bin:${pkgs.gnugrep}/bin:${pkgs.gnused}/bin:${pkgs.gawk}/bin:$PATH"

        ${pkgs.iptables}/bin/iptables -t filter -D OUTPUT -j WARP_FILTER 2>/dev/null || true
        ${pkgs.iptables}/bin/iptables -t filter -F WARP_FILTER 2>/dev/null || true
        ${pkgs.iptables}/bin/iptables -t filter -X WARP_FILTER 2>/dev/null || true

        ${pkgs.iptables}/bin/ip6tables -t filter -D OUTPUT -j WARP_FILTER6 2>/dev/null || true
        ${pkgs.iptables}/bin/ip6tables -t filter -F WARP_FILTER6 2>/dev/null || true
        ${pkgs.iptables}/bin/ip6tables -t filter -X WARP_FILTER6 2>/dev/null || true

        ip rule del to 100.64.0.0/10 lookup 52 priority 5200 2>/dev/null || true
        ip -6 rule del to fd7a:115c:a1e0::/48 lookup 52 priority 5200 2>/dev/null || true

        if [ -f /var/lib/wgcf/warp0.conf ] && ${pkgs.iproute2}/bin/ip link show warp0 >/dev/null 2>&1; then
            ${pkgs.wireguard-tools}/bin/wg-quick down /var/lib/wgcf/warp0.conf 2>/dev/null || ${pkgs.iproute2}/bin/ip link del dev warp0 2>/dev/null || true
        elif ${pkgs.iproute2}/bin/ip link show warp0 >/dev/null 2>&1; then
            ${pkgs.iproute2}/bin/ip link del dev warp0 2>/dev/null || true
        fi
    '';

    # Helper script to auto-register wgcf (first run only) and bring up Cloudflare WARP (warp0)
    startWarpTunnel = pkgs.writeShellScript "start-warp-tunnel" ''
        set -e
        export PATH="${pkgs.iproute2}/bin:${pkgs.iptables}/bin:${pkgs.wireguard-tools}/bin:${pkgs.openresolv}/bin:${pkgs.procps}/bin:${pkgs.coreutils}/bin:${pkgs.gnugrep}/bin:${pkgs.gnused}/bin:${pkgs.gawk}/bin:$PATH"

        ${stopWarpTunnel}

        mkdir -p /var/lib/wgcf
        chmod 700 /var/lib/wgcf
        cd /var/lib/wgcf

        if [ ! -f /var/lib/wgcf/wgcf-account.toml ]; then
            ${pkgs.wgcf}/bin/wgcf register --accept-tos
        fi

        if [ ! -f /var/lib/wgcf/wgcf-profile.conf ]; then
            ${pkgs.wgcf}/bin/wgcf generate
        fi

        # Strip DNS lines (handled by dnscrypt-proxy-direct on 127.0.0.1:53) and use
        # Cloudflare WARP's direct anycast IPv4 endpoint so wg-quick never blocks on DNS
        ${pkgs.gnugrep}/bin/grep -v '^DNS *=' /var/lib/wgcf/wgcf-profile.conf \
            | ${pkgs.gnused}/bin/sed 's/engage\.cloudflareclient\.com:2408/162.159.192.1:2408/g' \
            > /var/lib/wgcf/warp0.conf
        chmod 600 /var/lib/wgcf/warp0.conf

        ${pkgs.wireguard-tools}/bin/wg-quick up /var/lib/wgcf/warp0.conf

        # wg-quick's rules come before Tailscale's, so the rig would be looked for inside WARP.
        # 52 is Tailscale's own table.
        ip rule add to 100.64.0.0/10 lookup 52 priority 5200
        ip -6 rule add to fd7a:115c:a1e0::/48 lookup 52 priority 5200

        # Reset pre-existing TCP/UDP sockets still bound to the LAN source IP so browsers
        # immediately open fresh connections through warp0 (172.16.0.2) without hanging
        ${pkgs.iptables}/bin/iptables -t filter -N WARP_FILTER
        ${pkgs.iptables}/bin/iptables -t filter -A WARP_FILTER -o warp0 ! -s 172.16.0.0/12 -p tcp -j REJECT --reject-with tcp-reset
        ${pkgs.iptables}/bin/iptables -t filter -A WARP_FILTER -o warp0 ! -s 172.16.0.0/12 -p udp -j REJECT --reject-with icmp-port-unreachable
        ${pkgs.iptables}/bin/iptables -t filter -A OUTPUT -j WARP_FILTER

        ${pkgs.iptables}/bin/ip6tables -t filter -N WARP_FILTER6
        ${pkgs.iptables}/bin/ip6tables -t filter -A WARP_FILTER6 -o warp0 ! -s 2606:4700::/32 -p tcp -j REJECT --reject-with tcp-reset
        ${pkgs.iptables}/bin/ip6tables -t filter -A WARP_FILTER6 -o warp0 ! -s 2606:4700::/32 -p udp -j REJECT --reject-with icmp6-adm-prohibited
        ${pkgs.iptables}/bin/ip6tables -t filter -A OUTPUT -j WARP_FILTER6
    '';

}
