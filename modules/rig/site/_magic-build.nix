# One version of Magic, as the profile /nix/var/nix/profiles/magic has it (magic.nix):
#   bin/magic-server, bin/magic-cli, web/ (the page), data/ (what makes the card data), engine-rev
{
    pkgs,
    web, # the source of magic-web
    engine, # the source of magic-engine
    engineRev,
    revs ? "engine ${engineRev}", # for people
}:
let
    # The server uses the engine by path, as the two repos lie next to each other.
    src = pkgs.runCommand "magic-src" { } ''
        mkdir $out
        cp -r --no-preserve=mode ${web} $out/magic-web
        cp -r --no-preserve=mode ${engine} $out/magic-engine
    '';
    server = pkgs.rustPlatform.buildRustPackage {
        name = "magic-server";
        inherit src;
        sourceRoot = "magic-src/magic-web/server";
        cargoLock.lockFile = "${web}/server/Cargo.lock";
        buildFeatures = [ "real-engine" ];
        nativeBuildInputs = [ pkgs.pkg-config ];
        buildInputs = [
            pkgs.sqlite
            pkgs.zstd
        ];
        doCheck = false; # run before every commit there
        meta.mainProgram = "magic-server";
    };
    cli = pkgs.rustPlatform.buildRustPackage {
        name = "magic-cli";
        src = engine;
        cargoLock.lockFile = "${engine}/Cargo.lock";
        cargoBuildFlags = [
            "-p"
            "magic-cli"
        ];
        nativeBuildInputs = [ pkgs.pkg-config ];
        buildInputs = [ pkgs.zstd ];
        doCheck = false;
        meta.mainProgram = "magic-cli";
    };
    page = pkgs.buildNpmPackage {
        name = "magic-web-app";
        src = "${web}/web";
        nodejs = pkgs.nodejs_24;
        # By what package-lock.json says, so a new dependency needs no hash here.
        npmDeps = pkgs.importNpmLock { npmRoot = "${web}/web"; };
        npmConfigHook = pkgs.importNpmLock.npmConfigHook;
        installPhase = "cp -r build $out";
    };
in
pkgs.runCommand "magic" { } ''
    mkdir -p $out/bin $out/data
    ln -s ${pkgs.lib.getExe server} ${pkgs.lib.getExe cli} $out/bin/
    ln -s ${page} $out/web
    cp ${web}/data/* $out/data/
    echo ${engineRev} > $out/engine-rev
    echo "${revs}" > $out/revs
''
