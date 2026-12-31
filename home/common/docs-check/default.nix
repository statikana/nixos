# `docs-check`: finds what the docs of these projects name and isn't there any more. rebuild.sh, ship.sh
# and the site's pre-push hook run it.
{ pkgs, ... }:
{
    home.packages = [
        (pkgs.writeShellScriptBin "docs-check" ''exec ${pkgs.python3}/bin/python3 ${./docs_check.py} "$@"'')
    ];
}
