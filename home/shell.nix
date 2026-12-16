{ ... }:
{
    programs.fish = {
        enable = true;
        interactiveShellInit = ''
            set -g fish_greeting
        '';
        functions = {
            # find files matching a name anywhere below the current directory
            f = "find ./**/$argv[1]*";
            # make a directory (and parents) and cd into it
            mc = "mkdir -p $argv[1]; and cd $argv[1]";
        };
    };

    # Editor-style selection / copy / paste keys on the command line.
    xdg.configFile."fish/conf.d/editor-keys.fish".source = ./fish/editor-keys.fish;

    # Kept so scripts and the occasional `bash` session still get a sane setup.
    programs.bash.enable = true;

    programs.zoxide.enable = true; # hooks into fish and bash

    # uv-installed tools (uvx, pyright, ...) live here.
    home.sessionPath = [ "$HOME/.local/bin" ];
}
