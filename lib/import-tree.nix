# Recursively collect the modules in a directory, so new files are picked up
# without touching an imports list.
#
#   foo.nix              imported
#   dir/default.nix      `dir` imported as one unit (its default.nix decides the rest)
#   dir/  (no default)   recursed into
#   _name                skipped (helpers/data that other files import explicitly)
#
# The directory's own top-level default.nix is skipped, so a default.nix can
# call this on `./.` without importing itself.
lib: root:
let
    collect =
        dir:
        lib.concatLists (
            lib.mapAttrsToList (
                name: type:
                let
                    path = dir + "/${name}";
                in
                if lib.hasPrefix "_" name || name == "default.nix" then
                    [ ]
                else if type == "directory" then
                    if builtins.pathExists (path + "/default.nix") then [ path ] else collect path
                else if lib.hasSuffix ".nix" name then
                    [ path ]
                else
                    [ ]
            ) (builtins.readDir dir)
        );
in
collect root
