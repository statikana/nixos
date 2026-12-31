# A small hourly check of Ryan's own, in a private repo (~/statikana/da-check). Its settings are in its module.nix.
# To ship a new version: commit there, then `ship da-check`.
{ inputs, ... }:
{
    imports = [ "${inputs.da-check}/module.nix" ];
}
