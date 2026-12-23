set -euo pipefail
case "$volume" in
  root|home) ;;
  *) echo "Unexpected rollback target" >&2; exit 1 ;;
esac
mkdir -p /mnt
mount -o subvol=/ /dev/mapper/cryptroot /mnt
trap 'umount /mnt' EXIT

current="/mnt/$volume"
blank="$current-blank"
next="$current-next"
previous="$current-previous"

for path in "$current" "$blank" "$next" "$previous"; do
  if [[ -L "$path" ]]; then
    echo "Refusing a symbolic link at $path" >&2
    exit 1
  fi
done

# Recover an interruption between the two renames before preparing another snapshot.
if [[ ! -e "$current" && -e "$previous" ]]; then
  btrfs subvolume show "$previous" >/dev/null
  mv -T "$previous" "$current"
fi

if [[ "$volume" = home && ! -d /mnt/persist/home/usu ]]; then
  echo "Missing persistent home, refusing to reset /home" >&2
  exit 1
fi
btrfs subvolume show "$blank" >/dev/null
for path in "$current" "$next" "$previous"; do
  if [[ -e "$path" ]]; then
    btrfs subvolume show "$path" >/dev/null
  fi
done

if [[ -e "$next" ]]; then
  btrfs subvolume delete --recursive "$next"
fi
btrfs subvolume snapshot "$blank" "$next"

if [[ -e "$previous" ]]; then
  btrfs subvolume delete --recursive "$previous"
fi
if [[ -e "$current" ]]; then
  mv -T "$current" "$previous"
fi
if ! mv -T "$next" "$current"; then
  if [[ -e "$previous" ]]; then
    mv -T "$previous" "$current"
  fi
  exit 1
fi
if [[ -e "$previous" ]] && ! btrfs subvolume delete --recursive "$previous"; then
  echo "/$volume replaced. Cleanup of $previous will be retried on the next boot." >&2
fi
echo "/$volume rollback successful"
