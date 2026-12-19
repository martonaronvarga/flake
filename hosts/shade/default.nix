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
  gloamStateSnapshot = pkgs.writeShellApplication {
    name = "gloam-state-snapshot";
    runtimeInputs = with pkgs; [coreutils jq openssh util-linux];
    text = ''
      set -euo pipefail
      destination=/persist/state/opentofu/gloam/capacity-mirror
      install -d -m 0700 "$destination"
      exec 9>"$destination/.pull.lock"
      flock --exclusive --timeout 1200 9
      staging="$(mktemp -d "$destination/.pull.XXXXXX")"
      remote=ubuntu@${network.gloam.wireguard.address}
      ssh_args=(-F /dev/null -i /persist/home/usu/.ssh/id_ed25519)
      trap 'rm -rf "$staging"' EXIT
      remote_state="$(ssh "''${ssh_args[@]}" "$remote" \
        'for candidate in \
           /var/lib/gloam-a1-retry/terraform.tfstate \
           /opt/gloam/oci-edge/terraform.tfstate; do
           if sudo test -f "$candidate"; then
             printf %s "$candidate"
             break
           fi
         done')"
      if [ -z "$remote_state" ]; then
        echo "No OpenTofu state is present on Ubuntu Gloam; preserving the existing mirror."
        exit 0
      fi
      # shellcheck disable=SC2029
      ssh "''${ssh_args[@]}" "$remote" "sudo flock --exclusive --timeout 1200 /var/lib/gloam-a1-retry/operation.lock cat '$remote_state'" \
        > "$staging/terraform.tfstate"
      jq -se 'length == 1 and (.[0] | type == "object"
        and (.lineage | type == "string" and length > 0)
        and (.serial | type == "number" and . >= 0 and . == floor)
        and (.resources | type == "array"))' "$staging/terraform.tfstate" >/dev/null
      previous="$destination/current/terraform.tfstate"
      if [ ! -e "$previous" ]; then
        previous="$destination/current.old/terraform.tfstate"
      fi
      if [ -f "$previous" ] && ! jq -e --slurpfile previous "$previous" '
        ($previous | length == 1) and
        (.lineage == $previous[0].lineage) and
        ($previous[0].serial | type == "number") and
        (.serial >= $previous[0].serial)
      ' "$staging/terraform.tfstate" >/dev/null; then
        echo "Refusing to replace the Gloam mirror with an older state or a different lineage" >&2
        exit 1
      fi
      (cd "$staging" && sha256sum terraform.tfstate > SHA256SUMS)
      jq -r '"serial=\(.serial) lineage=\(.lineage)"' \
        "$staging/terraform.tfstate" > "$staging/metadata"
      chmod 0600 "$staging"/*
      if [ ! -d "$destination/current" ] && [ -d "$destination/current.old" ]; then
        mv "$destination/current.old" "$destination/current"
      fi
      rm -rf "$destination/current.old"
      [ ! -d "$destination/current" ] ||
        mv "$destination/current" "$destination/current.old"
      mv "$staging" "$destination/current"
      trap - EXIT
      rm -rf "$destination/current.old"
    '';
  };
  nixBuildRemote = pkgs.writeShellApplication {
    name = "nix-build-remote";
    runtimeInputs = [pkgs.nix];
    text = ''
      set -euo pipefail
      if [ "$#" -eq 0 ]; then
        set -- .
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
  ];

  users.mutableUsers = false;
  users.users.usu = {
    isNormalUser = true;
    hashedPasswordFile = config.age.secrets.usu-password-hash.path;
    shell = pkgs.zsh;
    extraGroups = ["wheel" "networkmanager" "video" "audio" "input" "tty"];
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

    agenix = {
      identityPaths = ["/persist/home/usu/.ssh/id_ed25519"];
      secrets = {
        usu = {
          file = ../../secrets/usu.age;
          owner = "usu";
          mode = "600";
        };
        usu-password-hash.file = ../../secrets/usu_password_hash.age;
        aerc-client-id = {
          file = ../../secrets/aerc_client_id.age;
          owner = "usu";
          path = "/run/agenix/aerc-client-id";
        };
        aerc-client-secret = {
          file = ../../secrets/aerc_client_secret.age;
          owner = "usu";
          path = "/run/agenix/aerc-client-secret";
        };
        ttk-mail-password = {
          file = ../../secrets/ttk_mail_password.age;
          owner = "usu";
          mode = "0400";
          path = "/run/agenix/ttk-mail-password";
        };
        oci-config = {
          file = ../../secrets/oci_config.age;
          owner = "usu";
          mode = "0400";
          path = "/run/agenix/oci-config";
        };
        oci-private-key = {
          file = ../../secrets/oci_private_key.age;
          owner = "usu";
          mode = "0400";
          path = "/run/agenix/oci-private-key";
        };
        restic-shade-password = {
          file = ../../secrets/restic_shade_password.age;
          owner = "usu";
          mode = "0400";
          path = "/run/agenix/restic-shade-password";
        };
        shade-dusk-restic-key = lib.mkIf inventory.backups.dedicatedShadeSftp {
          file = ../../secrets/shade_dusk_restic_key.age;
          owner = "usu";
          mode = "0400";
          path = "/run/agenix/shade-dusk-restic-key";
        };
        shade-wg-private-key = {
          file = ../../secrets/shade_wg_private_key.age;
          owner = "root";
          mode = "0400";
          path = "/run/agenix/shade-wg-private-key";
        };
        shade-dusk-builder-key = {
          file = ../../secrets/shade_dusk_builder_key.age;
          owner = "root";
          mode = "0400";
          path = "/run/agenix/shade-dusk-builder-key";
        };
        radicle-user-passphrase = {
          file = ../../secrets/radicle_user_passphrase.age;
          owner = "usu";
          mode = "0400";
          path = "/run/agenix/radicle-user-passphrase";
        };
      };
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
    firewall.interfaces.${network.wireguard.interface}.allowedTCPPorts = [
      network.shade.ports.radicleNode
    ];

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
      "/var/lib/bluetooth"
      "/var/lib/colord"
      "/etc/NetworkManager/system-connections"
      "/var/lib/NetworkManager"
    ];
  };

  fileSystems."/home".neededForBoot = true;

  documentation.dev.enable = true;

  environment.systemPackages = [gloamStateSnapshot nixBuildRemote];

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
    // lib.mapAttrs' (name: _:
      lib.nameValuePair "restic-backups-${name}" {
        wants = ["shade-backup-drain.service"] ++ lib.optional (name == "shade-to-dusk") "gloam-capacity-state-snapshot.service";
        after = ["shade-backup-drain.service"];
      }) (lib.filterAttrs (_: job: job.enable) config.local.backups.resticSftp.jobs)
    // {
      # Snapshot deletion continues in the kernel after btrbk exits on resume.
      shade-backup-drain = {
        description = "Wait for pending Btrfs snapshot deletions before Restic";
        after = ["btrbk-snapshot.service"];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "-${pkgs.coreutils}/bin/timeout 15m ${pkgs.btrfs-progs}/bin/btrfs subvolume sync /persist";
          TimeoutStartSec = "16min";
        };
      };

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

      gloam-capacity-state-snapshot = {
        description = "Pull a consistent gloam capacity-state mirror";
        before = ["restic-backups-shade-to-dusk.service"];
        serviceConfig = {
          Type = "oneshot";
          User = "usu";
          ExecStart = "${gloamStateSnapshot}/bin/gloam-state-snapshot";
          TimeoutStartSec = "25min";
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
