# What's always at hand on the rig, for Ryan, root and the sessions that work as `dev`: one list, so
# a tool is there for all of them or for none. Tools give nobody more reach: what a user may read
# and connect to is decided elsewhere (dev/dev.nix, home-walls.nix).
#
# Missing something once: `nix run nixpkgs#NAME -- ARGS`, or `nix shell nixpkgs#A nixpkgs#B`. That
# works for every user here, `dev` included. Needed again and again: a line here, then `reb-rig`.
# Python libraries: `uv run --with NAME script.py`. Hardware and secrets tools are in server.nix,
# what only `dev` needs in dev/dev.nix.
{ pkgs, ... }:
{
    environment.systemPackages = with pkgs; [
        # find and read
        ripgrep
        fd
        fzf
        bat
        tree
        file
        less
        ast-grep # search code by its shape, not its text

        # data
        jq
        yq-go # jq for YAML, TOML and XML
        sqlite
        miller # CSV and TSV: sort, join, sum
        tinyxxd # xxd
        bc

        # files and archives
        rsync # also for the laptop's backup
        unzip
        zip
        p7zip
        zstd
        xz
        ncdu # what fills a folder
        pv
        moreutils # sponge, ts, chronic
        parallel

        # documents and media
        ffmpeg
        imagemagick
        poppler-utils # pdftotext, pdftoppm
        qpdf
        exiftool
        pandoc

        # network
        curl
        wget
        dnsutils # dig
        socat
        openssl
        xh # curl for APIs, with JSON

        # what the machine is doing
        htop
        btop
        iotop
        lsof
        strace
        psmisc # pstree, killall

        # code
        git
        git-lfs
        gh
        delta # diffs that read well
        difftastic # diffs by syntax
        gnumake
        just
        gcc
        lld
        pkg-config
        gdb
        python3
        uv
        nodejs_24
        rustup
        shellcheck
        shfmt
        nixfmt
        hyperfine # time a command properly
        tokei # lines of code by language
        watchexec # run again when a file changes
        entr

        # at the keyboard
        tmux
        neovim
        tldr
        man-pages
    ];
}
