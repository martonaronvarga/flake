{
  config,
  lib,
  pkgs,
  ...
}: let
  basicHardening = {
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectHome = true;
    RestrictSUIDSGID = true;
    LockPersonality = true;
  };
  scrubSleepInhibitor = pkgs.writeShellScript "btrfs-scrub-sleep-inhibitor" ''
    while true; do
      ${pkgs.systemd}/bin/systemd-inhibit --what=sleep --mode=block \
        --who="Btrfs scrub" --why="Complete filesystem integrity verification" \
        ${pkgs.coreutils}/bin/sleep infinity &
      child=$!
      ${pkgs.coreutils}/bin/sleep 1
      if kill -0 "$child" 2>/dev/null; then
        ${pkgs.systemd}/bin/systemd-notify --ready
        wait "$child"
        exit $?
      fi
      wait "$child" || true
      ${pkgs.coreutils}/bin/sleep 1
    done
  '';
in {
  boot.kernelParams = ["audit=1"];

  security = {
    apparmor = {
      enable = true;
      killUnconfinedConfinables = false;
      policies.node-exporter = lib.mkIf config.services.prometheus.exporters.node.enable {
        state = "enforce";
        profile = ''
          profile node-exporter flags=(attach_disconnected) {
            /nix/store/** mrix,
            / r,
            /**/ r,
            /proc/** r,
            /sys/** r,
            /etc/{hostname,os-release,nsswitch.conf,passwd,group,localtime} r,
            /etc/ssl/certs/** r,
            /run/{current-system,booted-system}/** r,
            /run/systemd/{private,notify} rw,
            /run/dbus/system_bus_socket rw,
            /run/udev/data/b[0-9]*:[0-9]* r,
            /var/lib/prometheus-node-exporter-textfiles/** r,
            /dev/null rw,
            signal (receive) set=(term, kill, cont, exists) peer=unconfined,
            signal (send, receive) set=(term, urg) peer=node-exporter,
            network inet stream,
            network inet6 stream,
            network unix,
            network netlink raw,
            network netlink dgram,
            deny /run/agenix/** r,
            deny /home/** r,
            deny /persist/home/** r,
            deny /etc/shadow r,
            deny /etc/gshadow r,
            deny /persist/etc/** r,
            deny /etc/agenix/** r,
          }
        '';
      };
    };
    auditd.enable = true;
    audit.enable = true;
  };

  services = {
    fstrim.enable = lib.mkDefault true;
    openssh.settings = {
      AllowUsers = ["usu"];
      PermitRootLogin = "no";
      X11Forwarding = false;
    };
    smartd = {
      enable = lib.mkDefault true;
      autodetect = lib.mkDefault true;
    };
    btrfs.autoScrub = {
      enable = lib.mkDefault true;
      fileSystems = lib.mkDefault ["/"];
      interval = lib.mkDefault "weekly";
    };
  };

  systemd.services = lib.mkMerge [
    (lib.mkIf config.services.btrfs.autoScrub.enable {
      "btrfs-scrub@" = {
        requires = ["btrfs-scrub-sleep-inhibitor@%i.service"];
        after = ["btrfs-scrub-sleep-inhibitor@%i.service"];
      };
      "btrfs-scrub-sleep-inhibitor@" = {
        description = "Prevent suspend during Btrfs scrub on %f";
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "notify";
          NotifyAccess = "all";
          ExecStart = scrubSleepInhibitor;
          TimeoutStartSec = "infinity";
        };
      };
    })
    (lib.mkIf config.services.grafana.enable {
      grafana.serviceConfig = basicHardening;
    })
    (lib.mkIf config.services.nginx.enable {
      nginx.serviceConfig = basicHardening;
    })
    (lib.mkIf config.services.prometheus.enable {
      prometheus.serviceConfig = basicHardening;
    })
    (lib.mkIf config.services.prometheus.exporters.node.enable {
      prometheus-node-exporter = {
        requires = ["apparmor.service"];
        after = ["apparmor.service"];
        serviceConfig = basicHardening // {AppArmorProfile = "node-exporter";};
      };
    })
    (lib.mkIf config.services.vaultwarden.enable {
      vaultwarden.serviceConfig = basicHardening;
    })
    (lib.mkIf config.services.forgejo.enable {
      forgejo.serviceConfig = basicHardening;
    })
  ];

  environment.systemPackages = with pkgs; [
    apparmor-utils
    audit
    smartmontools
  ];
}
