{pkgs, ...}: {
  hardware.enableRedistributableFirmware = true;

  boot = {
    initrd = {
      systemd.enable = true;
      supportedFilesystems = ["btrfs"];
      availableKernelModules = ["xhci_pci" "virtio_pci" "virtio_scsi" "sd_mod"];
      systemd.services.btrfs-rollback.requires = ["systemd-cryptsetup@cryptroot.service"];
    };

    loader = {
      efi.canTouchEfiVariables = false;
      systemd-boot.enable = true;
    };

    kernelParams = ["console=tty1" "console=ttyS0,115200"];
    kernelPackages = pkgs.linuxPackages_latest;
  };
}
