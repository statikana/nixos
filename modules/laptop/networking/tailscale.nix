# Tailscale on the laptop, to reach the rig from anywhere. One-time login after the
# first switch: `sudo tailscale up --accept-dns=false`.
# MagicDNS stays off here (--accept-dns=false): the dns-proxy modes rewrite
# /etc/resolv.conf and would fight with it. `rig` resolves through the SSH config below.
{ ... }:
{
    services.tailscale = {
        enable = true;
        openFirewall = true; # UDP 41641, for direct (not relayed) links
    };

    # `ssh rig` / `reb-rig`: the rig's Tailscale address is fixed for the life of the node.
    # HostKeyAlias makes SSH check it against programs.ssh.knownHosts.rig.
    programs.ssh.extraConfig = ''
        Host rig
            HostName 100.101.139.22
            HostKeyAlias rig
    '';
}
