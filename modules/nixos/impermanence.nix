_: {
  boot.initrd.systemd.services.btrfs-rollback = {
    description = "Rollback root filesystem to pristine state";
    before = ["sysroot.mount"];
    after = ["cryptsetup.target"];
    wantedBy = ["initrd.target"];
    serviceConfig = {
      Type = "oneshot";
      StandardOutput = "journal+console";
      StandardError = "journal+console";
    };
    script = "volume=root\n" + builtins.readFile ./scripts/rollback-subvolume.sh;
  };

  environment.persistence."/persist" = {
    hideMounts = true;
    directories = [
      "/var/log"
      "/var/lib/nixos"
      "/var/lib/systemd/coredump"
      "/secrets"
    ];
    files = [
      "/etc/machine-id"
    ];
  };

  fileSystems = {
    "/persist".neededForBoot = true;
    "/nix".neededForBoot = true;
    "/boot".neededForBoot = true;
  };
}
