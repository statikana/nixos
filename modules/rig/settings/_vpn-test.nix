# nix build .#checks.x86_64-linux.rig-vpn -L
#
# The VPN with a pretend house and a pretend internet, to see that nothing gets out beside the tunnel.
# `net` is the ISP and two Mullvad servers. The internet is a namespace in there: 203.0.113.10 answers
# with the address it sees, and what came through a tunnel arrives there as 198.51.100.x. So does
# 203.0.113.53, which plays the resolver Tailscale asks.
{ pkgs }:
let
    dscp = import ../../../lib/vpn-only-dscp.nix;
    keys = {
        one = {
            private = "yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=";
            public = "HIgo9xNzJMWLKASShiTqIybxZ0U3wGLiUeJ1PKf8ykw=";
        };
        two = {
            private = "6EKk6RLwFqTqGQb4nXmZkUwhUoVkIhSmHdEOjQbPXVY=";
        };
    };
    stub = pkgs.writeText "internet.py" ''
        import http.server, json, subprocess, sys
        two = open("/run/two.pub").read().strip()
        relay = lambda n, ip, key: {"hostname": f"us-chi-wg-{n}", "country_code": "us", "city_code": "chi", "city_name": "Chicago, IL", "country_name": "USA", "ipv4_addr_in": ip, "pubkey": key, "active": True}
        class H(http.server.BaseHTTPRequestHandler):
            def say(self, code, what):
                self.send_response(code); self.end_headers(); self.wfile.write(json.dumps(what).encode())
            def do_GET(self):
                ip = self.client_address[0]
                if "relays" in self.path:
                    self.say(200, [relay("001", "198.51.100.1", "${keys.one.public}"), relay("002", "198.51.100.2", two)])
                else:
                    self.say(200, {"ip": ip, "mullvad_exit_ip": ip.startswith("198.51.100.")})
            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                if "token" in self.path:
                    ok = body["account_number"] == "1234567812345678"
                    self.say(200 if ok else 400, {"access_token": "t"} if ok else {"code": "INVALID_ACCOUNT", "error": "Bad account number"})
                else:
                    assert self.headers["Authorization"] == "Bearer t"
                    for wg in ("wg1", "wg2"):
                        subprocess.run(["nsenter", "-t", "1", "-n", "wg", "set", wg, "peer", body["pubkey"], "allowed-ips", "10.137.1.2/32"], check=True)
                    self.say(201, {"name": "brave otter", "ipv4_address": "10.137.1.2/32"})
            def log_message(self, *a): pass
        http.server.ThreadingHTTPServer(("0.0.0.0", 80), H).serve_forever()
    '';
in
pkgs.testers.runNixOSTest {
    name = "rig-vpn";
    globalTimeout = 300;
    defaults.imports = [ ../../common/software/manuals.nix ]; # or Python's have to build

    nodes.rig =
        { lib, ... }:
        {
            imports = [ ./vpn.nix ];
            networking = {
                useDHCP = false;
                interfaces.eth1.ipv4.addresses = lib.mkForce [
                    {
                        address = "192.168.1.47";
                        prefixLength = 24;
                    }
                ];
                defaultGateway = "192.168.1.1";
                firewall.checkReversePath = "loose";
                firewall.allowedTCPPorts = [ 8096 ];
            };
            environment.variables = {
                RIG_VPN_API = "http://203.0.113.10";
                RIG_VPN_SEES = "http://203.0.113.10/json";
            };
            systemd.globalEnvironment.RIG_VPN_API = "http://203.0.113.10";
            users.groups = lib.genAttrs [ "media" "tunnel" ] (_: { });
            users.users = lib.genAttrs [ "media" "tunnel" ] (n: {
                isSystemUser = true;
                group = n;
            });
            rig.vpn = {
                direct = [ "tunnel" ];
                torrents = [ "media" ];
                only = [ "media" ];
                resolvers = [ "203.0.113.53" ];
            };
            environment.systemPackages = [ pkgs.python3 ];
            # The torrent client, which never stops trying, and the player next to it.
            systemd.services.swarm = {
                serviceConfig.User = "media";
                script = ''
                    while :; do ${pkgs.curl}/bin/curl -s -m 1 http://203.0.113.10/json || true; done &
                    while :; do echo hello 2>/dev/null > /dev/udp/203.0.113.10/51413 || true; ${pkgs.coreutils}/bin/sleep 0.01; done
                '';
            };
            systemd.services.player = {
                wantedBy = [ "multi-user.target" ];
                serviceConfig.User = "media";
                script = "cd /var/empty; exec ${pkgs.python3}/bin/python3 -m http.server 8096";
            };
            # Sends from the first moment there's a network, for the restart. Without it nothing would be
            # there to get out.
            systemd.services.chatty = {
                wantedBy = [ "network-pre.target" ];
                unitConfig.ConditionPathExists = "/var/lib/chatty";
                unitConfig.DefaultDependencies = false;
                script = "while :; do ${pkgs.curl}/bin/curl -s -m 1 http://203.0.113.10/json || true; ${pkgs.coreutils}/bin/sleep 0.05; done";
            };
        };

    nodes.net =
        { lib, ... }:
        {
            environment.systemPackages = [
                pkgs.wireguard-tools
                pkgs.python3
                pkgs.iptables
            ];
            boot.kernel.sysctl = {
                "net.ipv4.ip_forward" = 1;
                # The way back into a tunnel depends on a mark. Without this, what comes out of one is
                # taken for spoofed.
                "net.ipv4.conf.all.src_valid_mark" = 1;
            };
            networking = {
                useDHCP = false;
                firewall.enable = false;
                interfaces.eth1.ipv4.addresses = lib.mkForce (
                    [
                        {
                            address = "192.168.1.1";
                            prefixLength = 24;
                        }
                    ]
                    ++
                        map
                            (address: {
                                inherit address;
                                prefixLength = 32;
                            })
                            [
                                "198.51.100.1"
                                "198.51.100.2"
                            ]
                );
            };
            systemd.services.internet = {
                wantedBy = [ "multi-user.target" ];
                after = [ "network.target" ];
                path = with pkgs; [
                    wireguard-tools
                    iproute2
                    iptables
                    util-linux
                    gawk
                    python3
                ];
                script = ''
                    ip netns add internet
                    ip link add out type veth peer name eth0 netns internet
                    ip address add 203.0.113.1/24 dev out
                    ip link set out up
                    ip -n internet address add 203.0.113.10/24 dev eth0
                    ip -n internet address add 203.0.113.53/24 dev eth0
                    ip -n internet link set eth0 up
                    ip -n internet link set lo up
                    ip -n internet route add default via 203.0.113.1

                    echo ${keys.two.private} | wg pubkey > /run/two.pub
                    echo ${keys.one.private} > /run/key1
                    echo ${keys.two.private} > /run/key2
                    iptables -t mangle -A PREROUTING -j CONNMARK --restore-mark
                    for n in 1 2; do
                        ip link add wg$n type wireguard
                        wg set wg$n private-key /run/key$n listen-port 5182$((n - 1))
                        ip link set wg$n up
                        # What a server passes on carries its address, and what's sent back finds its tunnel.
                        iptables -t mangle -A PREROUTING -i wg$n -j MARK --set-mark $n
                        iptables -t mangle -A PREROUTING -i wg$n -j CONNMARK --save-mark
                        iptables -t nat -A POSTROUTING -o out -m mark --mark $n -j SNAT --to-source 198.51.100.$n
                        ip rule add fwmark $n lookup 10$n
                        ip route add 10.137.1.2 dev wg$n table 10$n
                    done
                    iptables -t nat -A PREROUTING -d 198.51.100.2 -p udp --dport 51820 -j REDIRECT --to-ports 51821
                    # the ISP: counts what goes to the internet in the open
                    iptables -N isp
                    iptables -A isp -j ACCEPT
                    iptables -I FORWARD -i eth1 -j isp
                    exec ip netns exec internet python3 ${stub}
                '';
            };
        };

    testScript = ''
        import json

        def seen(user):
            """The address the internet sees this user at, or "" when there's no way out."""
            code, out = rig.execute(f"runuser -u {user} -- curl -s -m 4 http://203.0.113.10/json")
            return json.loads(out)["ip"] if code == 0 and out else ""

        def expect(user, where):
            got = seen(user)
            assert got.startswith(where) if where else got == "", f"{user} is seen as {got!r}, not {where!r}"

        def tailscale_seen(ip):
            """The address this one sees when it's tailscaled that connects: with its mark, and its rule."""
            ask = f"import socket; s = socket.socket(); s.setsockopt(1, 36, 0x80000); s.settimeout(4); s.connect(('{ip}', 80)); s.send(b'GET /json HTTP/1.0\\r\\n\\r\\n'); print(s.makefile().read().split(chr(10))[-1])"
            code, out = rig.execute(f'python3 -c "{ask}" 2>/dev/null')
            return json.loads(out)["ip"] if code == 0 and out else ""

        def in_the_open():
            return int(net.succeed("iptables -nvxL isp | awk '/ACCEPT/{print $1}'"))

        HOME, VPN = "192.168.1.47", "198.51.100."
        start_all()
        net.wait_until_succeeds("ip netns exec internet curl -s http://203.0.113.10/json")
        rig.wait_for_unit("multi-user.target")

        def nothing_from_media_without_the_vpn():
            before = in_the_open()
            expect("media", "")
            rig.succeed("systemctl start swarm; sleep 1; for _ in 1 2 3; do systemctl reload firewall; done; systemctl stop swarm")
            assert in_the_open() == before, "media went out without the VPN"
            net.succeed("curl -s -m 4 http://192.168.1.47:8096")  # and still answers the house
            rig.succeed("bash -c 'echo hello > /dev/udp/203.0.113.10/51413'")
            assert in_the_open() > before, "the ISP's counter counts nothing"

        with subtest("before signing in nothing is different, but for who's never without the VPN"):
            expect("root", HOME)
            assert "not signed in" in rig.fail("rig-vpn mode all 2>&1")
            nothing_from_media_without_the_vpn()
            rig.succeed("systemctl start rig-vpn-watch")

        with subtest("signing in"):
            login = lambda n: f"(sleep 2; echo '{n}'; sleep 3) | script -qec 'rig-vpn login' /dev/null 2>&1"
            assert "16 digits" in rig.fail(login(1111))
            said = rig.fail(login("1111 1111 1111 1111"))
            assert "Bad account number" in said, said
            print(rig.succeed(login("1234 5678 1234 5678")))
            assert "1234" not in rig.succeed("cat /var/lib/rig-vpn/*")
            assert rig.succeed("stat -c %a /var/lib/rig-vpn /var/lib/rig-vpn/device.json").split() == ["700", "600"]
            expect("root", HOME)

        with subtest("only the torrents"):
            print(rig.succeed("rig-vpn mode torrents"))
            expect("media", VPN)
            expect("root", HOME)

        with subtest("both servers work, or the rest of this proves nothing"):
            used = set()
            for _ in range(12):
                rig.succeed("rig-vpn mode off; rig-vpn mode torrents")
                used.add(seen("media"))
                rig.succeed("sed -i 's/us-chi-wg-00[12]//' /var/lib/rig-vpn/settings.json")
            assert used == {VPN + "1", VPN + "2"}, used

        with subtest("everything, but for who's exempt"):
            print(rig.succeed("rig-vpn mode all; rig-vpn"))
            before = in_the_open()
            expect("root", VPN)
            expect("media", VPN)
            assert in_the_open() == before, "something went out beside the tunnel"
            expect("tunnel", HOME)
            assert in_the_open() > before, "the ISP's counter counts nothing"
            rig.succeed("ip rule add fwmark 0x80000/0xff0000 lookup main priority 5210")
            assert tailscale_seen("203.0.113.10") == HOME, "Tailscale itself should stay outside"
            assert tailscale_seen("203.0.113.53").startswith(VPN), "names are looked up beside the tunnel"
            rig.succeed("ip route get 192.168.1.1 | grep eth1; ping -c 1 -W 2 192.168.1.1")  # the house stays near
            # A connection from before the switch still has the home address: refused at once, not left hanging.
            before = in_the_open()
            code, _ = rig.execute("curl -s -m 5 --interface 192.168.1.47 http://203.0.113.10/json")
            assert code == 7, f"curl says {code}"
            assert in_the_open() == before, "something went out beside the tunnel"

        with subtest("the tunnel vanishes"):
            rig.succeed("ip link del mullvad0")
            before = in_the_open()
            expect("root", "")
            expect("media", "")
            assert tailscale_seen("203.0.113.53") == ""
            assert in_the_open() == before, "something went out beside the tunnel"
            expect("tunnel", HOME)
            rig.succeed("systemctl restart rig-vpn")
            expect("root", VPN)

        with subtest("the server dies: another one, and nothing in the open meanwhile"):
            was = json.loads(rig.succeed("rig-vpn json"))["server"]
            dead = "1" if was.endswith("001") else "2"
            net.succeed(f"ip link set wg{dead} down")
            before = in_the_open()
            expect("root", "")
            rig.succeed("ip link del mullvad0")  # forgets when it last answered, instead of three minutes' wait
            rig.succeed("systemctl start rig-vpn-watch")
            now = json.loads(rig.succeed("rig-vpn json"))["server"]
            assert now != was, now
            expect("root", VPN)
            assert in_the_open() == before, "something went out beside the tunnel"
            net.succeed(f"ip link set wg{dead} up")

        with subtest("a setting that doesn't work is put back"):
            assert "no server" in rig.fail("rig-vpn city us-xyz 2>&1")
            expect("root", VPN)

        with subtest("after a restart it's on before the network is"):
            rig.succeed("touch /var/lib/chatty")
            rig.shutdown()
            before = in_the_open()
            rig.start()
            rig.wait_for_unit("multi-user.target")
            rig.wait_until_succeeds("rig-vpn json | grep -v 'answered\": null'", timeout=40)
            expect("root", VPN)
            rig.succeed("systemctl is-active chatty")
            assert in_the_open() == before, "something went out beside the tunnel"
            rig.succeed("systemctl stop chatty")

        with subtest("exit-node traffic can go around it, but for who's locked to the VPN"):
            rig.succeed(
                "sysctl -w net.ipv4.ip_forward=1",
                "ip netns add laptop && ip link add tailscale0 type veth peer name eth0 netns laptop",
                "ip address add 100.64.0.1/24 dev tailscale0 && ip link set tailscale0 up",
                "ip -n laptop address add 100.64.0.9/24 dev eth0 && ip -n laptop link set eth0 up",
                "ip -n laptop route add default via 100.64.0.1",
                "iptables -t nat -A POSTROUTING -s 100.64.0.9 -j MASQUERADE",
            )
            net.succeed("iptables -t mangle -I FORWARD -m dscp --dscp ${toString dscp} -j ACCEPT")

            def through_the_rig(locked):
                tos = "--ip-tos ${toString (dscp * 4)}" if locked else ""
                code, out = rig.execute(f"ip netns exec laptop curl -s -m 4 {tos} http://203.0.113.10/json")
                return json.loads(out)["ip"] if code == 0 and out else ""

            assert "iif tailscale0" not in rig.succeed("ip rule")
            assert through_the_rig(locked=False).startswith(VPN)
            assert through_the_rig(locked=True).startswith(VPN)
            rig.succeed("rig-vpn exit-node off")
            assert "iif tailscale0" in rig.succeed("ip rule")
            assert through_the_rig(locked=False) == HOME
            assert through_the_rig(locked=True) == "", "locked to the VPN, and went around it"
            rig.succeed("rig-vpn exit-node on")
            assert through_the_rig(locked=True).startswith(VPN)

        with subtest("the same while only the torrents go in"):
            print(rig.succeed("rig-vpn mode torrents"))
            expect("media", VPN)
            expect("root", HOME)
            before = in_the_open()
            assert through_the_rig(locked=False).startswith(VPN)
            assert through_the_rig(locked=True).startswith(VPN)
            assert tailscale_seen("203.0.113.53").startswith(VPN), "names are looked up beside the tunnel"
            rig.succeed("ip link del mullvad0")
            assert through_the_rig(locked=False) == "", "the tunnel is gone, and it went around it"
            assert tailscale_seen("203.0.113.53") == ""
            assert in_the_open() == before, "something went out beside the tunnel"
            expect("root", HOME)
            rig.succeed("systemctl restart rig-vpn")
            assert through_the_rig(locked=False).startswith(VPN)
            rig.succeed("rig-vpn exit-node off")
            assert through_the_rig(locked=False) == HOME
            assert through_the_rig(locked=True) == "", "locked to the VPN, and went around it"
            assert tailscale_seen("203.0.113.53") == HOME
            expect("media", VPN)
            rig.succeed("rig-vpn exit-node on")

        with subtest("switched off in the middle of a download"):
            rig.succeed("systemctl start swarm")
            for mode in ("all", "torrents"):
                rig.succeed(f"rig-vpn mode {mode}")
                expect("media", VPN)
                before = in_the_open()
                assert "but for media" in rig.succeed("rig-vpn mode off")
                rig.succeed("sleep 3")
                assert in_the_open() == before, "media went out without the VPN"
            rig.succeed("systemctl stop swarm")
            nothing_from_media_without_the_vpn()

        with subtest("off leaves nothing behind"):
            assert through_the_rig(locked=False) == HOME
            assert through_the_rig(locked=True) == "", "locked to the VPN, and went out without it"
            marked = net.succeed("iptables -t mangle -nvxL FORWARD | awk '/DSCP/{print $1}'").strip()
            assert marked == "0", f"{marked} packets still say they're from a locked laptop"
            expect("root", HOME)
            assert rig.succeed("ip rule | cut -d: -f1 | grep -E '^5(20|3)' || true") == ""
            rig.fail("ip link | grep mullvad")
    '';
}
