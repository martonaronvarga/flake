{
  pkgs,
  self,
}: let
  archive = self.nixosConfigurations.dusk.config.systemd.services.continuwuity-weekly-archive.serviceConfig.ExecStart;
in
  pkgs.runCommand "matrix-backup-retention-test" {nativeBuildInputs = [pkgs.gnutar pkgs.zstd];} ''
    umask 077
    tree="$PWD/tree"
    weekly="$tree/persist/backups/continuwuity/weekly"
    metrics="$tree/var/lib/prometheus-node-exporter-textfiles"
    mkdir -p "$weekly" "$metrics" "$tree/persist/backups/continuwuity/database"
    for day in 01 02 03 04; do
      tar -C "$tree" --zstd -cf "$weekly/continuwuity-200001''${day}T000000Z.tar.zst" \
        persist/backups/continuwuity/database
    done
    printf 'incomplete data\n' > "$weekly/continuwuity-20990101T000000Z.tar.zst"

    if ${archive} "$tree"; then
      echo "The archive incorrectly succeeded with no media directory" >&2
      exit 1
    fi
    test -f "$weekly/continuwuity-20000101T000000Z.tar.zst"
    test -z "$(find "$weekly" -name '.continuwuity-*' -print -quit)"
    test ! -e "$metrics/continuwuity-weekly.prom"
    test "$(find "$weekly" -name '*.tar.zst' | wc -l)" = 5

    mkdir -p "$tree/var/lib/continuwuity/media"
    ${archive} "$tree"
    grep -Fx 'continuwuity_weekly_archive_count 4' "$metrics/continuwuity-weekly.prom"
    test "$(stat -c %a "$metrics/continuwuity-weekly.prom")" = 644
    test -z "$(find "$weekly" -type f -perm /077 -print -quit)"
    test "$(find "$weekly" -name '*.verified' | wc -l)" = 4
    test ! -e "$weekly/continuwuity-20000101T000000Z.tar.zst"
    test -f "$weekly/continuwuity-20000102T000000Z.tar.zst"
    test -f "$weekly/continuwuity-20990101T000000Z.tar.zst"
    touch "$out"
  ''
