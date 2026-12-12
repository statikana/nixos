# git pager / diff tooling. Identity and the gh credential helper are still in
# ~/.gitconfig (written by `gh auth setup-git`), which git reads after this file.
{ ... }:
{
    programs.git = {
        enable = true;
        settings = {
            merge.conflictStyle = "zdiff3";
            diff.colorMoved = "default";
        };
    };

    programs.delta = {
        enable = true;
        enableGitIntegration = true;
        options = {
            navigate = true; # n / N jump between files
            line-numbers = true;
            syntax-theme = "Monokai Extended"; # matches kitty's Monokai Pro
        };
    };

    programs.bat = {
        enable = true;
        config.theme = "Monokai Extended";
    };
}
