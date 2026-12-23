{
  pkgs,
  lib,
  config,
  ...
}: let
  accountNames = ["personal" "work"];
  automatic = lib.genAttrs accountNames (name: config.accounts.email.accounts.${name}.automaticSync);
  scheduledAccounts = lib.attrNames (lib.filterAttrs (_: enabled: enabled) automatic);
  fastUnits = map (accountName: "mail-sync-${accountName}-fast.service") scheduledAccounts;
  mailSyncPackage = pkgs.isync.override {
    withCyrusSaslXoauth2 = true;
  };

  mailSync = pkgs.writeShellApplication {
    name = "mail-sync";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.notmuch
      pkgs.util-linux
      mailSyncPackage
    ];
    text = builtins.readFile ./scripts/mail-sync.sh;
  };

  mailSyncEnable = pkgs.writeShellApplication {
    name = "mail-sync-enable";
    runtimeInputs = [pkgs.coreutils];
    text = ''
      set -euo pipefail

      account="''${1:-}"
      case "$account" in
        personal | work) ;;
        *)
          printf 'Usage: mail-sync-enable {personal|work}\n' >&2
          exit 2
          ;;
      esac

      state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/mail-sync"
      install -d -m 0700 "$state_dir"
      if [[ " ${lib.concatStringsSep " " scheduledAccounts} " != *" $account "* ]]; then
        echo "Automatic synchronization is disabled in Home Manager for $account" >&2
        exit 1
      fi
      touch "$state_dir/$account.enabled"
      printf '%s mail synchronization timer enabled.\n' "$account"
    '';
  };

  mailCheckUnified = pkgs.writeShellApplication {
    name = "mail-check-unified";
    runtimeInputs = [pkgs.systemd];
    text = ''
      set -euo pipefail

      # Starting an already-running oneshot is coalesced by systemd, so this
      # safely shares the fast channels with their background timers.
      ${lib.optionalString (fastUnits != []) "systemctl --user start ${lib.escapeShellArgs fastUnits}"}
    '';
  };

  mkMailSyncService = accountName: tier: _: {
    Unit = {
      Description = "Synchronize ${accountName} ${tier} mail channels";
      After = ["graphical-session.target"];
      ConditionPathExists = "%h/.local/state/mail-sync/${accountName}.enabled";
    };
    Service = {
      Type = "oneshot";
      # Old clients may still have the previous unified command loaded.
      ExecCondition = lib.mkIf (!automatic.${accountName}) "${pkgs.coreutils}/bin/false";
      ExecStart = "${lib.getExe mailSync} ${accountName} ${tier} --scheduled";
      TimeoutStartSec = lib.mkIf (accountName == "work") "4m";
    };
  };

  mkMailSyncTimer = accountName: tier: schedule: {
    Unit.Description = "Periodically synchronize ${accountName} ${tier} mail channels";
    Timer = {
      OnBootSec = schedule.delay.${accountName};
      OnUnitActiveSec = schedule.interval;
      RandomizedDelaySec = "30s";
    };
    Install.WantedBy = lib.optionals automatic.${accountName} ["timers.target"];
  };

  tiers = {
    fast = {
      interval = "2m";
      delay = {
        personal = "2m";
        work = "3m";
      };
    };
    slow = {
      interval = "15m";
      delay = {
        personal = "5m";
        work = "6m";
      };
    };
  };
  units = mk:
    lib.concatMapAttrs (accountName: _:
      lib.mapAttrs' (tier: schedule:
        lib.nameValuePair "mail-sync-${accountName}-${tier}" (mk accountName tier schedule))
      tiers)
    automatic;
in {
  accounts.email.accounts = lib.genAttrs accountNames (name: {
    imapnotify.onNotify = "${lib.getExe mailSync} ${name} fast";
  });
  programs.aerc.extraAccounts.unified.check-mail-cmd = lib.getExe mailCheckUnified;
  programs.mbsync = {
    enable = true;
    package = mailSyncPackage;
  };
  services.imapnotify.enable = scheduledAccounts != [];
  home.packages = [mailSync mailSyncEnable mailCheckUnified];
  systemd.user = {
    services = units mkMailSyncService;
    timers = units mkMailSyncTimer;
  };
}
