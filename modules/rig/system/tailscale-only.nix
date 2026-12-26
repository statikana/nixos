# Ports where Tailscale's word counts. `tailscale serve` tells the service behind it who is asking
# (Open WebUI signs you in by that, the site opens the rig's files), so nobody else may knock there:
# otherwise any program on the rig could write "I'm Ryan" in a header.
#
# Two ways in, both closed to everyone but root, which is what tailscaled runs as:
#   - the service's own port on localhost
#   - the port on the rig's own Tailscale address. The rig belongs to Ryan's account, so Tailscale
#     would introduce a program that comes in there from the rig itself as Ryan.
# Nothing here needs either: the runner, the chat's tools and the updater ask the site on port 3000
# (site/front-door.nix), and Open WebUI doesn't call itself. By hand: `sudo curl`.
#
# Modules add their ports to rig.tailscaleOnly. The vault's WebDAV isn't one: it has a password.
{ config, lib, ... }:
let
    ports = lib.concatMapStringsSep "," toString config.rig.tailscaleOnly;
    # Also at the start, so a reload never adds the rule twice.
    remove = ''
        ip46tables -D OUTPUT -o lo -p tcp --syn -j tailscale-only 2>/dev/null || true
        ip46tables -F tailscale-only 2>/dev/null || true
        ip46tables -X tailscale-only 2>/dev/null || true
    '';
in
{
    options.rig.tailscaleOnly = lib.mkOption {
        type = lib.types.listOf lib.types.port;
        default = [ ];
        description = "TCP ports on this machine that only root (tailscaled) may connect to from here.";
    };

    config.networking.firewall = lib.mkIf (config.rig.tailscaleOnly != [ ]) {
        # Only the first packet of a connection: later ones can lose track of whose they are.
        extraCommands = ''
            ${remove}
            ip46tables -N tailscale-only
            ip46tables -A tailscale-only -p tcp -m multiport --dports ${ports} -m owner ! --uid-owner 0 -j REJECT --reject-with tcp-reset
            ip46tables -I OUTPUT -o lo -p tcp --syn -j tailscale-only
        '';
        extraStopCommands = remove;
    };
}
