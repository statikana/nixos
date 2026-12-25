# How peckhamr.com is built from one commit. Used by the updater (deploy.nix), not by this system's
# config, so a new version of the site doesn't need a rebuild of the rig.
{
    pkgs,
    src,
    rev,
}:
let
    short = builtins.substring 0 7 rev;
in
pkgs.buildNpmPackage {
    pname = "peckhamr-site";
    version = short;
    inherit src;
    nodejs = pkgs.nodejs_24;
    npmDeps = pkgs.importNpmLock { npmRoot = src; };
    inherit (pkgs.importNpmLock) npmConfigHook;
    # no postinstall downloads
    npmFlags = [ "--ignore-scripts" ];
    npmBuildScript = "build";
    installPhase = ''
        runHook preInstall
        npm prune --omit=dev --ignore-scripts
        mkdir -p $out/lib/peckhamr
        # migrations/: read at startup (src/lib/server/platform/migrations.ts, relative to WorkingDirectory)
        cp -r build migrations package.json node_modules $out/lib/peckhamr/
        echo "PECKHAMR_VERSION=${short}" > $out/lib/peckhamr/version.env # shown on /status
        echo ${rev} > $out/rev
        runHook postInstall
    '';
}
