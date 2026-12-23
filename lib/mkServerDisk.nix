{
  device,
  label,
  espSize,
  swapSize,
  rootDevice,
  allowDiscards ? false,
}: let
  mkSubvolume = name: {
    mountpoint =
      if name == "root"
      then "/"
      else "/${name}";
    mountOptions = ["subvol=${name}" "compress=zstd" "noatime"];
  };
in {
  disko.devices = {
    disk = {
      main = {
        type = "disk";
        inherit device;
        content = {
          type = "gpt";
          partitions = {
            esp = {
              label = "esp";
              size = espSize;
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
              size = swapSize;
              content = {
                type = "luks";
                name = "cryptswap";
                content = {type = "swap";};
              };
            };
            root = {
              label = "root";
              size = "100%";
              content =
                {
                  type = "luks";
                  name = "cryptroot";

                  content = {
                    type = "btrfs";
                    extraArgs = ["-L" label "-f"];
                    postCreateHook = ''
                      MNTPOINT=$(mktemp -d)
                      mount "${rootDevice}" "$MNTPOINT" -o subvol=/ && {
                        trap 'umount "$MNTPOINT" && rm -rf "$MNTPOINT"' EXIT
                        if btrfs subvolume show "$MNTPOINT/root" >/dev/null 2>&1; then
                          btrfs subvolume snapshot -r "$MNTPOINT/root" "$MNTPOINT/root-blank" ||
                            { echo "Snapshot failed!" >&2; exit 1; }
                        else
                          echo "Root subvolume missing!" >&2
                          exit 1
                        fi
                      } || {
                        echo "Mount failed!" >&2
                        rm -rf "$MNTPOINT"
                        exit 1
                      }
                    '';
                    subvolumes = {
                      "/root" = mkSubvolume "root";
                      "/persist" = mkSubvolume "persist";
                      "/nix" = mkSubvolume "nix";
                      "/var" = mkSubvolume "var";
                      "/tmp" = mkSubvolume "tmp";
                    };
                  };
                }
                // (
                  if allowDiscards
                  then {extraOpenArgs = ["--allow-discards"];}
                  else {}
                );
            };
          };
        };
      };
    };
  };
}
