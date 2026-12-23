{
  config,
  lib,
  pkgs,
  osConfig,
  ...
}: let
  inherit (config.accounts.email.accounts) personal work;
  inherit (osConfig.age) secrets;
  ttkPasswordPath = secrets.ttk-mail-password.path;
  aercOauthToken = import ./oauth-token.nix {
    inherit pkgs lib;
    account = personal.address;
  };
  ttkOauthToken = import ./oauth-token.nix {
    inherit pkgs lib;
    account = work.address;
    name = "ttk-oauth-token";
    label = "TTK Microsoft 365";
    reauthCommand = "ttk-oauth-reauth";
  };

  ttkOauthReauth = pkgs.writeShellApplication {
    name = "ttk-oauth-reauth";
    runtimeInputs = [pkgs.oama];
    text = ''
      set -euo pipefail
      exec oama authorize microsoft ${lib.escapeShellArg work.address} --device
    '';
  };

  ttkOauthCheck = pkgs.writeShellApplication {
    name = "ttk-oauth-check";
    text = ''
      ${lib.getExe ttkOauthToken} >/dev/null
    '';
  };

  aercOauthCheck = pkgs.writeShellApplication {
    name = "aerc-oauth-check";
    text = ''
      # The provider owns refresh and safe diagnostics; never log its token.
      ${lib.getExe aercOauthToken} >/dev/null
    '';
  };

  aercOauthReauth = pkgs.writeShellApplication {
    name = "aerc-oauth-reauth";
    runtimeInputs = [
      pkgs.oama
    ];

    text = ''
      set -euo pipefail
      exec oama authorize google ${lib.escapeShellArg personal.address}
    '';
  };

  ttkMailPassword = pkgs.writeShellApplication {
    name = "ttk-mail-password";
    runtimeInputs = [pkgs.coreutils];
    text = ''
      set -euo pipefail

      password_file=${lib.escapeShellArg ttkPasswordPath}
      if [[ ! -r "$password_file" ]]; then
        printf 'TTK mail credential is unavailable: %s\n' "$password_file" >&2
        exit 1
      fi

      exec cat "$password_file"
    '';
  };

  ttkMailCheck = pkgs.writers.writePython3Bin "ttk-mail-check" {} ''
    import imaplib
    import smtplib
    import ssl
    import sys
    from pathlib import Path

    USERNAME = "${work.userName}"
    PASSWORD_PATH = Path("${ttkPasswordPath}")


    class ImapAuthenticationError(Exception):
        pass


    try:
        password = PASSWORD_PATH.read_text().rstrip("\r\n")
    except OSError as error:
        print(f"TTK mail credential is unavailable: {error}", file=sys.stderr)
        sys.exit(1)

    try:
        context = ssl.create_default_context()

        with imaplib.IMAP4_SSL(
            "${work.imap.host}", ${toString work.imap.port}, ssl_context=context, timeout=20
        ) as imap:
            try:
                imap.login(USERNAME, password)
            except imaplib.IMAP4.abort:
                raise
            except imaplib.IMAP4.error as error:
                raise ImapAuthenticationError(str(error)) from error
            status, folders = imap.list()
            if status != "OK":
                raise RuntimeError(f"IMAP LIST failed: {status}")
            folder_count = len(folders or [])

        with smtplib.SMTP_SSL(
            "${work.smtp.host}", ${toString work.smtp.port}, context=context, timeout=20
        ) as smtp:
            smtp.login(USERNAME, password)
            code, _ = smtp.noop()
            if code != 250:
                raise RuntimeError(f"SMTP NOOP failed: {code}")
    except (ImapAuthenticationError, smtplib.SMTPAuthenticationError) as error:
        print(f"TTK mail authentication failed: {error}", file=sys.stderr)
        sys.exit(2)
    except ssl.SSLError as error:
        print(f"TTK mail TLS failed: {error}", file=sys.stderr)
        sys.exit(3)
    except (TimeoutError, ConnectionError, OSError, imaplib.IMAP4.abort,
            smtplib.SMTPServerDisconnected) as error:
        print(f"TTK mail connectivity failed: {error}", file=sys.stderr)
        sys.exit(4)
    except Exception as error:
        print(f"TTK mail check failed: {error}", file=sys.stderr)
        sys.exit(1)

    print(f"TTK mail authentication is healthy ({folder_count} IMAP folders).")
  '';
in {
  accounts.email.accounts = {
    personal.passwordCommand = lib.getExe aercOauthToken;
    work.passwordCommand = lib.getExe ttkMailPassword;
  };
  home.packages = [
    pkgs.oama
    aercOauthToken
    aercOauthCheck
    aercOauthReauth
    ttkOauthToken
    ttkOauthReauth
    ttkOauthCheck
    ttkMailCheck
    ttkMailPassword
  ];
  xdg.configFile."oama/config.yaml".text = ''
    encryption:
      tag: KEYRING

    services:
      google:
        # Mail for IMAP/SMTP, CardDAV for Google contacts.
        # If Google rejects the carddav scope for your app, use:
        # https://www.googleapis.com/auth/contacts
        auth_scope: 'https://mail.google.com/ https://www.googleapis.com/auth/carddav'

        client_id_cmd: 'cat ${secrets.aerc-client-id.path}'
        client_secret_cmd: 'cat ${secrets.aerc-client-secret.path}'

      microsoft:
        client_id: '45bddbb4-33cc-442c-93d2-4b9e95c8844a'
        tenant: '2cc28feb-2fc7-4e24-802c-86ac0a251cfb'
        auth_scope: 'https://outlook.office.com/IMAP.AccessAsUser.All https://outlook.office.com/SMTP.Send offline_access'
  '';

  systemd.user.services = {
    aerc-oauth-check = {
      Unit = {
        Description = "Check Gmail OAuth token for aerc";
        After = ["graphical-session.target"];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.getExe aercOauthCheck}";
      };
    };

    ttk-mail-check = {
      Unit = {
        Description = "Check TTK IMAP and SMTP authentication";
        After = ["graphical-session.target"];
      };
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe ttkMailCheck;
        TimeoutStartSec = "2m";
      };
    };
  };

  systemd.user.timers = {
    aerc-oauth-check = {
      Unit.Description = "Periodically check Gmail OAuth token for aerc";
      Timer = {
        OnBootSec = "2m";
        OnUnitActiveSec = "30m";
      };
      Install.WantedBy = lib.optionals personal.automaticSync ["timers.target"];
    };

    ttk-mail-check = {
      Unit.Description = "Periodically check TTK IMAP and SMTP authentication";
      Timer = {
        OnBootSec = "5m";
        OnUnitActiveSec = "30m";
        RandomizedDelaySec = "1m";
      };
      Install.WantedBy = lib.optionals work.automaticSync ["timers.target"];
    };
  };

  # Credential recovery:
  #   agenix -e secrets/ttk_mail_password.age
  #   nh os switch .#shade
  #   ttk-mail-check
  # OAuth recovery:
  #   aerc-oauth-reauth
  #   systemctl --user start mail-sync-personal-fast.service
  # Enable scheduled sync only after a successful manual first run:
  #   mail-sync work fast (manual only until work.automaticSync is enabled)
  #   mail-sync personal fast && mail-sync personal slow && mail-sync-enable personal
}
