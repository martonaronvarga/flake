{
  lib,
  pkgs,
}: job: let
  inherit (job) repo;
  sftpCommand = "ssh ${repo.target.user}@${repo.target.host} -i ${repo.identityFile} -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o ControlMaster=no -o ControlPath=none -o ControlPersist=no -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/ssh/known_hosts.d/${job.repository} -s sftp";
  sftpOption = "sftp.command=${sftpCommand}";
in {
  inherit (repo) user passwordFile;
  inherit (job) paths exclude;
  extraBackupArgs = job.extraBackupArgs ++ ["--retry-lock=1h"];
  pruneOpts = job.pruneOpts ++ lib.optional (job.pruneOpts != []) "--retry-lock=1h";
  checkOpts = job.checkOpts ++ lib.optional (job.checkOpts != []) "--retry-lock=1h";
  initialize = job.paths != [];
  repository = "sftp:${repo.target.user}@${repo.target.host}:${repo.target.repositoryPath}";
  extraOptions = [
    "sftp.command='${sftpCommand}'"
  ];
  # The upstream pre-start runs this hook before initialization. Only
  # missing repositories (exit 10) may proceed to the init check.
  # The upstream prune command already runs unlock before maintenance.
  backupPrepareCommand = lib.mkIf (job.paths != []) ''
    ${lib.getExe pkgs.restic} -o ${lib.escapeShellArg sftpOption} unlock || {
      status=$?
      if [ "$status" -ne 10 ]; then exit "$status"; fi
    }
  '';
}
