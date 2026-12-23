{
  lib,
  pkgs,
  repositoryLock,
}: name: job: let
  inherit (job) repo;
  lockUnit = "restic-backups-${name}-repository-lock.service";
  inhibitorUnit = "restic-backups-${name}-sleep-inhibitor.service";
  prerequisites = [lockUnit] ++ job.prepareUnits;
  hold = pkgs.writeShellScript "restic-${name}-hold" ''
    set -eu
    ${pkgs.systemd}/bin/systemd-notify --ready
    exec ${pkgs.coreutils}/bin/sleep infinity
  '';
  sleepInhibitor = pkgs.writeShellScript "restic-${name}-sleep-inhibitor" ''
    # Only the process running under a successfully acquired lock reports ready.
    # systemd-inhibit strips NOTIFY_SOCKET before it starts the child.
    for attempt in {1..5}; do
      ${pkgs.systemd}/bin/systemd-inhibit --what=sleep --mode=block \
        --who=${lib.escapeShellArg "Restic backup ${name}"} \
        --why="Protecting an active Restic backup" \
        ${pkgs.coreutils}/bin/env "NOTIFY_SOCKET=$NOTIFY_SOCKET" ${hold} && exit 0
      ${pkgs.coreutils}/bin/sleep 2
    done
    exit 1
  '';
in
  {
    "restic-backups-${name}-repository-lock" = {
      description = "Serialize Restic jobs accessing ${repo.target.host}:${repo.target.repositoryPath}";
      unitConfig.StopWhenUnneeded = true;
      serviceConfig = {
        Type = "notify";
        NotifyAccess = "all";
        User = repo.user;
        TimeoutStartSec = "2h";
        ExecStart = pkgs.writeShellScript "restic-${name}-repository-lock" ''
          set -eu
          exec 9>${lib.escapeShellArg (repositoryLock job)}
          ${pkgs.util-linux}/bin/flock --exclusive 9
          exec ${hold}
        '';
      };
    };
    "restic-backups-${name}" = {
      after = prerequisites ++ lib.optional repo.inhibitSleep inhibitorUnit;
      wants = job.prepareUnits;
      requires = [lockUnit] ++ lib.optional repo.inhibitSleep inhibitorUnit;
      startLimitIntervalSec = 7200;
      startLimitBurst = 4;
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = "15m";
        KillMode = "control-group";
      };
    };
  }
  // lib.optionalAttrs repo.inhibitSleep {
    "restic-backups-${name}-sleep-inhibitor" = {
      description = "Sleep inhibitor for Restic backup ${name}";
      after = prerequisites;
      requires = [lockUnit];
      unitConfig.StopWhenUnneeded = true;
      serviceConfig = {
        Type = "notify";
        NotifyAccess = "all";
        ExecStart = sleepInhibitor;
        TimeoutStartSec = "20s";
      };
    };
  }
