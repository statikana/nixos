{ ... }:
{
    # Login shell (set in users.nix). The system-level module installs fish,
    # registers it in /etc/shells and wires up vendor completions; the user's
    # interactive config lives in home/common/shell.nix.
    programs.fish.enable = true;

    # Applied to bash and fish alike. Shell-specific helpers that need
    # arguments (f, mc) are fish functions in home/common/shell.nix.
    environment.shellAliases = {
        # Nix
        reb-offline = "~/nixos/rebuild.sh offline";
        reb = "~/nixos/rebuild.sh";
        reb-rig = "~/nixos/rebuild.sh rig";
        ship = "~/nixos/ship.sh";
        gc = "nix-collect-garbage --delete-older-than 14d && sudo nix-collect-garbage --delete-older-than 14d";
        pks = "code ~/nixos/modules/laptop/software/packages.nix";
        t = "type -a";

        nfm = "find ~/nixos -name '*.nix' -exec nixfmt --indent=4 {} + && echo \"Done\"";

        # Other tools
        p3 = "python3";

        ff = "fastfetch";

        # Common folders
        docs = "cd ~/Documents";
        me = "cd ~/statikana";
        mast = "cd ~/mast";
    };
}
