# home-manager profile for ryan. Every module under this directory is imported
# automatically (see lib/import-tree.nix for the rules).
{ lib, ... }:
{
    imports = import ../lib/import-tree.nix lib ./.;

    home.stateVersion = "26.05";
    home.enableNixpkgsReleaseCheck = false; # syabuuuuu
}
