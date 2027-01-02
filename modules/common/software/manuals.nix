# No HTML manuals in share/doc, and so no `nixos-help` either. Man pages stay.
#
# Python's don't build in nixpkgs of 2026-12-31 (3.14.11: no tools/static/search_scorer.js), and NixOS
# wants them for every Python that's installed, so nothing could be updated. This file can go once
# `nix build --inputs-from ~/nixos nixpkgs#python3.doc` works, with its import in the two VM tests.
{ ... }:
{
    documentation.doc.enable = false;
}
