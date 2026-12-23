import ../../lib/mkServerDisk.nix {
  device = "/dev/sda";
  label = "gloam";
  espSize = "1G";
  swapSize = "4G";
  rootDevice = "/dev/disk/by-label/gloam";
}
