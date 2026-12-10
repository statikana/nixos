{ ... }: {

    programs.bash.shellAliases = {
        # Nix
        reb-offline = "~/nixos/rebuild.sh offline";
        reb = "~/nixos/rebuild.sh";
        gc = "nix-collect-garbage --delete-older-than 14d && sudo nix-collect-garbage --delete-older-than 14d";
        pks = "code ~/nixos/modules/software/packages.nix";
        f = "f(){ find ./**/$1; unset -f f; }; f";
        t = "type -a";
        mc = "mc(){ mkdir -p $1; cd $1; unset -f mc; }; mc";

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
