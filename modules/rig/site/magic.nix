# Commander at peckhamr.com/magic: the Rust server from ~/statikana/magic-web with the rules engine
# from ~/statikana/magic-engine. The site passes /magic on to it and says who is asking
# (server/site/magic.ts in the site repo), so accounts stay in one place. Once it signs players in by
# itself, the front door can send them here directly: rig.frontDoor.magicSignsIn (front-door.nix).
#
#   magic          the server, on 127.0.0.1:8787
#   magic-cards    monthly: new card data from Scryfall, unless a game is going on. Also when the
#                  server starts with another engine than the one that made the card data
#   magic-secret   at boot: a secret only the site and this server know, so nobody else on this
#                  machine can speak for a player. It's never written to a disk.
#   magic-import   once: the decks from the site's old Magic database
#
# To put commits there live: ~/statikana/magic-web/deploy.sh (tests, robots, then `magic-deploy`).
# Back to the version before: `magic-deploy rollback`.
# Data: /var/lib/magic (magic.sqlite, cards/, and in cards-kept/ the card data older games need). A copy of the database goes to /var/lib/peckhamr/db
# every night, which the laptop backs up.
{
    config,
    inputs,
    lib,
    pkgs,
    ...
}:
let
    port = 8787;
    state = "/var/lib/magic";
    secret = "/run/magic-secret/env";

    # What's live, apart from this system's config, as with the site (deploy.nix). `magic-deploy` changes it.
    profile = "/nix/var/nix/profiles/magic";
    build = args: import ./_magic-build.nix ({ inherit pkgs; } // args);
    # Only until there is a profile.
    first = build {
        web = inputs.magic-web;
        engine = inputs.magic-engine;
        engineRev = builtins.substring 0 7 (inputs.magic-engine.rev or "unknown");
    };
    deploy = pkgs.writeShellApplication {
        name = "magic-deploy";
        runtimeInputs = [
            config.nix.package
            config.systemd.package
            pkgs.coreutils
            pkgs.curl
            pkgs.findutils
            pkgs.git
            pkgs.gnutar
            pkgs.jq
            pkgs.openssh
            pkgs.sqlite
            pkgs.util-linux
        ];
        text = ''
            export MAGIC_BUILD=${pkgs.writeText "magic-build.nix" ''
                { web, engine, engineRev, revs }@args:
                import ${./_magic-build.nix} (
                    { pkgs = import ${inputs.nixpkgs} { system = "${pkgs.stdenv.hostPlatform.system}"; }; } // args
                )
            ''}
        ''
        + builtins.readFile ./magic-deploy.sh;
    };
    # What it takes to replay a game: which engine and cards it had (server/src/games.rs).
    games = {
        MAGIC_CARDS_BIN = "${state}/cards/cards.bin";
        MAGIC_OLD_CARDS = "${state}/cards-kept";
    };
    # With the engine it was built with.
    serve = pkgs.writeShellScript "magic-server" ''
        export MAGIC_ENGINE_REV=$(cat ${profile}/engine-rev)
        exec ${profile}/bin/magic-server "$@"
    '';

    cards = pkgs.writeShellApplication {
        name = "magic-cards";
        runtimeInputs = [
            pkgs.curl
            pkgs.gzip # magic-cli unpacks the download with it
            pkgs.jq
            pkgs.python3
            pkgs.sqlite
        ];
        text = ''
            cd ${state}
            engine=$(cat ${profile}/engine-rev)
            # The engine can only be sure to read card data it made itself.
            made_by=$(cat cards/engine 2>/dev/null || true)
            if [ "''${1:-}" = "--if-needed" ] && [ "$made_by" = "$engine" ]; then exit 0; fi
            if [ -e cards ] && [ -e magic.sqlite ] && [ "$made_by" = "$engine" ]; then
                # A game remembers cards by their place in the database, so that can't change under it.
                playing=$(sqlite3 "file:magic.sqlite?mode=ro" "SELECT count(*) FROM MagicLobbiesV2 WHERE status = 'active' AND updated_at > (unixepoch() - 7 * 86400) * 1000")
                if [ "$playing" -gt 0 ]; then echo "$playing game(s) going on: next time"; exit 0; fi
            fi
            new=cards-$(date +%Y%m%d%H%M%S)
            mkdir "$new"
            trap 'rm -rf "$new"' ERR
            fetch() { curl -fsSL --retry 3 -H 'User-Agent: magic-cards/1' -H 'Accept: */*' "$@"; }
            fetch "$(fetch https://api.scryfall.com/bulk-data/oracle-cards | jq -r .jsonl_download_uri)" -o "$new/oracle-cards.jsonl.gz"
            python3 ${profile}/data/card-data.py "$new/oracle-cards.jsonl.gz" "$new"
            ${profile}/bin/magic-cli build-db "$new/oracle-cards.jsonl.gz" --decks "$new/starter-decks.json" --out "$new/cards.bin"
            rm "$new/oracle-cards.jsonl.gz"
            echo "$engine" > "$new/engine"
            old=$(readlink cards || true)
            ln -sfn "$new" cards
            if [ -n "$old" ]; then
                # The games played with it need it to replay.
                mkdir -p cards-kept
                mv "$old/cards.bin" "cards-kept/$(sha256sum "$old/cards.bin" | cut -c1-12).bin"
                rm -rf "$old"
            fi
        '';
    };

    sandbox = {
        User = "magic";
        Group = "magic";
        StateDirectory = "magic";
        StateDirectoryMode = "0750";
        NoNewPrivileges = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictSUIDSGID = true;
        RestrictAddressFamilies = [
            "AF_INET"
            "AF_INET6"
            "AF_UNIX"
        ];
    };
in
{
    users.users.magic = {
        isSystemUser = true;
        group = "magic";
        home = state;
    };
    users.groups.magic = { };

    # Magic asks Scryfall, and nothing on this machine (system/home-walls.nix). The site asks Magic.
    rig.walls = {
        magic = [ ];
        peckhamr = [ port ];
    };

    systemd.services = {
        magic-first = {
            description = "Magic as this system was built with it, until magic-deploy has put another one live";
            before = [
                "magic.service"
                "magic-cards.service"
                "magic-import.service"
            ];
            requiredBy = [
                "magic.service"
                "magic-cards.service"
            ];
            unitConfig.ConditionPathExists = "!${profile}";
            serviceConfig.Type = "oneshot";
            script = "${config.nix.package}/bin/nix-env -p ${profile} --set ${first}";
        };
        magic-secret = {
            description = "A secret for the site and its Magic server, new at every boot";
            wantedBy = [ "multi-user.target" ];
            before = [
                "peckhamr.service"
                "magic.service"
            ];
            serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                RuntimeDirectory = "magic-secret";
                RuntimeDirectoryMode = "0700"; # systemd itself reads it for the two services
                UMask = "0077";
            };
            script = ''echo "MAGIC_PROXY_SECRET=$(${pkgs.openssl}/bin/openssl rand -hex 32)" > ${secret}'';
        };

        magic = {
            description = "Commander at peckhamr.com/magic";
            wantedBy = [ "multi-user.target" ];
            after = [
                "magic-secret.service"
                "magic-cards.service"
                "magic-import.service"
            ];
            requires = [ "magic-secret.service" ];
            wants = [
                "magic-cards.service"
                "magic-import.service"
            ];
            environment = games // {
                HOST = "127.0.0.1";
                PORT = toString port;
                MAGIC_SQLITE_PATH = "${state}/magic.sqlite";
                MAGIC_REQUIRE_CARDS_BIN = "1";
                MAGIC_WEB_DIR = "${profile}/web";
            };
            serviceConfig = sandbox // {
                ExecStart = "${serve} serve";
                EnvironmentFile = secret;
                Restart = "always";
                RestartSec = 3;
                MemoryMax = "4G";
            };
        };

        magic-cards = {
            description = "New card data for Magic";
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            serviceConfig = sandbox // {
                Type = "oneshot";
                ExecStart = "${lib.getExe cards} --if-needed"; # at start, when there are none or the engine is new
                TimeoutStartSec = "15min";
            };
        };
        magic-cards-refresh = {
            description = "Monthly new card data for Magic";
            serviceConfig = sandbox // {
                Type = "oneshot";
                ExecStart = lib.getExe cards;
                ExecStartPost = "+${config.systemd.package}/bin/systemctl try-restart magic.service";
                TimeoutStartSec = "15min";
            };
        };

        magic-import = {
            description = "Bring the decks over from the site's old Magic database";
            after = [ "peckhamr.service" ];
            unitConfig.ConditionPathExists = [
                "!${state}/.imported"
                "/var/lib/peckhamr/db/magic.sqlite"
            ];
            path = [
                pkgs.sqlite
                pkgs.util-linux
            ];
            environment.MAGIC_SQLITE_PATH = "${state}/magic.sqlite";
            serviceConfig = {
                Type = "oneshot";
                PrivateTmp = true;
            };
            script = ''
                install -d -o magic -g magic -m 0750 ${state}
                sqlite3 /var/lib/peckhamr/db/magic.sqlite ".backup /tmp/old.sqlite"
                chown magic /tmp/old.sqlite
                runuser -u magic -- env MAGIC_SQLITE_PATH=$MAGIC_SQLITE_PATH ${serve} import-decks /tmp/old.sqlite
                runuser -u magic -- touch ${state}/.imported
            '';
        };

        magic-backup = {
            description = "Copy Magic's database to where the laptop backs up the site";
            path = [ pkgs.sqlite ];
            serviceConfig.Type = "oneshot";
            script = ''
                umask 077
                sqlite3 ${state}/magic.sqlite ".backup /var/lib/peckhamr/db/magic-service.sqlite.new"
                mv /var/lib/peckhamr/db/magic-service.sqlite.new /var/lib/peckhamr/db/magic-service.sqlite
            '';
        };

        # The site's half. It starts without the secret too: then only /magic is missing.
        peckhamr = {
            after = [ "magic-secret.service" ];
            wants = [ "magic-secret.service" ];
            environment.MAGIC_URL = "http://127.0.0.1:${toString port}";
            serviceConfig.EnvironmentFile = [ "-${secret}" ];
        };
    };

    # What players reported as wrong: `magic-reports`, or `magic-reports 3` for all of one.
    # The games so far: `magic-games`, with --check to replay them and --export - for all of them as JSON.
    environment.systemPackages = [
        deploy
        (pkgs.writeShellScriptBin "magic-games" ''
            exec ${pkgs.util-linux}/bin/runuser -u magic -- env MAGIC_SQLITE_PATH=${state}/magic.sqlite ${
                lib.concatStringsSep " " (lib.mapAttrsToList (k: v: "${k}=${v}") games)
            } ${serve} games "$@"
        '')
        (pkgs.writeShellScriptBin "magic-reports" ''
            exec ${pkgs.util-linux}/bin/runuser -u magic -- env MAGIC_SQLITE_PATH=${state}/magic.sqlite ${serve} reports "$@"
        '')
    ];

    systemd.timers = {
        magic-cards-refresh = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
                OnCalendar = "monthly";
                RandomizedDelaySec = "6h";
                Persistent = true;
            };
        };
        magic-backup = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
                OnCalendar = "09:30 UTC";
                Persistent = true;
            };
        };
    };
}
