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
in
{
    environment.systemPackages = with pkgs; [
        # Editors
        kdePackages.kate
        vscode
        neovim

        # Nix
        nixfmt
        nixd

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
        playwright
        claude-code
        opencodePkgs.opencode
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
        fanctl # thinkpad fan control (fan_ctl group, modules/power/thinkfan.nix)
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
        wezterm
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
