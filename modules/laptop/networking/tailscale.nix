# Tailscale on the laptop, to reach the rig from anywhere. One-time login after the
# first switch: `sudo tailscale up --accept-dns=false`.
# MagicDNS stays off here (--accept-dns=false): the dns-proxy modes rewrite
# /etc/resolv.conf and would fight with it. `rig` resolves through /etc/hosts below.
{ ... }:
{
    services.tailscale = {
        enable = true;
        openFirewall = true; # UDP 41641, for direct (not relayed) links
    };

    # Everything else (opencode -> http://rig:11434, Open WebUI -> https://rig.moose-hoki.ts.net)
    # finds the rig through /etc/hosts, since MagicDNS is off.
    networking.hosts."100.101.139.22" = [
        "rig"
        "rig.moose-hoki.ts.net"
    ];

    # The vault tools the rig's chat models use (home/laptop/vault_mcp.py), tailnet only.
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 8765 ];

    # `ssh rig` / `reb-rig`: the rig's Tailscale address is fixed for the life of the node.
    # HostKeyAlias makes SSH check it against programs.ssh.knownHosts.rig.
    programs.ssh.extraConfig = ''
        Host rig
            HostName 100.101.139.22
            HostKeyAlias rig
    '';
}
