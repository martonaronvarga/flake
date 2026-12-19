{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  inherit (inventory) domain mail network;
  forgejoDomain = "git.${domain}";
  forgejoState = config.services.forgejo.stateDir;
  customDir = config.services.forgejo.customDir;
  forgejoCustom = pkgs.runCommand "forgejo-custom" {nativeBuildInputs = [pkgs.coreutils pkgs.imagemagick];} ''
    mkdir -p "$out/public/assets/img" "$out/public/assets/css" "$out/templates"

    magick ${../../../assets/forgejo/snowflake.jpg} -colorspace Gray -resize 240x240 -strip "$out/public/assets/img/mav-snowflake.png"
    magick ${../../../assets/forgejo/snowflake.jpg} -colorspace Gray -resize 180x180 -strip "$out/public/assets/img/apple-touch-icon.png"
    magick ${../../../assets/forgejo/snowflake.jpg} -colorspace Gray -resize 64x64 -strip "$out/public/assets/img/favicon.png"
    magick ${../../../assets/forgejo/snowflake.jpg} -colorspace Gray -resize 96x96 -strip "$out/public/assets/img/logo-embed.png"

    snowflake_png="$(${pkgs.coreutils}/bin/base64 -w0 "$out/public/assets/img/logo-embed.png")"
    cat > "$out/public/assets/img/logo.svg" <<EOF
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96" width="96" height="96">
      <image href="data:image/png;base64,$snowflake_png" width="96" height="96" preserveAspectRatio="xMidYMid slice"/>
    </svg>
    EOF
    cp "$out/public/assets/img/logo.svg" "$out/public/assets/img/favicon.svg"

    cp ${../../../assets/forgejo/theme-marton.css} "$out/public/assets/css/theme-marton.css"
    cp ${../../../assets/forgejo/home.tmpl} "$out/templates/home.tmpl"
  '';
  installForgejoCustom = pkgs.writeShellApplication {
    name = "install-forgejo-custom";
    runtimeInputs = [pkgs.coreutils];
    text = ''
      custom=${lib.escapeShellArg customDir}
      install -d -m 0750 ${lib.escapeShellArg "${forgejoState}/data/tmp/package-upload"}
      for directory in public/assets/img public/assets/css templates; do
        install -d -m 0755 "$custom/$directory"
        install -m 0644 ${forgejoCustom}/"$directory"/* "$custom/$directory/"
      done
    '';
  };
  dumpForgejo = pkgs.writeShellApplication {
    name = "dump-forgejo";
    runtimeInputs = [config.services.forgejo.package config.services.postgresql.package pkgs.coreutils pkgs.gnutar pkgs.zstd];
    text = ''
      umask 077
      staging="$(mktemp -d .forgejo-dump.XXXXXXXX)"
      name="forgejo-dump-$(date --utc +%Y%m%dT%H%M%S%NZ).tar"
      cleanup() {
        for file in "$staging/$name" "$staging/$name.zst" "$staging/postgresql.dump"; do
          if [ -f "$file" ]; then unlink "$file"; fi
        done
        rmdir "$staging"
      }
      trap cleanup EXIT
      forgejo dump --type tar --file "$staging/$name"
      # Use the native database dump for recovery. Forgejo's SQL export is
      # retained in its archive alongside the application files and repos.
      pg_dump --format=custom --compress=0 --file "$staging/postgresql.dump" \
        --dbname ${lib.escapeShellArg config.services.forgejo.database.name}
      pg_restore --list "$staging/postgresql.dump" >/dev/null
      tar --append --file "$staging/$name" -C "$staging" postgresql.dump
      zstd --quiet --rm -- "$staging/$name"
      tar --zstd -tf "$staging/$name.zst" >/dev/null
      mv -T -- "$staging/$name.zst" "$name.zst"
    '';
  };
  publishForgejoProfile = pkgs.writeShellScript "publish-forgejo-profile" ''
    set -eu

    ${config.services.postgresql.package}/bin/psql -d forgejo \
      -v ON_ERROR_STOP=1 \
      -c "update \"user\" set visibility = 0, theme = 'marton' where lower_name = 'usu';" \
      -c "insert into repo_unit (repo_id, type, config, created_unix) select repository.id, 10, '{}', extract(epoch from now())::bigint from repository join \"user\" on \"user\".id = repository.owner_id where \"user\".lower_name = 'usu' and not exists (select 1 from repo_unit where repo_unit.repo_id = repository.id and repo_unit.type = 10);"
  '';
in {
  services.forgejo = {
    enable = true;
    stateDir = "/var/lib/forgejo";
    database = {
      type = "postgres";
      user = "forgejo";
    };
    lfs = {
      enable = true;
      contentDir = "/var/lib/forgejo/data/lfs";
    };
    dump = {
      enable = true;
      backupDir = "/persist/backups/forgejo";
      interval = "04:15";
      type = "tar.zst";
      age = "7d";
    };
    secrets = {
      mailer.PASSWD = config.age.secrets.forgejo-mailer-password.path;
    };
    settings = {
      DEFAULT = {
        APP_NAME = "Marton A. Varga";
        APP_SLOGAN = "Personal software forge";
        RUN_MODE = "prod";
      };
      actions = {
        ENABLED = true;
        DEFAULT_ACTIONS_URL = "https://data.forgejo.org";
        ARTIFACT_RETENTION_DAYS = 30;
        LOG_RETENTION_DAYS = 30;
      };
      federation.ENABLED = false;
      mailer = {
        ENABLED = true;
        FROM = "Forgejo <${mail.sender}>";
        PROTOCOL = "smtps";
        SMTP_ADDR = "smtp.gmail.com";
        SMTP_PORT = 465;
        USER = mail.sender;
      };
      other = {
        SHOW_FOOTER_TEMPLATE_LOAD_TIME = false;
        SHOW_FOOTER_VERSION = false;
      };
      packages.ENABLED = false;
      repository = {
        ALLOW_ADOPTION_OF_UNADOPTED_REPOSITORIES = true;
        ALLOW_DELETION_OF_UNADOPTED_REPOSITORIES = false;
        DEFAULT_BRANCH = "main";
        DEFAULT_PRIVATE = "public";
        DISABLED_REPO_UNITS = "repo.packages";
        ENABLE_PUSH_CREATE_ORG = false;
        ENABLE_PUSH_CREATE_USER = true;
      };
      "cron.archive_cleanup" = {
        OLDER_THAN = "1h";
        SCHEDULE = "@every 30m";
      };
      server = {
        DISABLE_SSH = false;
        DOMAIN = forgejoDomain;
        ENABLE_GZIP = true;
        HTTP_ADDR = network.dusk.wireguard.address;
        HTTP_PORT = network.dusk.ports.forgejo;
        OFFLINE_MODE = true;
        ROOT_URL = "https://${forgejoDomain}/";
        LANDING_PAGE = "home";
        SSH_DOMAIN = forgejoDomain;
        SSH_LISTEN_HOST = network.dusk.wireguard.address;
        SSH_LISTEN_PORT = network.dusk.ports.forgejoSsh;
        SSH_PORT = network.dusk.ports.forgejoSsh;
        START_SSH_SERVER = true;
      };
      "service.explore".REQUIRE_SIGNIN_VIEW = false;
      service = {
        DEFAULT_ALLOW_CREATE_ORGANIZATION = false;
        DEFAULT_KEEP_EMAIL_PRIVATE = true;
        DEFAULT_USER_VISIBILITY = "public";
        DISABLE_REGISTRATION = true;
        ENABLE_NOTIFY_MAIL = true;
        NO_REPLY_ADDRESS = domain;
        SHOW_REGISTRATION_BUTTON = false;
      };
      session.COOKIE_SECURE = true;
      security = {
        # Gloam validates Cloudflare's client header and is our only HTTP proxy.
        REVERSE_PROXY_TRUSTED_PROXIES = "${network.gloam.wireguard.address}/32";
        REVERSE_PROXY_LIMIT = 1;
      };
      ui = {
        DEFAULT_SHOW_FULL_NAME = true;
        DEFAULT_THEME = "marton";
        SHOW_USER_EMAIL = false;
        THEMES = "forgejo-auto,forgejo-light,forgejo-dark,gitea-auto,gitea-light,gitea-dark,marton";
      };
    };
  };

  networking.firewall.interfaces.${network.wireguard.interface}.allowedTCPPorts = [
    network.dusk.ports.forgejo
    network.dusk.ports.forgejoSsh
  ];

  systemd.services = {
    forgejo = {
      after = ["wg-quick-${network.wireguard.interface}.service"];
      requires = ["wg-quick-${network.wireguard.interface}.service"];
      serviceConfig.ExecStartPre = lib.mkBefore ["${lib.getExe installForgejoCustom}"];
    };

    forgejo-dump.serviceConfig = {
      ExecStart = lib.mkForce (lib.getExe dumpForgejo);
      Nice = 10;
      IOSchedulingClass = "idle";
      TimeoutStartSec = "30m";
    };

    forgejo-profile-policy = {
      description = "Apply local Forgejo profile defaults";
      wantedBy = ["multi-user.target"];
      after = ["forgejo.service" "postgresql.service"];
      wants = ["forgejo.service"];
      serviceConfig = {
        Type = "oneshot";
        User = "forgejo";
        Group = "forgejo";
      };
      script = ''
        ${publishForgejoProfile}
      '';
    };

    forgejo-secrets = {
      after = ["var-lib-forgejo.mount" "systemd-tmpfiles-resetup.service"];
      serviceConfig = {
        ExecStartPre = "${pkgs.coreutils}/bin/install -d -m 0750 ${customDir}/conf";
      };
      wants = ["systemd-tmpfiles-resetup.service"];
    };
  };
}
