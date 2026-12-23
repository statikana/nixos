# Cosmo Drive's files: a real folder, /srv/cosmo, on the hard disk (hosts/rig/disk.nix).
#
# The folder is the truth; the site keeps its database in step with it (site repo:
# src/lib/server/node/cosmoTree.ts). Three ways in:
#   - the site (user peckhamr)
#   - the laptop's ~/Cosmo: SFTP as peckhamr on port 2222, which can do nothing else and sees only
#     /srv. A port of its own because Tailscale SSH answers 22 on the tailnet and ignores sshd's rules.
#   - ryan over SSH, through an ACL
# Snapshots: hourly for a day, daily for a month, in /srv/hdd/snapshots (root only).
{ pkgs, ... }:
let
    sftpPort = 2222;
in
{
    systemd.services.cosmo-folder = {
        description = "Owner and permissions of Cosmo's folder";
        requiredBy = [ "peckhamr.service" ];
        before = [ "peckhamr.service" ];
        unitConfig.RequiresMountsFor = [ "/srv/cosmo" ];
        path = [ pkgs.acl ];
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
        };
        # Only the top folder: everything made inside inherits the default ACL.
        script = ''
            chown peckhamr:peckhamr /srv/cosmo
            chmod 2770 /srv/cosmo
            setfacl -m u:ryan:rwx -m d:u::rwx,d:g::---,d:o::---,d:u:peckhamr:rwx,d:u:ryan:rwx /srv/cosmo
        '';
    };

    systemd.services.peckhamr = {
        environment.COSMO_ROOT = "/srv/cosmo";
        unitConfig.RequiresMountsFor = [ "/srv/cosmo" ];
        serviceConfig.ReadWritePaths = [ "/srv/cosmo" ];
    };

    users.users.peckhamr.openssh.authorizedKeys.keys = [ (import ../../lib/ssh-keys.nix).laptop ];
    services.openssh = {
        ports = [
            22
            sftpPort
        ];
        openFirewall = false; # 2222 is for the tailnet only (tailscale0 is trusted)
        extraConfig = ''
            Match LocalPort ${toString sftpPort}
                AllowUsers peckhamr
            Match User peckhamr
                ChrootDirectory /srv
                ForceCommand internal-sftp -u 0007
                AllowTcpForwarding no
                AllowAgentForwarding no
                X11Forwarding no
                PermitTunnel no
        '';
    };
    networking.firewall.allowedTCPPorts = [ 22 ];

    services.btrbk.instances.cosmo = {
        onCalendar = "hourly";
        settings = {
            snapshot_preserve_min = "2h";
            snapshot_preserve = "24h 30d";
            volume."/srv/hdd" = {
                snapshot_dir = "snapshots";
                subvolume."@cosmo" = { };
            };
        };
    };
    systemd.services.btrbk-cosmo.unitConfig.RequiresMountsFor = [ "/srv/hdd" ];
}
