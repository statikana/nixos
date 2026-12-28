# A program on the rig can notify Ryan's phone: it leaves a JSON file in /run/rig-notices, and the site
# sends it within a minute (site repo: src/lib/server/status/notices.ts says what goes in one).
#
# To let a service do that: put its user in the group rig-notices, and the folder in its ReadWritePaths.
# The group can add files, not list or read them; only the site can. Files need mode 0644.
{ ... }:
{
    users.groups.rig-notices = { };
    systemd.tmpfiles.rules = [ "d /run/rig-notices 1730 peckhamr rig-notices -" ];
    systemd.services.peckhamr.serviceConfig.ReadWritePaths = [ "-/run/rig-notices" ];
}
