# Every NixOS module under this directory is imported automatically
# (see lib/import-tree.nix for the rules).
{ lib, ... }:
{
    imports = import ../lib/import-tree.nix lib ./.;
}
