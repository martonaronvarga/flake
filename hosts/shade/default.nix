{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  inherit (inventory) network;
  lockBeforeSleep = pkgs.writeShellApplication {
    name = "shade-lock-before-sleep";
    runtimeInputs = [pkgs.coreutils pkgs.jq pkgs.systemd];
    text = ''
      sessions="$(loginctl list-sessions --json=short | jq -r '
        .[] | select(.seat != null and (.class | startswith("user"))) | [.session, .user] | @tsv
      ')"
      graphical_user=""
      while IFS=$'\t' read -r session user; do
        [[ -n "$session" ]] || continue
        kind="$(loginctl show-session "$session" --property=Type --value)"
        case "$kind" in
          wayland|x11)
            if [[ "$kind" != wayland || "$user" != usu || -n "$graphical_user" ]]; then
              echo "Cannot confirm locking for every local graphical session" >&2
              exit 1
            fi
            graphical_user="$user"
            ;;
        esac
      done <<< "$sessions"
      [[ -n "$graphical_user" ]] || exit 0

      manager=(systemctl --user --machine="$graphical_user@.host" --no-ask-password)
      # Starting a notify unit waits for the compositor's locked event.
      if ! timeout 12s "''${manager[@]}" start hyprlock-session.service ||
        ! "''${manager[@]}" is-active --quiet hyprlock-session.service; then
        echo "Sleep cancelled because Hyprlock did not confirm the session lock" >&2
        exit 1
      fi
    '';
  };
  setMicBoost = "${pkgs.alsa-utils}/bin/amixer -c PCH cset name='Internal Mic Boost Volume' 0";
  nixBuildRemote = pkgs.writeShellApplication {
    name = "nix-build-remote";
    runtimeInputs = [pkgs.nix];
    text = ''
      set -euo pipefail
      if [ "$#" -eq 0 ]; then
        echo "Usage: nix-build-remote [options] INSTALLABLE (e.g. .#shade)" >&2
        exit 2
      fi
      exec nix build --max-jobs 0 "$@"
    '';
  };
in {
  imports = [
    ./hardware.nix
    ./disko.nix
    ./cache.nix
    ./fingerprint.nix
    ./services/monitoring.nix
    ./services/backups.nix
  ];

  home-manager.users.usu.imports = [../../modules/home];

  users.mutableUsers = false;
  users.users.usu = {
    isNormalUser = true;
    hashedPasswordFile = config.age.secrets.usu-password-hash.path;
    shell = pkgs.zsh;
    extraGroups = ["wheel" "networkmanager" "video" "audio" "input" "tty"];
  };

  age = {
    identityPaths = ["/persist/home/usu/.ssh/id_ed25519"];
    secrets = {
      usu = {
        file = ../../secrets/usu.age;
        owner = "usu";
        mode = "600";
      };
      usu-password-hash = {
        file = ../../secrets/usu_password_hash.age;
        owner = "root";
      };
      aerc-client-id = {
        file = ../../secrets/aerc_client_id.age;
        owner = "usu";
      };
      aerc-client-secret = {
        file = ../../secrets/aerc_client_secret.age;
        owner = "usu";
      };
      ttk-mail-password = {
        file = ../../secrets/ttk_mail_password.age;
        owner = "usu";
      };
      oci-config = {
        file = ../../secrets/oci_config.age;
        owner = "usu";
      };
      oci-private-key = {
        file = ../../secrets/oci_private_key.age;
        owner = "usu";
      };
      restic-shade-password = {
        file = ../../secrets/restic_shade_password.age;
        owner = "usu";
      };
      shade-dusk-restic-key = lib.mkIf inventory.backups.dedicatedShadeSftp {
        file = ../../secrets/shade_dusk_restic_key.age;
        owner = "usu";
      };
      shade-wg-private-key = {
        file = ../../secrets/shade_wg_private_key.age;
        owner = "root";
      };
      shade-dusk-builder-key = {
        file = ../../secrets/shade_dusk_builder_key.age;
        owner = "root";
      };
      radicle-user-passphrase = lib.mkIf inventory.radicle.enable {
        file = ../../secrets/radicle_user_passphrase.age;
        owner = "usu";
      };
    };
  };

  local = {
    flakePath = "/persist/home/usu/flake";
    nixPolicy = {
      trustedUsers = ["root" "usu"];
      extraSubstituters = [
        "https://numtide.cachix.org?priority=3"
        "https://nix-community.cachix.org?priority=4"
        "https://hyprland.cachix.org"
      ];
      extraTrustedPublicKeys = [
        "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE="
      ];
    };

    networking.wireguardClient = {
      mtu = 1360;
      routeGuard.targets = [network.dusk.wireguard.address];
    };

    networking.privacyDns = {
      enable = true;
      allWifi = true;
      servers = [
        "9.9.9.9#dns.quad9.net"
        "149.112.112.112#dns.quad9.net"
        "1.1.1.1#cloudflare-dns.com"
        "1.0.0.1#cloudflare-dns.com"
        "2620:fe::fe#dns.quad9.net"
        "2606:4700:4700::1111#cloudflare-dns.com"
      ];
    };

    bootSecurity = {
      enableSecureBoot = true;
      enableTpmUnlock = true;
      luksDeviceNames = ["cryptroot" "cryptswap"];
    };
  };

  boot.kernel.sysctl."vm.swappiness" = 10;

  networking = {
    firewall.interfaces.${network.wireguard.interface}.allowedTCPPorts = lib.optional inventory.radicle.enable network.shade.ports.radicleNode;

    networkmanager = {
      plugins = [pkgs.networkmanager-openconnect];
      ensureProfiles.profiles.elte-vpn = {
        connection = {
          id = "elte-vpn";
          # Manage the existing profile rather than creating a second ELTE VPN.
          uuid = "005a1f5f-c688-4c95-ab51-e06ee3bd9eab";
          type = "vpn";
          autoconnect = false;
          # OpenConnect requires a system-wide connection.
          permissions = "";
        };
        vpn = {
          service-type = "org.freedesktop.NetworkManager.openconnect";
          gateway = "fw2.vpn.elte.hu:4443";
          protocol = "fortinet";
          authtype = "password";
          # Authentication cookies are transient, not saved credentials.
          cookie-flags = 2;
          gateway-flags = 2;
          gwcert-flags = 2;
        };
        vpn-secrets."form:_login:username" = "usumusu";
        ipv4.method = "auto";
        ipv6.method = "auto";
      };
    };
  };

  nix = {
    distributedBuilds = true;
    buildMachines = [
      {
        hostName = network.dusk.wireguard.address;
        protocol = "ssh-ng";
        sshUser = "nix-builder";
        sshKey = config.age.secrets.shade-dusk-builder-key.path;
        system = "x86_64-linux";
        maxJobs = 2;
        speedFactor = 2;
        supportedFeatures = ["benchmark" "big-parallel" "kvm"];
      }
    ];
  };

  programs = {
    # Supply OpenConnect's graphical authentication helper for nmcli and Waybar.
    nm-applet.enable = true;
    ssh.knownHosts.dusk-builder = {
      hostNames = [network.dusk.wireguard.address];
      publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHrll3wZxB7KTlmTMVXRwpQUNZpjoMIWEO58nM+lwL47";
    };
    ssh.knownHosts.gloam = {
      hostNames = [network.gloam.wireguard.address];
      publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOfsmTWZfEGh/4sY/zZ7fHM08aCPqK9NUXRZlkMJebgF";
    };
  };

  services = {
    avahi = {
      enable = true;
      nssmdns4 = true;
      openFirewall = true;
    };

    btrbk.instances.snapshot = {
      # snapshot on the start and the middle of every hour.
      onCalendar = "*:00,30";
      settings = {
        timestamp_format = "long-iso";
        preserve_day_of_week = "monday";
        preserve_hour_of_day = "23";
        # All snapshots are retained for at least 6 hours regardless of other policies.
        snapshot_preserve_min = "6h";
        volume."/" = {
          snapshot_dir = ".snapshots";
          subvolume."persist".snapshot_preserve = "48h 7d";
          subvolume."home".snapshot_preserve = "48h 7d 4w";
        };
      };
    };
  };

  environment.persistence."/persist" = {
    directories = [
      "/var/lib/systemd/timers"
      "/var/lib/bluetooth"
      "/var/lib/colord"
      "/etc/NetworkManager/system-connections"
      "/var/lib/NetworkManager"
    ];
  };

  fileSystems."/home".neededForBoot = true;

  documentation.dev.enable = true;

  environment.systemPackages = [nixBuildRemote];

  powerManagement.resumeCommands = setMicBoost;

  systemd.services =
    lib.genAttrs [
      "systemd-suspend"
      "systemd-hibernate"
      "systemd-hybrid-sleep"
      "systemd-suspend-then-hibernate"
    ] (_: {
      overrideStrategy = "asDropin";
      serviceConfig.ExecStartPre = lib.getExe lockBeforeSleep;
    })
    // {
      # Limit internal mic boost to prevent hardware clipping distortion on ALC285
      internal-mic-boost = {
        description = "Set internal microphone boost to prevent clipping";
        wantedBy = ["sound.target" "multi-user.target"];
        after = ["sound.target"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = setMicBoost;
        };
      };
    };

  i18n = {
    defaultLocale = "en_US.UTF-8";
    supportedLocales = ["en_US.UTF-8/UTF-8" "hu_HU.UTF-8/UTF-8"];
  };

  time.timeZone = "Europe/Budapest";

  system.stateVersion = "25.05";
}
