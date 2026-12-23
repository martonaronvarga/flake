import ../../lib/mkServerDisk.nix {
  device = "/dev/sda";
  label = "dusk";
  espSize = "4G";
  swapSize = "8G";
  rootDevice = "/dev/mapper/cryptroot";
  allowDiscards = true;
}
