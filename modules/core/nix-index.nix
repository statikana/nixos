# nix-index with a prebuilt weekly database (no local indexing):
#   , cowsay hi        run a program from nixpkgs without installing it
#   nix-locate bin/foo find which package provides a file
# Also replaces the channel-based command-not-found handler, which doesn't work with flakes.
{ inputs, ... }:
{
    imports = [ inputs.nix-index-database.nixosModules.nix-index ];

    programs.nix-index = {
        enable = true;
        enableFishIntegration = true;
        enableBashIntegration = true;
    };
    programs.nix-index-database.comma.enable = true;
    programs.command-not-found.enable = false;
}
