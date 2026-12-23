{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.local.backups.resticSftp;
  enabledJobs =
    lib.mapAttrs (_: job: job // {repo = cfg.repositories.${job.repository};})
    (lib.filterAttrs (_: job: job.enable) cfg.jobs);
  repositoryLock = job: "/run/restic-sftp-locks/${builtins.hashString "sha256" "${job.repo.target.host}:${job.repo.target.repositoryPath}"}.lock";
  mkBackup = import ./restic-sftp/transport.nix {inherit lib pkgs;};
  mkServices = import ./restic-sftp/execution.nix {inherit lib pkgs repositoryLock;};
in {
  imports = [./restic-sftp/options.nix];

  config = lib.mkIf (enabledJobs != {}) {
    assertions =
      [
        {
          assertion = lib.all (name: builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" name != null) (lib.attrNames cfg.repositories);
          message = "Restic repository names must be safe known_hosts filenames.";
        }
        {
          assertion = lib.all (job: job.paths != [] || job.pruneOpts != [] || job.checkOpts != []) (lib.attrValues enabledJobs);
          message = "An enabled Restic job needs paths or maintenance options.";
        }
      ]
      ++ lib.mapAttrsToList (name: job: {
        assertion = job.timerConfig.OnCalendar != null || job.timerConfig.OnActiveSec != null;
        message = "Restic job ${name} needs OnCalendar or OnActiveSec.";
      })
      enabledJobs;
    environment.systemPackages = [pkgs.restic];

    systemd.tmpfiles.rules =
      ["d /run/restic-sftp-locks 0755 root root -"]
      ++ lib.unique (lib.mapAttrsToList (_: job: "f ${repositoryLock job} 0600 ${job.repo.user} - -") enabledJobs);

    environment.etc = lib.mapAttrs' (name: repo:
      lib.nameValuePair "ssh/known_hosts.d/${name}" {text = repo.target.hostKey + "\n";})
    cfg.repositories;

    services.restic.backups = lib.mapAttrs (_: job:
      mkBackup job
      // {
        timerConfig = lib.filterAttrs (_: value: value != null) job.timerConfig;
      })
    enabledJobs;
    systemd.services = lib.mkMerge (lib.mapAttrsToList mkServices enabledJobs);
  };
}
