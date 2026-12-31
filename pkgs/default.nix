# Packages that aren't in nixpkgs. Added to pkgs by the overlay in
# modules/common/software/overlays.nix, so they're used like any other package.
{ callPackage }:
{
    sleepytoken = callPackage ./sleepytoken.nix { };
}
