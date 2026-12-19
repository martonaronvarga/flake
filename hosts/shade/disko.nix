{
  disko.devices = {
    disk = {
      nvme = {
        type = "disk";
        device = "/dev/nvme0n1";
        content = {
          type = "gpt";
          partitions = {
            esp = {
              label = "esp";
              size = "4G";
              # EFI Filesystem
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = ["umask=077"];
              };
            };
            swap = {
              label = "swap";
              size = "16G";
              content = {
                type = "luks";
                name = "cryptswap";
                content = {type = "swap";};
              };
            };
            root = {
              label = "root";
              size = "100%";
              content = {
                type = "luks";
                name = "cryptroot";
                extraOpenArgs = ["--allow-discards"];
                content = {
                  type = "btrfs";
                  extraArgs = ["-L" "nixos" "-f"];
                  postCreateHook = ''
                    MNTPOINT=$(mktemp -d)
                    mount "/dev/mapper/cryptroot" "$MNTPOINT" -o subvol=/ && {
                      trap 'umount "$MNTPOINT" && rm -rf "$MNTPOINT"' EXIT
                      if btrfs subvolume show "$MNTPOINT/root" >/dev/null 2>&1; then
                        btrfs subvolume snapshot -r "$MNTPOINT/root" "$MNTPOINT/root-blank" ||
                          { echo "Root snapshot failed!" >&2; exit 1; }
                      else
                        echo "Root subvolume missing!" >&2
                        exit 1
                      fi

                      if btrfs subvolume show "$MNTPOINT/home" >/dev/null 2>&1; then
                        install -d -m 0700 -o 1000 -g 100 "$MNTPOINT/home/usu"
                        btrfs subvolume snapshot -r "$MNTPOINT/home" "$MNTPOINT/home-blank" ||
                          { echo "Home snapshot failed!" >&2; exit 1; }
                      else
                        echo "Home subvolume missing!" >&2
                        exit 1
                      fi
                    } || {
                      echo "Mount failed!" >&2
                      rm -rf "$MNTPOINT"
                      exit 1
                    }
                  '';
                  subvolumes = {
                    "/root" = {
                      mountpoint = "/";
                      mountOptions = ["subvol=root" "compress=zstd" "noatime"];
                    };
                    "/persist" = {
                      mountpoint = "/persist";
                      mountOptions = ["subvol=persist" "compress=zstd" "noatime"];
                    };
                    # Inherits the /persist mount while remaining outside its snapshots.
                    "/persist/cache" = {};
                    "/home" = {
                      mountpoint = "/home";
                      mountOptions = ["subvol=home" "compress=zstd" "noatime"];
                    };
                    "/nix" = {
                      mountpoint = "/nix";
                      mountOptions = ["subvol=nix" "compress=zstd" "noatime"];
                    };
                    "/tmp" = {
                      mountpoint = "/tmp";
                      mountOptions = ["subvol=tmp" "compress=zstd" "noatime"];
                    };
                    "/.snapshots" = {
                      mountpoint = "/.snapshots";
                      mountOptions = ["subvol=.snapshots" "compress=zstd" "noatime"];
                    };
                  };
                };
              };
            };
          };
        };
      };
    };
  };
}
