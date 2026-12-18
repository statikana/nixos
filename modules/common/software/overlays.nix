# Overlays: custom packages (../../pkgs) and tweaks to nixpkgs packages.
{ ... }:
{
    nixpkgs.overlays = [
        # Custom packages from ../../pkgs (things not in nixpkgs).
        (final: prev: import ../../../pkgs { inherit (final) callPackage; })

        # Fixes / version bumps for packages that are in nixpkgs.
        (final: prev: {
            qgroundcontrol = prev.qgroundcontrol.overrideAttrs (old: {
                NIX_CFLAGS_COMPILE = "-Wno-error";
            });

            obsidian = prev.obsidian.overrideAttrs (old: rec {
                version = "1.15.0";
                src = prev.fetchurl {
                    url = "https://github.com/obsidianmd/obsidian-releases/releases/download/v${version}/obsidian-${version}.tar.gz";
                    hash = "sha256-dVlK4JkUygGR3eE8Bpfe5lMyIoejqAbBVRkzLZraFNM=";
                };
            });

            pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
                (python-final: python-prev: {
                    manim = python-prev.manim.overridePythonAttrs (old: {
                        # Click/Cloup help formatting differs ([COMMAND] vs COMMAND),
                        # matching the existing upstream-nixpkgs exclusion of test_manim_cfg_subcommand.
                        disabledTests = (old.disabledTests or [ ]) ++ [
                            "test_manim_init_subcommand"
                        ];
                    });
                })
            ];
        })
    ];
}
