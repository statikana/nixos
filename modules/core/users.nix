{ pkgs, ... }:
{
    users.users.ryan = {
        isNormalUser = true;
        shell = pkgs.fish;
        description = "Ryan Peckham";
        extraGroups = [
            "networkmanager"
            "wheel"
            "docker"
            "input"
            "video"
            "fan_ctl"
            "power_ctl"
        ];
    };

    # fan_ctl:   switch ThinkFan profiles             (modules/power/thinkfan.nix)
    # power_ctl: undervolt / charge cap / DNS mode / dGPU runtime PM
    #            (modules/power/*, modules/networking/dns-proxy, modules/hardware/graphics.nix)
    users.groups = {
        fan_ctl = { };
        power_ctl = { };
    };
}
