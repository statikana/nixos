# System-wide packages. Every installed program is listed here (or in
# home/packages.nix), even if a programs.*/services.* module would also pull it in.
# Desktop-session tools (wofi, grim, mako, ...) live in home/packages.nix.
{
    config,
    pkgs,
    lib,
    inputs,
    ...
}:
let
    opencodePkgs = inputs.nixpkgs-opencode.legacyPackages.${pkgs.stdenv.hostPlatform.system};
    # opencode on the rig's `coder` model (home/laptop/rig-ai.nix); when the rig is off or
    # streaming a game, the laptop's own `coder-lite` instead.
    opencode = pkgs.writeShellScriptBin "opencode" ''
        if ! ${lib.getExe pkgs.curl} -sf -m 2 http://100.101.139.22:11434/api/version >/dev/null; then
            echo "opencode: rig unavailable, using the laptop's coder-lite model" >&2
            export OPENCODE_CONFIG_CONTENT='{"model":"laptop/coder-lite","small_model":"laptop/coder-lite"}'
        fi
        exec ${opencodePkgs.opencode}/bin/opencode "$@"
    '';
in
{
    environment.systemPackages = with pkgs; [
        # Game streaming client for the rig (Sunshine, over Tailscale)
        moonlight-qt
        # Editors
        kdePackages.kate
        # VS Code's bundled Electron picks Wayland on its own. With NIXOS_OZONE_WL set, the
        # nixpkgs wrapper adds Chromium flags that VS Code's argument parser warns about,
        # so unset it for this program only.
        (symlinkJoin {
            name = "vscode-${vscode.version}";
            paths = [ vscode ];
            nativeBuildInputs = [ makeWrapper ];
            postBuild = ''
                wrapProgram $out/bin/code --unset NIXOS_OZONE_WL
            '';
        })
        neovim

        # Nix
        nixfmt
        nixd
        nh # rebuild/gc wrapper (programs.nh in modules/common/core/nix.nix)
        nix-output-monitor # nom: readable build progress (used by nh)
        nvd # package diff between generations (used by nh)
        statix # nix linter (anti-patterns)
        deadnix # find unused nix bindings
        config.programs.nix-index.package # nix-locate, prebuilt db (modules/common/core/nix-index.nix)
        inputs.nix-index-database.packages.${pkgs.stdenv.hostPlatform.system}.comma-with-db # `, <program>` run without installing

        # Secrets (modules/common/core/sops.nix)
        sops
        age
        ssh-to-age

        # Version control
        git
        gh
        lazygit

        # Toolchains
        gcc
        libgcc
        gnumake
        cmake
        clang-tools
        gdb
        lldb
        rustup
        (lib.hiPrio rust-analyzer)
        go
        (
            with dotnetCorePackages;
            combinePackages [
                sdk_8_0
                sdk_9_0
                sdk_10_0
            ]
        )
        nodejs
        php
        php84Packages.composer
        lua51Packages.luarocks-nix
        uv
        platformio
        openmpi
        (python3.withPackages (
            ps: with ps; [
                requests
                numpy
                pandas
                stable-baselines3
                openmpi
                pygame-ce
                kconfiglib
                sympy
                manim
                matplotlib
                flask
                pillow
                rich
                dash
                pydantic
                fastapi
                beautifulsoup4
                pypdf
                weasyprint
                playwright
            ]
        ))

        # Dev tools / AI
        docker
        godot
        playwright
        claude-code
        opencode # wrapper around opencodePkgs.opencode, see the let block
        antigravity-cli
        harbor-cli
        sleepytoken

        # CLI utilities
        btop
        fastfetch
        tmux
        zoxide
        fzf # file find
        atuin # shell history
        tldr # man summary
        ripgrep
        fd # faster find
        bat # cat with syntax highlighting (home/git.nix sets theme)
        delta # git diff pager (home/git.nix)
        hyperfine # command benchmarking
        jq # json
        tree
        file
        unzip
        p7zip
        ffmpeg
        pandoc
        socat # workspace-listener.sh reads Hyprland's event socket
        ncurses
        glib # gnome lib tools

        # Networking
        dig # dns / http querying
        nmap
        tor
        cloudflared # CF outward tunnel daemon
        dnscrypt-proxy # proxy utils
        wgcf # Cloudflare WARP account/profile generator
        wireguard-tools
        iw
        wirelesstools

        # Hardware / diagnostics
        lm_sensors
        fanctl # thinkpad fan control (fan_ctl group, modules/laptop/power/thinkfan.nix)
        pciutils
        usbutils
        psmisc
        hwinfo
        dmidecode
        acpi
        powertop
        nvme-cli
        libva-utils
        intel-gpu-tools
        nvtopPackages.full
        nvitop
        config.boot.kernelPackages.cpupower
        config.boot.kernelPackages.turbostat
        uefitool
        ifrextractor-rs

        # Disks / flashing
        parted
        gparted
        lufus # rufus for linux
        ventoy # flash iso
        qdirstat # my goat

        # Documents / TeX
        lyx
        texliveFull
        ghostscript
        poppler-utils
        librsvg

        # Desktop apps
        hyprland
        nautilus
        google-chrome
        chromium
        obsidian
        slack
        discord
        bitwarden-desktop
        qbittorrent
        cheese
        gnome-network-displays # miracast
        qgroundcontrol

        # Games / Windows compat
        steam
        vinegar
        wine
    ];
}
