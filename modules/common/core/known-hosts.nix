# Pin host keys of our own machines, so SSH never asks to trust them on first connect.
{ ... }:
{
    programs.ssh.knownHosts.rig = {
        hostNames = [ "rig" ];
        publicKeyFile = ../../../hosts/rig/ssh_host_ed25519_key.pub;
    };
}
