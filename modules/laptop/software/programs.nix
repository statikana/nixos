# Configuration for programs that ship a NixOS module. The packages themselves
# are still listed explicitly in packages.nix.
{ ... }:
{
    programs = {
        firefox = {
            enable = true;
            preferences = {
                "media.ffmpeg.vaapi.enabled" = true;
                "media.hardware-video-decoding.force-enabled" = true;
                "media.rdd-ffmpeg.enabled" = true;
                "gfx.webrender.all" = true;
            };
        };

        steam.enable = true;

        mtr.enable = true;

        gnupg.agent = {
            enable = true;
            enableSSHSupport = true;
        };
    };
}
