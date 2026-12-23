# GPU jobs from the laptop's Auto Suite (Documents/auto): it syncs code, models and the vault
# here over Tailscale SSH and runs the same tools (common/rig.py on the laptop).
# They need the uv-managed CPython and pip wheels (torch, CUDA, ctranslate2, opencv) to run
# unpatched, and Ollama for the local AI assistant.
{ pkgs, ... }:
{
    programs.nix-ld = {
        enable = true;
        # common/env.py also looks for gcc-lib, zlib, libxcb, libglvnd and glib in /nix/store
        # to build LD_LIBRARY_PATH for the wheels; listing them here keeps them on disk.
        libraries = with pkgs; [
            stdenv.cc.cc.lib
            zlib
            glib
            libxcb
            libglvnd
            libGL
            openssl
            curl
        ];
    };

    services.ollama = {
        enable = true;
        package = pkgs.ollama-cuda;
    };
}
