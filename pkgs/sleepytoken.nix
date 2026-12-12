# Not in nixpkgs; built from crates.io.
# To update: bump `version`, set both hashes to "", rebuild, paste the "got:" hashes.
{
    lib,
    rustPlatform,
    fetchCrate,
    git,
}:
rustPlatform.buildRustPackage rec {
    pname = "sleepytoken";
    version = "1.0.4";

    src = fetchCrate {
        inherit pname version;
        hash = "sha256-SlxAii6vn2jC0smt14JLjnY+ci3ZjHEdB291+kez2Tk=";
    };
    cargoHash = "sha256-3CnUsTsDqcQq7QjbmUKBiATNghzpYFlSQU1aedAhsdA=";

    # Checkpoint tests shell out to git.
    nativeCheckInputs = [ git ];
    preCheck = ''
        export HOME=$TMPDIR
        git config --global user.name nix
        git config --global user.email nix@localhost
    '';

    meta = {
        description = "Runs your coding agents overnight on unused usage";
        homepage = "https://github.com/erkamyaman/sleepytoken";
        license = lib.licenses.mit;
        mainProgram = "sleepytoken";
    };
}
