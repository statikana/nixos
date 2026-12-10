# Programs that ship a NixOS module (prefer these over bare systemPackages).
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

        claude-desktop = {
            enable = true;
            cowork = {
                enable = true;
                users = [ "ryan" ];
            };
        };
    };
}
