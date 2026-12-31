# Where peckhamr.com and Magic are worked on: the user `dev`, for Claude Code sessions that go on while
# the laptop is closed. `ssh dev@rig`, then `work` (tmux, one session per project).
#
# Agents run here next to the live site and everything private, so `dev` is a stranger to the rest:
#   - no sudo, except the few commands in `root` below
#   - no vault, databases, secrets (file permissions), Windows disks (the ACL below)
#   - of Cosmo only the folder Homelab, with the plans and to-dos, at ~/Homelab. It can write there
#   - no service on this machine, nothing at home or on the tailnet (the firewall below). Some of those
#     trust whoever asks from here: Syncthing's settings, the chat's tools
#   - GitHub only through a deploy key for each of its repos (~/.ssh/<repo>, made by hand)
# It can push to the site's master, which goes live once CI passes. What the updater holds back, and
# ~/nixos with everything in it, stays on the laptop.
#
# CPU: 10 of the 16 threads, less while a game streams or the CPU is hot (dev-limits).
{
    inputs,
    lib,
    pkgs,
    ...
}:
let
    uid = 1010;
    slice = "user-${toString uid}.slice";
    repos = [
        "peckhamr.com"
        "magic-web"
        "magic-engine"
    ];

    # Each checks what it's asked, as sudo lets any argument through.
    root = {
        # `npm run deploy`: watch a pushed commit go live. Without --approve and --skip-ci, on purpose.
        dev-deploy = ''
            [[ $# -eq 1 && "$1" =~ ^[0-9a-f]{40}$ ]] || { echo "dev-deploy COMMIT (all 40 characters)" >&2; exit 2; }
            exec /run/current-system/sw/bin/peckhamr-deploy now "$1"
        '';
        dev-logs = ''
            units="peckhamr peckhamr-public peckhamr-deploy front-door magic magic-cards"
            unit="''${1:-}" lines="''${2:-200}"
            [[ -n "$unit" && " $units " == *" $unit "* && "$lines" =~ ^[0-9]{1,5}$ ]] || { echo "dev-logs UNIT [LINES], one of: $units" >&2; exit 2; }
            exec ${pkgs.systemd}/bin/journalctl --no-pager -o short-iso -n "$lines" -u "$unit"
        '';
        dev-magic-reports = ''
            [[ $# -eq 0 || ( $# -eq 1 && "$1" =~ ^[0-9]+$ ) ]] || { echo "dev-magic-reports [NUMBER]" >&2; exit 2; }
            exec /run/current-system/sw/bin/magic-reports "$@"
        '';
    };
    rootCommands = lib.mapAttrs (
        name: text:
        pkgs.writeShellScript name ''
            set -euo pipefail
            ${text}
        ''
    ) root;

    work = pkgs.writeShellApplication {
        name = "work";
        runtimeInputs = [ pkgs.tmux ];
        text = ''
            # work [PROJECT]: opens its tmux session, or goes back to it. Detach with Ctrl-b d.
            project="''${1:-peckhamr.com}"
            dir="$HOME/statikana/$project"
            [[ -d "$dir" ]] || { echo "work: no $dir. There are:" >&2; ls "$HOME/statikana" >&2; exit 2; }
            name="''${project//./-}"
            tmux has-session -t "=$name" 2>/dev/null || tmux new-session -d -s "$name" -c "$dir"
            if [[ -n "''${TMUX:-}" ]]; then exec tmux switch-client -t "=$name"; fi
            exec tmux attach-session -t "=$name"
        '';
    };

    limits = pkgs.writeShellApplication {
        name = "dev-limits";
        runtimeInputs = [
            pkgs.coreutils
            pkgs.systemd
        ];
        text = ''
            sensor=""
            for h in /sys/class/hwmon/hwmon*; do
                if [[ "$(cat "$h/name")" == k10temp ]]; then sensor="$h/temp1_input"; fi
            done
            [[ -n "$sensor" ]] || { echo "no CPU temperature (k10temp)" >&2; exit 1; }
            now=""
            hot=""
            while true; do
                t=$(($(cat "$sensor") / 1000))
                if ((t >= 88)); then hot=1; elif ((t <= 78)); then hot=""; fi
                if [[ -e /run/rig-gpu/game ]]; then
                    want=200%
                elif [[ -n "$hot" ]]; then
                    want=400%
                else
                    want=1000%
                fi
                if [[ "$want" != "$now" ]]; then
                    systemctl set-property --runtime ${slice} "CPUQuota=$want"
                    echo "CPU for dev: $want (CPU at $t °C)"
                    now=$want
                fi
                sleep 5
            done
        '';
    };

    # Development servers and tests: 3900 to 5999, and whatever port the system hands out.
    walls = ''
        for t in iptables ip6tables; do
            $t -N dev-walls
            $t -A dev-walls -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
            $t -A dev-walls -o lo -p tcp -m multiport --dports 47984,47989,47990,48010 -j REJECT
            $t -A dev-walls -o lo -p tcp -m multiport --dports 3900:5999,32768:60999 -j RETURN
            $t -A dev-walls -o lo -j REJECT
        done
        for p in udp tcp; do
            iptables -A dev-walls -d 100.100.100.100 -p $p --dport 53 -j RETURN
            ip6tables -A dev-walls -d fd7a:115c:a1e0::53 -p $p --dport 53 -j RETURN
        done
        for net in 10.0.0.0/8 100.64.0.0/10 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16; do
            iptables -A dev-walls -d $net -j REJECT
        done
        for net in fc00::/7 fe80::/10; do
            ip6tables -A dev-walls -d $net -j REJECT
        done
        ip46tables -I OUTPUT -m owner --uid-owner ${toString uid} -j dev-walls
    '';
    # Also at the start, so a reload never adds the rules twice.
    noWalls = ''
        ip46tables -D OUTPUT -m owner --uid-owner ${toString uid} -j dev-walls 2>/dev/null || true
        ip46tables -F dev-walls 2>/dev/null || true
        ip46tables -X dev-walls 2>/dev/null || true
    '';
in
{
    users.groups.dev.gid = uid;
    users.users.dev = {
        inherit uid;
        isNormalUser = true;
        description = "Development";
        group = "dev";
        homeMode = "700";
        shell = pkgs.fish;
        linger = true;
        openssh.authorizedKeys.keys = [ (import ../../../lib/ssh-keys.nix).laptop ];
        packages = with pkgs; [
            work
            (callPackage "${inputs.nixpkgs-claude}/pkgs/by-name/cl/claude-code/package.nix" { })
            chromium # the site's walk, Magic's robots
            curl
            fd
            file
            gcc
            gh
            gnumake
            jq
            kitty.terminfo # so tmux works from the laptop's terminal
            lld
            nodejs_24
            openssl
            pkg-config
            python3
            ripgrep
            rustup
            sqlite
            unzip
            zstd
        ];
    };

    home-manager.users.dev = {
        imports = [ ../../../home/common ];
        home = {
            stateVersion = "26.11";
            enableNixpkgsReleaseCheck = false;
            sessionVariables = {
                CHROMIUM = lib.getExe pkgs.chromium;
                RUSTFLAGS = "-Clinker-features=-lld"; # as in magic-web's deploy.sh
            };
            # GitHub wants another key for each repo, so each gets a name of its own.
            file.".ssh/config".text = lib.concatMapStrings (r: ''
                Host github-${r}
                    HostName github.com
                    User git
                    IdentityFile ~/.ssh/${r}
                    IdentitiesOnly yes
            '') repos;
        };
        programs = {
            git.settings.url = lib.listToAttrs (
                map (r: {
                    name = "git@github-${r}:statikana/${r}";
                    value.insteadOf = "https://github.com/statikana/${r}";
                }) repos
            );
            tmux = {
                enable = true;
                mouse = true;
                historyLimit = 50000;
                escapeTime = 10;
                terminal = "tmux-256color";
                # A phone looking on doesn't make the laptop's window small.
                extraConfig = "set -g window-size latest";
            };
        };
    };

    # From https://api.github.com/meta
    programs.ssh.knownHosts."github.com".publicKey =
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

    # `dev-logs magic` rather than `sudo /nix/store/...`
    environment.systemPackages = lib.mapAttrsToList (
        name: script: pkgs.writeShellScriptBin name ''exec /run/wrappers/bin/sudo -n ${script} "$@"''
    ) rootCommands;
    security.sudo.extraRules = [
        {
            users = [ "dev" ];
            commands = map (script: {
                command = "${script}";
                options = [ "NOPASSWD" ];
            }) (lib.attrValues rootCommands);
        }
    ];

    # A view of that one folder, where everything is dev's. What it makes is the site's in Cosmo, like
    # all the rest, and permissions there can't be changed from here.
    system.fsPackages = [ pkgs.bindfs ];
    fileSystems."/home/dev/Homelab" = {
        device = "/srv/cosmo/Homelab";
        fsType = "fuse.bindfs";
        options = [
            "force-user=dev"
            "force-group=dev"
            "perms=0600:u+D"
            "create-for-user=peckhamr"
            "create-for-group=peckhamr"
            "create-with-perms=ug+rwX:o-rwx"
            "chown-ignore"
            "chgrp-ignore"
            "chmod-ignore"
            "nosuid"
            "nodev"
            "noexec"
            "nofail"
            "x-systemd.requires-mounts-for=/srv/cosmo"
        ];
    };

    # The Windows disks are open to everyone here: NTFS knows no owners.
    systemd.tmpfiles.rules = [ "a+ /mnt - - - - u:dev:---" ];

    networking.firewall = {
        extraCommands = noWalls + walls;
        extraStopCommands = noWalls;
    };

    # The live site, jobs and games come first.
    systemd.slices."user-${toString uid}".sliceConfig = {
        CPUQuota = "1000%";
        CPUWeight = 20;
        IOWeight = 20;
        MemoryHigh = "14G";
        MemoryMax = "16G";
        MemorySwapMax = "4G";
        TasksMax = 8192;
    };
    # Tailscale makes connections for whoever asks it (`tailscale nc`), and those aren't dev's to the
    # firewall. Its folder in /run is new each time it starts, so this goes along with it.
    systemd.services.dev-no-tailscale = {
        description = "Keep the user dev away from Tailscale's socket";
        wantedBy = [
            "multi-user.target"
            "tailscaled.service"
        ];
        after = [ "tailscaled.service" ];
        partOf = [ "tailscaled.service" ];
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.acl}/bin/setfacl -m u:dev:--- /run/tailscale";
        };
    };
    systemd.services.dev-limits = {
        description = "Less CPU for development during a game or when it's hot";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
            ExecStart = lib.getExe limits;
            Restart = "always";
            RestartSec = 30;
        };
    };
}
