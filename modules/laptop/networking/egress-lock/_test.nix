# nix build .#checks.x86_64-linux.egress-lock -L
#
# The lock with a pretend Wi-Fi and a pretend internet. `net` is the router, the internet
# (203.0.113.10) and the far end of both tunnels (203.0.113.1). What's sent is tried at every level,
# and `net` counts what reaches it outside a tunnel. Tor's redirection is the real one, with something
# that says yes in Tor's place.
{ pkgs }:
let
    dscp = toString (import ../../../../lib/vpn-only-dscp.nix);
    inherit (import ../dns-proxy/scripts.nix { inherit pkgs; }) startTorTransProxy stopTorTransProxy;
    address = ip: prefixLength: {
        address = ip;
        inherit prefixLength;
    };
    # Says yes, in TCP on every address. In UDP on each by itself, or it answers from another one.
    answers = pkgs.writeText "answers.py" ''
        import socketserver, sys, threading
        class Tcp(socketserver.ThreadingTCPServer): allow_reuse_address = True
        class T(socketserver.StreamRequestHandler):
            def handle(self): self.rfile.readline(); self.wfile.write(b"yes\n")
        class U(socketserver.DatagramRequestHandler):
            def handle(self): self.wfile.write(b"yes\n")
        servers = [Tcp(("0.0.0.0", int(p)), T) for p in sys.argv[1:]] + [socketserver.ThreadingUDPServer((ip, int(p)), U) for p in sys.argv[1:] for ip in ("192.168.1.1", "203.0.113.10")]
        for s in servers: threading.Thread(target=s.serve_forever).start()
    '';
    asks = pkgs.writeText "asks.py" ''
        import socket, sys
        kind, ip, port, mark = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
        s = socket.socket(socket.AF_INET, {"tcp": socket.SOCK_STREAM, "udp": socket.SOCK_DGRAM}[kind])
        if mark: s.setsockopt(socket.SOL_SOCKET, 36, mark)
        s.settimeout(2); s.connect((ip, port)); s.send(b"?\n"); assert s.recv(9) == b"yes\n"
    '';
in
pkgs.testers.runNixOSTest {
    name = "egress-lock";
    globalTimeout = 400;
    defaults.imports = [ ../../../common/software/manuals.nix ]; # or Python's have to build

    nodes.laptop =
        { lib, config, ... }:
        {
            imports = [ ./. ];
            networking = {
                useDHCP = false;
                interfaces.eth1.ipv4.addresses = lib.mkForce [ (address "192.168.1.9" 24) ];
                defaultGateway = "192.168.1.1";
                firewall.checkReversePath = "loose";
            };
            users = {
                groups.tor.gid = config.ids.gids.tor;
                groups.power_ctl = { };
                users.tor = {
                    uid = config.ids.uids.tor;
                    isSystemUser = true;
                    group = "tor";
                };
                users.someone = {
                    isNormalUser = true;
                    extraGroups = [ "power_ctl" ];
                };
            };
            environment.systemPackages = [
                pkgs.python3
                pkgs.wireguard-tools
                pkgs.nftables
            ];
            # From the first moment there's a network: what gets out before the lock would be counted.
            systemd.services.chatty = {
                wantedBy = [
                    "network-pre.target"
                    "multi-user.target"
                ];
                unitConfig.DefaultDependencies = false;
                script = "while :; do ${pkgs.python3}/bin/python3 ${asks} udp 203.0.113.10 53 0 2>/dev/null || true; ${pkgs.coreutils}/bin/sleep 0.05; done";
            };
        };

    nodes.net =
        { lib, ... }:
        {
            environment.systemPackages = [
                pkgs.wireguard-tools
                pkgs.iptables
            ];
            networking = {
                useDHCP = false;
                firewall.enable = false;
                interfaces.eth1.ipv4.addresses = lib.mkForce [
                    (address "192.168.1.1" 24)
                    (address "203.0.113.1" 32)
                    (address "203.0.113.10" 32)
                ];
            };
            boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;
            systemd.services.answers = {
                wantedBy = [ "multi-user.target" ];
                script = "exec ${pkgs.python3}/bin/python3 ${answers} 53 80 443";
            };
        };

    testScript = ''
        start_all()
        net.wait_for_unit("answers")
        laptop.wait_for_unit("multi-user.target")

        # tailscale0 and warp0, WireGuard both, with the marks the real ones have
        for name, port, mark, n in [("tailscale0", 41641, 0x80000, 64), ("warp0", 2408, 51820, 65)]:
            for m in (laptop, net):
                m.succeed(f"wg genkey > /root/{name}.key && ip link add {name} type wireguard")
            key = {m: m.succeed(f"wg pubkey < /root/{name}.key").strip() for m in (laptop, net)}
            net.succeed(f"wg set {name} listen-port {port} private-key /root/{name}.key peer {key[laptop]} allowed-ips 100.{n}.0.9/32")
            net.succeed(f"ip address add 100.{n}.0.1/24 dev {name} && ip link set {name} up")
        # Or WireGuard moves to the router's address, and the tunnels are local traffic that proves nothing.
        net.succeed("ip route add 192.168.1.9 dev eth1 src 203.0.113.1")

        def connect():
            for name, port, mark, n in [("tailscale0", 41641, 0x80000, 64), ("warp0", 2408, 51820, 65)]:
                laptop.succeed(f"ip link show {name} 2>/dev/null || ip link add {name} type wireguard")
                key = net.succeed(f"wg show {name} public-key").strip()
                laptop.succeed(f"wg set {name} listen-port {port + 1} fwmark {mark} private-key /root/{name}.key peer {key} endpoint 203.0.113.1:{port} allowed-ips 0.0.0.0/0")
                laptop.succeed(f"ip address replace 100.{n}.0.9/24 dev {name} && ip link set {name} up")

        def machine():
            laptop.succeed("sysctl -w net.ipv4.ip_nonlocal_bind=1")
            laptop.succeed("systemd-run --unit here ${pkgs.python3}/bin/python3 ${answers} 9040")
            # A container
            laptop.succeed(
                "sysctl -w net.ipv4.ip_forward=1",
                "ip netns add box && ip link add docker0 type veth peer name eth0 netns box",
                "ip address add 172.17.0.1/16 dev docker0 && ip link set docker0 up",
                "ip -n box address add 172.17.0.2/16 dev eth0 && ip -n box link set eth0 up && ip -n box route add default via 172.17.0.1",
                "iptables -t nat -A POSTROUTING -s 172.17.0.2 ! -o docker0 -j MASQUERADE",
            )
        connect()
        machine()
        # What the ISP could read: all that arrives from outside a tunnel
        net.succeed("iptables -N open && iptables -A open -j ACCEPT")
        net.succeed("iptables -I INPUT -i eth1 -d 203.0.113.0/24 -j open")
        net.succeed("iptables -I INPUT -i eth1 -d 203.0.113.1 -p udp -m multiport --dports 41641,2408 -j ACCEPT")
        net.succeed("iptables -t mangle -A INPUT -i tailscale0 -m dscp --dscp ${dscp} -j ACCEPT")

        def in_the_open():
            return int(net.succeed("iptables -nvxL open | awk '/ACCEPT/{print $1}'"))

        def marked():
            return int(net.succeed("iptables -t mangle -nvxL INPUT | awk '/DSCP/{print $1}'"))

        def way(dev):
            laptop.succeed("ip route flush 203.0.113.10/32" if dev == "eth1" else f"ip route replace 203.0.113.10 dev {dev}")

        def ask(kind, ip, port, mark=0, before=""):
            return laptop.execute(f"{before} python3 ${asks} {kind} {ip} {port} {mark}")[0] == 0

        SITE, LAN = "203.0.113.10", "192.168.1.1"
        LEVELS = ["off", "tls", "tunnel", "mullvad", "tor"]
        # What's sent, on which way out, and the levels that let it through
        CASES = [
            ("HTTPS", "eth1", ("tcp", SITE, 443), "off tls"),
            ("QUIC", "eth1", ("udp", SITE, 443), "off tls"),
            ("HTTP", "eth1", ("tcp", SITE, 80), "off"),
            ("DNS", "eth1", ("udp", SITE, 53), "off"),
            ("DNS over TCP", "eth1", ("tcp", SITE, 53), "off"),
            ("the router's DNS", "eth1", ("udp", LAN, 53), "off"),
            ("the router's page", "eth1", ("tcp", LAN, 80), "off tls tunnel mullvad tor"),
            ("the tailnet", "eth1", ("tcp", "100.64.0.1", 80), "off tls tunnel mullvad tor"),
            ("tailscaled", "eth1", ("tcp", SITE, 443, 0x80000), "off tls tunnel mullvad tor"),
            ("Tor itself", "eth1", ("tcp", SITE, 443, 0, "runuser -u tor --"), "off tls tunnel mullvad tor"),
            ("Tor itself through WARP", "warp0", ("tcp", SITE, 443, 0, "runuser -u tor --"), "off tls tunnel mullvad tor"),
            ("the rig", "tailscale0", ("tcp", SITE, 80), "off tls tunnel mullvad"),
            ("the rig, DNS", "tailscale0", ("udp", SITE, 53), "off tls tunnel mullvad"),
            ("WARP", "warp0", ("tcp", SITE, 80), "off tls tunnel"),
            ("a container", "eth1", ("tcp", SITE, 443, 0, "ip netns exec box"), "off tls"),
            ("a container's DNS", "eth1", ("udp", SITE, 53, 0, "ip netns exec box"), "off"),
            ("a container through the rig", "tailscale0", ("tcp", SITE, 443, 0, "ip netns exec box"), "off tls tunnel mullvad"),
        ]
        laptop.succeed("systemctl stop chatty")

        wrong = []
        for level in LEVELS:
            with subtest(f"lock: {level}"):
                laptop.succeed(f"runuser -u someone -- sudo -n systemctl start egress-lock@{level}.service")
                assert laptop.succeed("cat /run/egress-lock/level").strip() == level
                for name, dev, what, passes in CASES:
                    way(dev)
                    before, marks = in_the_open(), marked()
                    got, want = ask(*what), level in passes.split()
                    if got != want:
                        wrong.append(f"{level}: {name}: {'got out' if got else 'was stopped'}")
                    if not want and in_the_open() != before:
                        wrong.append(f"{level}: {name}: something of it reached the internet")
                    if name.startswith("the rig") and want and (marked() > marks) != (level == "mullvad"):
                        wrong.append(f"{level}: {name}: {marked() - marks} packets marked")
        assert not wrong, wrong

        with subtest("Tor, on top of each way out, with both of its locks"):
            laptop.succeed("${startTorTransProxy}")
            tor = (SITE, 443, 0, "runuser -u tor --")
            for level in LEVELS:
                laptop.succeed(f"systemctl start egress-lock@{level}.service")
                # Started over, they have to shake hands again. Those packets are nobody's, unlike what
                # carries a program's: that keeps its owner.
                laptop.succeed("ip link del tailscale0; ip link del warp0")
                connect()
                for lock in ["any", "tunneled"]:
                    laptop.succeed(f"runuser -u someone -- sudo -n systemctl start tor-lock@{lock}.service")
                    assert laptop.succeed("cat /run/egress-lock/level /run/egress-lock/tor").split() == [level, lock]
                    for dev in ["eth1", "tailscale0", "warp0"]:
                        way(dev)
                        before, marks = in_the_open(), marked()
                        where = f"{level}, {lock}, {dev}"
                        if not ask("tcp", SITE, 80):
                            wrong.append(f"{where}: a program doesn't get into Tor")
                        if ask("udp", SITE, 443) or ask("udp", SITE, 53):
                            wrong.append(f"{where}: UDP got out beside Tor")
                        if in_the_open() != before or marked() != marks:
                            wrong.append(f"{where}: a program went out beside Tor")
                        want = dev != "eth1" or lock == "any"
                        if ask("tcp", *tor) != want:
                            wrong.append(f"{where}: Tor {'was stopped' if want else 'got out'}")
                        if (in_the_open() > before) != (dev == "eth1" and want):
                            wrong.append(f"{where}: the ISP sees {in_the_open() - before} packets of Tor's")
                        if (marked() > marks) != (dev == "tailscale0"):
                            wrong.append(f"{where}: {marked() - marks} of Tor's packets marked")
            assert not wrong, wrong
            laptop.succeed("${stopTorTransProxy}", "systemctl start tor-lock@any.service")

        ends = laptop.succeed("wg show all endpoints | awk '{print $3}' | sort").split()
        assert ends == ["203.0.113.1:2408", "203.0.113.1:41641"], ends

        with subtest("the tunnel vanishes, with a connection open"):
            for _ in range(10):  # both at once, and neither undoes the other
                laptop.succeed("systemctl start egress-lock@off.service tor-lock@any.service")
                laptop.succeed("systemctl start egress-lock@tunnel.service tor-lock@tunneled.service")
                assert laptop.succeed("cat /run/egress-lock/level /run/egress-lock/tor").split() == ["tunnel", "tunneled"]
            way("tailscale0")
            assert ask("tcp", SITE, 443)
            before = in_the_open()
            laptop.succeed("ip link del tailscale0")
            assert laptop.succeed("ip route get 203.0.113.10 | grep -o eth1").strip() == "eth1"
            assert not ask("tcp", SITE, 443)
            assert not ask("tcp", *tor)
            assert in_the_open() == before, "it went out without the tunnel"

        with subtest("refused at once, not left waiting"):
            laptop.succeed("! timeout 1 python3 ${asks} tcp 203.0.113.10 443 0 2>/run/why; grep -q refused /run/why")

        with subtest("the firewall starting again changes nothing"):
            laptop.succeed("systemctl restart firewall")
            assert not ask("tcp", SITE, 443)

        with subtest("after a restart it's on before the network is"):
            laptop.shutdown()
            before = in_the_open()
            laptop.start()
            laptop.wait_for_unit("multi-user.target")
            assert laptop.succeed("cat /run/egress-lock/level /run/egress-lock/tor").split() == ["tunnel", "tunneled"]
            laptop.succeed("systemctl is-active chatty")
            assert not ask("tcp", SITE, 443)
            assert not ask("tcp", *tor)
            assert in_the_open() == before, "something got out first"

        with subtest("off stops nothing, but for Tor, which has its own"):
            laptop.succeed("systemctl stop chatty; systemctl start egress-lock@off.service")
            assert not ask("tcp", *tor)
            before = in_the_open()
            assert ask("udp", SITE, 53) and in_the_open() > before, "the count counts nothing"
            laptop.succeed("systemctl start tor-lock@any.service")
            assert ask("tcp", *tor)
    '';
}
