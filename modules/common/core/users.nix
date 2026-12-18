# ryan exists on every host. Host-specific groups are added in that host's modules.
{ pkgs, ... }:
{
    users.users.ryan = {
        isNormalUser = true;
        shell = pkgs.fish;
        description = "Ryan Peckham";
        extraGroups = [
            "networkmanager"
            "wheel"
        ];
    };
}
