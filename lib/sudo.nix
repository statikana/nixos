# Passwordless `sudo systemctl <verb> <unit>` for a group, so Waybar/scripts can
# flip system profiles without a password prompt.
#
#   security.sudo.extraRules = [ (sudo.allowSystemctl "power_ctl" [ "start foo.service" ]) ];
{
    allowSystemctl = group: actions: {
        groups = [ group ];
        commands = map (action: {
            command = "/run/current-system/sw/bin/systemctl ${action}";
            options = [ "NOPASSWD" ];
        }) actions;
    };
}
