# What answers the internet can't open connections to the house, the tailnet, or to services on this
# machine it has no business with. If one of those programs is taken over, or the Cloudflare account
# is (the tunnel's routes are kept there), this is where it ends. Answers to whoever connected to
# them go through, and so does the internet.
#
# A service says which ports on this machine it may connect to: `rig.walls.<its user> = [ 3000 ];`.
# It needs a user of its own for that, not DynamicUser: the firewall goes by whose connection it is.
#
# Two programs here open connections for anyone who asks, which would be ways around the walls
# (and around dev's, dev/dev.nix):
#   - tailscaled, as root, to any device on the tailnet (`tailscale nc`). Its socket is for root
#     and wheel only.
#   - the nix daemon: a build that downloads something runs on this machine's network, as a build
#     user. Those users get the same walls.
#
# To try, as root: `runuser -u magic -- curl -m 3 http://127.0.0.1:8384` and the router's address
# are refused at once, `runuser -u magic -- curl -m 5 https://api.scryfall.com` answers.
{
    config,
    lib,
    pkgs,
    ...
}:
let
    home = [
        "10.0.0.0/8"
        "100.64.0.0/10" # the tailnet
        "169.254.0.0/16"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "224.0.0.0/4" # multicast: how devices at home are found
        "255.255.255.255"
    ];

    # chain -> whose connections, and the ports on this machine they may go to
    chains =
        lib.mapAttrs' (
            user: ports:
            lib.nameValuePair "walls-${user}" {
                who = "--uid-owner ${user}";
                inherit ports;
            }
        ) config.rig.walls
        // {
            walls-nix-builds = {
                who = "--gid-owner nixbld";
                ports = [ ];
            };
        };

    # Every chain called walls-*, also one whose service is gone from this file's table. At the
    # start too, so a reload never adds the rules twice.
    remove = ''
        for t in iptables ip6tables; do
            $t -w -S OUTPUT | ${pkgs.gnused}/bin/sed -n 's/^-A \(.* -j walls-.*\)/-D \1/p' | while read -r rule; do
                $t -w $rule
            done
            $t -w -S | ${pkgs.gnused}/bin/sed -n 's/^-N \(walls-.*\)/\1/p' | while read -r chain; do
                $t -w -F "$chain"
                $t -w -X "$chain"
            done
        done
    '';
    add = lib.concatStrings (
        lib.mapAttrsToList (chain: wall: ''
            ip46tables -N ${chain}
            ip46tables -A ${chain} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
            ${lib.optionalString (wall.ports != [ ])
                "ip46tables -A ${chain} -o lo -p tcp -m multiport --dports ${
                    lib.concatMapStringsSep "," toString wall.ports
                } -j RETURN"
            }
            ip46tables -A ${chain} -o lo -j REJECT
            # Names, wherever this machine asks for them: Tailscale, or the router while Tailscale is down.
            ip46tables -A ${chain} -p udp --dport 53 -j RETURN
            ip46tables -A ${chain} -p tcp --dport 53 -j RETURN
            for net in ${toString home}; do
                iptables -A ${chain} -d "$net" -j REJECT
            done
            # A device at home has an IPv6 address like any on the internet, so none of it. What's
            # refused is tried again over IPv4.
            ip6tables -A ${chain} -j REJECT
            ip46tables -I OUTPUT -m owner ${wall.who} -j ${chain}
        '') chains
    );
in
{
    options.rig.walls = lib.mkOption {
        type = lib.types.attrsOf (lib.types.listOf lib.types.port);
        default = { };
        example = {
            magic = [ ];
        };
        description = "A user whose programs answer the internet, and the TCP ports on this machine they may connect to. Nothing at home or on the tailnet.";
    };

    config = {
        # A rule for a user that isn't there would stop the whole firewall.
        users.users = lib.mapAttrs (user: _: {
            isSystemUser = true;
            group = user;
        }) config.rig.walls;
        users.groups = lib.mapAttrs (_: _: { }) config.rig.walls;

        networking.firewall = {
            extraCommands = remove + add;
            extraStopCommands = remove;
        };

        # tailscaled doesn't open the folder up again when it's there already. Should the chgrp
        # ever fail, only root gets in: closed, and Tailscale still starts.
        systemd.services.tailscaled.serviceConfig = {
            RuntimeDirectoryMode = "0750";
            ExecStartPost = "-${pkgs.coreutils}/bin/chgrp wheel /run/tailscale";
        };

        # Sunshine turns this on to announce the rig on the home network. Moonlight connects by address.
        services.avahi.enable = false;
    };
}
