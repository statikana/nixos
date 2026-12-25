# ~/Cosmo: Cosmo Drive's folder on the rig, over Tailscale (modules/rig/site/cosmo.nix).
#
# No `reconnect`: when the link drops, sshfs ends, file managers get an error instead of hanging,
# and the service keeps trying until the rig is back. While it's away ~/Cosmo is an empty folder
# that can't be written to, so nothing can be saved there by mistake.
{ pkgs, ... }:
let
    knownHosts = pkgs.writeText "cosmo-known-hosts" "rig ${builtins.readFile ../../hosts/rig/ssh_host_ed25519_key.pub}";
in
{
    systemd.user.services.cosmo-folder = {
        Unit = {
            Description = "Cosmo Drive's folder at ~/Cosmo";
            StartLimitIntervalSec = 0;
        };
        Service = {
            ExecStartPre = toString (
                pkgs.writeShellScript "cosmo-folder-pre" ''
                    /run/wrappers/bin/fusermount3 -uzq "$HOME/Cosmo" 2>/dev/null || true
                    mkdir -p "$HOME/Cosmo"
                    chmod 700 "$HOME/Cosmo" # mounting needs it; locked again below
                ''
            );
            Environment = "PATH=/run/wrappers/bin:${pkgs.openssh}/bin:${pkgs.coreutils}/bin";
            ExecStart = builtins.concatStringsSep " " [
                "${pkgs.sshfs}/bin/sshfs -f -p 2222 peckhamr@100.101.139.22:/cosmo %h/Cosmo"
                "-o HostKeyAlias=rig,UserKnownHostsFile=${knownHosts},GlobalKnownHostsFile=/dev/null,StrictHostKeyChecking=yes"
                "-o BatchMode=yes,ConnectTimeout=10,ServerAliveInterval=5,ServerAliveCountMax=3"
                "-o uid=%U,gid=%G,dir_cache=yes,dcache_timeout=5,fsname=Cosmo"
            ];
            ExecStopPost = toString (
                pkgs.writeShellScript "cosmo-folder-post" ''
                    /run/wrappers/bin/fusermount3 -uzq "$HOME/Cosmo" 2>/dev/null || true
                    chmod 500 "$HOME/Cosmo"
                ''
            );
            Restart = "always";
            RestartSec = 20;
        };
        Install.WantedBy = [ "default.target" ];
    };
}
