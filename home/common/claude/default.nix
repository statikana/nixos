# What every Claude Code session is told, whatever it works on: ~/.claude/CLAUDE.md, for each user on both
# machines. Rules of one project are in its own CLAUDE.md, and dev's session rules come on top of this
# (modules/rig/dev/dev.nix).
{
    home.file.".claude/CLAUDE.md" = {
        text = builtins.readFile ./everywhere.md;
        force = true;
    };
}
