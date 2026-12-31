# btrfs upkeep and disk health. Snapshots are with what they protect: site/cosmo.nix, vault/default.nix.
{ pkgs, ... }:
{
    # Cap the datasets subvolume (simple quotas, kernel 6.7+) so a dataset that runs away
    # can't fill the disk and stop the Magic database and other services from writing.
    systemd.services.btrfs-quota-ml = {
        description = "Cap /srv/ml at 400 GiB";
        wantedBy = [ "multi-user.target" ];
        after = [ "srv-ml.mount" ];
        requires = [ "srv-ml.mount" ];
        path = [ pkgs.btrfs-progs ];
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
        };
        script = ''
            btrfs qgroup show / >/dev/null 2>&1 || btrfs quota enable --simple /
            btrfs qgroup limit 400G /srv/ml
        '';
    };

    services.btrfs.autoScrub = {
        enable = true;
        interval = "monthly";
        fileSystems = [
            "/"
            "/var/lib/peckhamr/files" # the hard disk
        ];
    };
    services.fstrim.enable = true;
    services.smartd.enable = true;
}
