{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  inherit (inventory) network;
  dedicated = inventory.backups.dedicatedShadeSftp;
  enabledJobs = lib.filterAttrs (_: job: job.enable) config.local.backups.resticSftp.jobs;
  # Limit physical I/O as well as priority on Shade's single NVMe.
  shadeResticLimits = {
    Nice = 19;
    CPUSchedulingPolicy = "idle";
    IOSchedulingClass = "idle";
    Slice = "maintenance.slice";
    Environment = ["GOMAXPROCS=1" "GOMEMLIMIT=512MiB"];
  };

  gloamStateSnapshot = pkgs.writeShellApplication {
    name = "gloam-state-snapshot";
    runtimeInputs = with pkgs; [coreutils jq openssh util-linux];
    text = ''
      exec ${pkgs.bash}/bin/bash ${./gloam-state-snapshot.sh} ${lib.escapeShellArg "${network.gloam.sshUser}@${network.gloam.wireguard.address}"} /persist/state/opentofu/gloam/capacity-mirror
    '';
  };
in {
  environment.systemPackages = [gloamStateSnapshot];
  local.backups.resticSftp = {
    repositories.dusk-restic = {
      user = "usu";
      identityFile =
        if dedicated
        then config.age.secrets.shade-dusk-restic-key.path
        else "/persist/home/usu/.ssh/id_ed25519";
      passwordFile = config.age.secrets.restic-shade-password.path;
      inhibitSleep = true;
      target = {
        user =
          if dedicated
          then "shade-backup"
          else "usu";
        host = network.dusk.wireguard.address;
        repositoryPath =
          if dedicated
          then "/shade"
          else "/persist/backups/restic/shade";
        hostKey = "${network.dusk.wireguard.address} ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHrll3wZxB7KTlmTMVXRwpQUNZpjoMIWEO58nM+lwL47";
      };
    };
    jobs = {
      shade-to-dusk = {
        enable = true;
        repository = "dusk-restic";
        prepareUnits = ["shade-backup-drain.service" "gloam-capacity-state-snapshot.service"];
        extraBackupArgs = ["--limit-upload=4096" "--no-scan" "--read-concurrency=1"];
        paths = [
          "/persist/home/usu"
          "/persist/state/opentofu/gloam"
        ];
        exclude = [
          "/persist/home/usu/.cache"
          "/persist/home/usu/.local/share/Trash"
          "/persist/home/usu/documents/backup/llm-downloads"
          "/persist/home/usu/downloads"
          "/persist/home/usu/.mozilla/firefox/*/cache2"
          "/persist/home/usu/flake/result"
          "/persist/home/usu/flake/result-*"
          "**/.Trash-1000"
          "**/.cache"
          "**/.direnv"
          "**/node_modules"
          "/persist/cache"
          "/persist/home/usu/.cargo/registry"
          "**/target/debug"
          "**/target/release"
        ];
        pruneOpts = [];
        checkOpts = [];
        timerConfig = {
          OnCalendar = "03:30";
          RandomizedDelaySec = "45m";
        };
      };
      shade-to-dusk-maintenance = {
        enable = !dedicated;
        repository = "dusk-restic";
        prepareUnits = ["shade-backup-drain.service"];
        pruneOpts = [
          "--keep-daily 7"
          "--keep-weekly 4"
          "--keep-monthly 6"
        ];
        timerConfig.OnCalendar = "Sun 04:30";
      };
    };
  };
  systemd.services = lib.mkMerge [
    (lib.mapAttrs' (name: _:
      lib.nameValuePair "restic-backups-${name}" {
        serviceConfig = shadeResticLimits;
      })
    enabledJobs)
    {
      # Snapshot deletion continues in the kernel after btrbk exits on resume.
      shade-backup-drain = {
        description = "Wait for pending Btrfs snapshot deletions before Restic";
        after = ["btrbk-snapshot.service"];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "-${pkgs.coreutils}/bin/timeout 15m ${pkgs.btrfs-progs}/bin/btrfs subvolume sync /persist";
          TimeoutStartSec = "16min";
        };
      };

      gloam-capacity-state-snapshot = {
        description = "Pull a consistent gloam capacity-state mirror";
        after = ["restic-backups-shade-to-dusk-repository-lock.service"];
        serviceConfig = {
          Type = "oneshot";
          User = "usu";
          ExecStart = "${gloamStateSnapshot}/bin/gloam-state-snapshot";
          TimeoutStartSec = "25min";
        };
      };
    }
  ];
}
