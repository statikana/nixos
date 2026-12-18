# nixos

my nixos config files, for both the public reference and so I don't lose them when I inevitably and irreversable mess up my system.

## Layout

```
flake.nix                  inputs + the ryan-nixos system
hosts/ryan-nixos/          host entry point, hardware config, home-manager wiring
modules/                   NixOS modules (auto-imported, see lib/import-tree.nix)
  core/                    boot, nix, locale, users/groups, memory, shell aliases
  hardware/                graphics (intel + nvidia prime), audio, bluetooth, input/udev
  power/                   tlp, undervolt profiles, thinkfan profiles, charge cap
  networking/              networkmanager/firewall, dns-proxy (direct/warp/tor), cloudflared
  desktop/                 hyprland (system side), sddm login theme, fonts
  services/                docker, ollama, flatpak/avahi/ssh
  software/                system packages, overlays, programs, nix-ld
pkgs/                      custom packages not in nixpkgs (callPackage, added via overlay)
home/                      home-manager profile (auto-imported)
  desktop/                 hyprland (lua), waybar (full/minimal), hyprlock/hypridle, mako, ...
  scripts/                 waybar / keybind scripts (run in place from this repo)
lib/                       shared helpers: import-tree, sudo rules, lockscreen theme
assets/                    wallpaper
```

Any new `.nix` file under `modules/` or `home/` is picked up automatically.
Files/dirs starting with `_` are skipped; a directory with a `default.nix` is
imported as one unit.

Sudo rules for the Waybar toggles live next to the service they allow
(e.g. `modules/laptop/power/thinkfan.nix`), via `lib/sudo.nix`.

Where packages go:
- every installed program is listed explicitly, even if a `programs.*` / `services.*` module would pull it in (configure it in the module, list it in a package list)
- system-wide CLI tools and apps → `modules/laptop/software/packages.nix`
- Wayland/Hyprland session tools → `home/packages.nix`
- not in nixpkgs → new file in `pkgs/`, register it in `pkgs/default.nix`, then use it like any package

`./rebuild.sh` (alias `reb`) formats, rebuilds, then commits + pushes on success;
`reb-offline` skips the push.
