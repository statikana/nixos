{ ... }:
{
    nixpkgs.config = {
        allowUnfree = true;
        permittedInsecurePackages = [ "ventoy-1.1.18" ];
    };

    nix = {
        settings = {
            experimental-features = [
                "nix-command"
                "flakes"
            ];
            auto-optimise-store = true;
        };
    };

    # nh: nixos-rebuild wrapper with nix-output-monitor build view and an nvd
    # package diff after every switch (used by rebuild.sh). Also does GC.
    programs.nh = {
        enable = true;
        flake = "/home/ryan/nixos";
        clean = {
            enable = true;
            dates = "weekly";
            extraArgs = "--keep-since 10d --keep 5";
        };
    };
}
