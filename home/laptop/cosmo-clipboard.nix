# Text sent from the phone in Cosmo (its Clipboard box) lands on this machine's clipboard. The other
# way is SUPER+SHIFT+C (scripts/cosmo/cosmo-send.sh).
{ pkgs, ... }:
{
    systemd.user.services.cosmo-clipboard = {
        Unit = {
            Description = "Clipboard text from the phone, through Cosmo";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
        };
        Service = {
            ExecStart = "${pkgs.python3}/bin/python3 ${./scripts/cosmo}/cosmo.py clip watch";
            Environment = "PATH=${pkgs.wl-clipboard}/bin:${pkgs.coreutils}/bin:${pkgs.libnotify}/bin";
            Restart = "always";
            RestartSec = 10;
        };
        Install.WantedBy = [ "graphical-session.target" ];
    };
}
