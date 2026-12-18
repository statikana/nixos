# NVIDIA bits shared by every host with an NVIDIA card (laptop RTX A2000, rig RTX 4090):
# one driver pin, so both machines move to a new driver in the same commit, and the
# nvidia-smi workaround. Use: nv = import ../../lib/nvidia.nix { inherit pkgs config; };
{ pkgs, config }:
{
    # Optionally, you may need to select the appropriate driver version for your specific GPU.
    # package = config.boot.kernelPackages.nvidiaPackages.stable; # old stable package
    driver = config.boot.kernelPackages.nvidiaPackages.mkDriver {
        version = "610.57.04";
        sha256_64bit = "sha256-suk1xmuDuwDAyFe8jg7g/VLekoa0DJzB7sKafOfrEW0=";
        openSha256 = "sha256-rQHOOOY4KL92Ww3KDwh+j4eGU7oNAH8LutZC5wmFnPo=";
        settingsSha256 = "sha256-ZEMo8I8Zc2Tq6RVDNYpAH+f094dUaZiBqO+5f6lIjRI=";
        persistencedSha256 = "sha256-aXmD2VY1RLlgAnlHhOUMWzvMyhI6JTClcFLm4imF/mA=";
    };

    # Work around patchelf 0.19.2 overlapping LOAD segments on non-PIE nvidia-smi
    # (which leaves .dynamic mapped read-only and segfaults in ld-linux-x86-64.so.2).
    smiFixed = pkgs.lib.hiPrio (
        pkgs.writeShellScriptBin "nvidia-smi" ''
            exec ${pkgs.stdenv.cc.libc}/lib/ld-linux-x86-64.so.2 \
                --argv0 "$0" \
                --library-path "${config.hardware.nvidia.package.out}/lib:${pkgs.stdenv.cc.libc}/lib" \
                "${config.hardware.nvidia.package.bin}/origBin/nvidia-smi" "$@"
        ''
    );
}
