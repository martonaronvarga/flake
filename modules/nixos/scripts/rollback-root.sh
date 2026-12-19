set -euo pipefail
mkdir -p /mnt
mount -o subvol=/ /dev/mapper/cryptroot /mnt
trap 'umount /mnt' EXIT

root=/mnt/root
blank=/mnt/root-blank
next=/mnt/root-next
previous=/mnt/root-previous

for path in "$root" "$blank" "$next" "$previous"; do
  if [[ -L "$path" ]]; then
    echo "Refusing a symbolic link at $path" >&2
    exit 1
  fi
done

# Recover an interruption between the two renames before preparing another snapshot.
if [[ ! -e "$root" && -e "$previous" ]]; then
  btrfs subvolume show "$previous" >/dev/null
  mv -T "$previous" "$root"
fi

btrfs subvolume show "$blank" >/dev/null
for path in "$root" "$next" "$previous"; do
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
if [[ -e "$root" ]]; then
  mv -T "$root" "$previous"
fi
if ! mv -T "$next" "$root"; then
  if [[ -e "$previous" ]]; then
    mv -T "$previous" "$root"
  fi
  exit 1
fi
if [[ -e "$previous" ]] && ! btrfs subvolume delete --recursive "$previous"; then
  echo "Root replaced. Cleanup of $previous will be retried on the next boot." >&2
fi
echo "Root rollback successful"
