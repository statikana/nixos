{ ... }:
{
    users.users.ryan.extraGroups = [
        "docker"
        "input"
        "video"
        "fan_ctl"
        "power_ctl"
    ];

    # fan_ctl:   switch ThinkFan profiles             (power/thinkfan.nix)
    # power_ctl: undervolt / charge cap / DNS mode / dGPU runtime PM
    #            (power/*, networking/dns-proxy, hardware/graphics.nix)
    users.groups = {
        fan_ctl = { };
        power_ctl = { };
    };
}
