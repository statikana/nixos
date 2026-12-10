# Run unpatched binaries (pip wheels, Playwright's Chrome, vendor tools) and
# expose their shared libraries at the usual /usr/lib.
{ pkgs, ... }:
let
    # Libraries Playwright's downloaded Chrome needs (headless browser testing)
    chromiumLibs = with pkgs; [
        nss # libnss3, libnssutil3, libsmime3
        nspr # libnspr4
        alsa-lib # libasound
        at-spi2-core # libatk, libatk-bridge, libatspi
        cups # libcups
        libdrm
        libgbm
        libx11
        libxcb
        libxcomposite
        libxdamage
        libxext
        libxfixes
        libxrandr
        libxkbcommon
        expat
    ];
in
{
    programs.nix-ld = {
        enable = true;
        libraries =
            with pkgs;
            [
                gtk3
                glib
                pango
                harfbuzz
                at-spi2-atk
                cairo
                gdk-pixbuf
                libepoxy
                fontconfig
                freetype
                dbus
                systemd
                libusb1
                udev
                zlib
                openssl
                curl
                stdenv.cc.cc
            ]
            ++ chromiumLibs;
    };

    environment.systemPackages = chromiumLibs;

    systemd.tmpfiles.rules = [
        "L+ /usr/lib - - - - /run/current-system/sw/share/nix-ld/lib"
    ];
}
