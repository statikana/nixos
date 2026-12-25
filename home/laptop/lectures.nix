# New lectures arrive by themselves: `cosmo lectures auto` puts new recordings and slides from Canvas
# and Leccap into Cosmo, and the site has the notes of new recordings made (site repo:
# src/lib/server/notes/arrivals.ts).
#
# It uses the sign-in Firefox has, because the university gives out no API keys. Those last some hours,
# so most runs find none and end at once. That's fine: the first one after a visit to Canvas gets
# everything. Only plugged in and not on a metered network: a recording is about 800 MB, twice.
{ pkgs, ... }:
{
    systemd.user = {
        services.cosmo-lectures = {
            Unit = {
                Description = "New lectures from Canvas and Leccap, into Cosmo";
                After = [ "cosmo-folder.service" ];
                ConditionACPower = true;
            };
            Service = {
                Type = "oneshot";
                ExecCondition = toString (
                    pkgs.writeShellScript "not-metered" ''
                        ! ${pkgs.networkmanager}/bin/nmcli -g GENERAL.METERED device show | ${pkgs.gnugrep}/bin/grep -q '^yes'
                    ''
                );
                ExecStart = "${pkgs.python3}/bin/python3 -u ${./scripts/cosmo}/cosmo.py lectures auto";
                Nice = 10;
            };
        };
        timers.cosmo-lectures = {
            Unit.Description = "Look for new lectures every hour";
            Timer = {
                OnBootSec = "10min";
                OnUnitInactiveSec = "1h";
            };
            Install.WantedBy = [ "timers.target" ];
        };
    };
}
