{
  lib,
  pkgs,
  ...
}: let
  mkMailSubmit = accountName:
    pkgs.writeShellApplication {
      name = "mail-submit-${accountName}";
      runtimeInputs = [pkgs.msmtp];
      text = ''
        set -euo pipefail

        export MSMTPQ_Q="''${XDG_DATA_HOME:-$HOME/.local/share}/msmtp/queue/${accountName}"
        export MSMTPQ_LOG="''${XDG_DATA_HOME:-$HOME/.local/share}/msmtp/queue.log"
        export EMAIL_CONN_TEST=x
        export EMAIL_QUEUE_QUIET=t

        install -d -m 0700 "$MSMTPQ_Q"
        exec msmtpq --account=${accountName} --read-envelope-from "$@"
      '';
    };

  mailSubmitPersonal = mkMailSubmit "personal";
  mailSubmitWork = mkMailSubmit "work";

  mailQueueFlush = pkgs.writeShellApplication {
    name = "mail-queue-flush";
    runtimeInputs = [pkgs.msmtp];
    text = ''
      set -euo pipefail

      account="''${1:-}"
      case "$account" in
        personal | work) ;;
        *)
          printf 'Usage: mail-queue-flush {personal|work}\n' >&2
          exit 2
          ;;
      esac

      export MSMTPQ_Q="''${XDG_DATA_HOME:-$HOME/.local/share}/msmtp/queue/$account"
      export MSMTPQ_LOG="''${XDG_DATA_HOME:-$HOME/.local/share}/msmtp/queue.log"
      export EMAIL_CONN_TEST=x
      export EMAIL_QUEUE_QUIET=t

      install -d -m 0700 "$MSMTPQ_Q"
      exec msmtp-queue -r
    '';
  };

  mailQueueStatus = pkgs.writeShellApplication {
    name = "mail-queue-status";
    runtimeInputs = [pkgs.msmtp];
    text = ''
      set -euo pipefail

      for account in personal work; do
        export MSMTPQ_Q="''${XDG_DATA_HOME:-$HOME/.local/share}/msmtp/queue/$account"
        export MSMTPQ_LOG="''${XDG_DATA_HOME:-$HOME/.local/share}/msmtp/queue.log"
        printf '%s queue:\n' "$account"
        msmtp-queue -d
      done
    '';
  };

  mkMailQueueService = accountName: {
    Unit = {
      Description = "Retry queued ${accountName} mail";
      After = ["network-online.target"];
      ConditionPathExistsGlob = "%h/.local/share/msmtp/queue/${accountName}/*.mail";
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${lib.getExe mailQueueFlush} ${accountName}";
    };
  };

  mkMailQueueTimer = accountName: delay: {
    Unit.Description = "Periodically retry queued ${accountName} mail";
    Timer = {
      OnBootSec = delay;
      OnUnitActiveSec = "2m";
    };
    Install.WantedBy = ["timers.target"];
  };
in {
  programs.aerc.extraAccounts = {
    personal.outgoing = lib.getExe mailSubmitPersonal;
    work.outgoing = lib.getExe mailSubmitWork;
  };
  home.packages = [mailSubmitPersonal mailSubmitWork mailQueueFlush mailQueueStatus];
  programs.msmtp.enable = true;
  systemd.user = {
    services = {
      mail-queue-flush-personal = mkMailQueueService "personal";
      mail-queue-flush-work = mkMailQueueService "work";
    };
    timers = {
      mail-queue-flush-personal = mkMailQueueTimer "personal" "2m";
      mail-queue-flush-work = mkMailQueueTimer "work" "3m";
    };
  };
}
