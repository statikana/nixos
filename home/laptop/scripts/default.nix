{ lib, ... }: {
    home.activation.makeScriptsExecutable = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        find /home/ryan/nixos/home/laptop/scripts -type f \( -name "*.sh" -o -name "*.py" \) -exec chmod +x {} +
    '';
}
