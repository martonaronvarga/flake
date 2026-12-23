{pkgs, ...}: let
  root = "/persist/cache/usu";
  env = {
    XDG_CACHE_HOME = "${root}/xdg";
    ZIG_GLOBAL_CACHE_DIR = "${root}/zig";
    npm_config_cache = "${root}/npm";
    PIP_CACHE_DIR = "${root}/python/pip";
    UV_CACHE_DIR = "${root}/python/uv";
    GOCACHE = "${root}/go/build";
    GOMODCACHE = "${root}/go/pkg/mod";
    CCACHE_DIR = "${root}/ccache";
    HF_HOME = "/persist/home/usu/.local/share/huggingface";
    HF_XET_CACHE = "${root}/models/xet";
    HF_HUB_CACHE = "${root}/models/hub";
    HF_DATASETS_CACHE = "${root}/models/datasets";
    ALKAT_BUILD_CACHE = "${root}/cargo/bench";
  };
  cleaner = pkgs.writeShellApplication {
    name = "shade-cache-clean";
    runtimeInputs = [pkgs.uv pkgs.nodejs];
    text = ''
      exec ${pkgs.python3}/bin/python3 -I -B ${./cache-clean.py} "$@"
    '';
  };
in {
  environment.systemPackages = [cleaner];

  home-manager.users.usu = {lib, ...}: {
    xdg.cacheHome = env.XDG_CACHE_HOME;
    home = {
      sessionVariables = builtins.removeAttrs env ["XDG_CACHE_HOME"];
      file.".cargo/config.toml".text = ''
        [build]
        build-dir = "${root}/cargo/build/{workspace-path-hash}"
      '';
      activation.shadeCache = lib.hm.dag.entryAfter ["writeBoundary"] ''
        run mkdir -p "$HOME/.cargo" "${root}/cargo/registry" "${root}/cargo/bench" "${root}/xdg"
        # Conflicts fail visibly. Never replace a populated directory.
        link_cache() {
          if [ "$(readlink "$2" || true)" != "$1" ]; then
            run ln -sT "$1" "$2"
          fi
        }
        link_cache "${root}/cargo/registry" "$HOME/.cargo/registry"
        link_cache /persist/home/usu/.cache/aerc "${root}/xdg/aerc"
      '';
    };
  };
  systemd = {
    slices.maintenance = {
      description = "Shared laptop budget for backup and cache maintenance";
      sliceConfig = {
        CPUWeight = 1;
        IOWeight = 1;
        CPUQuota = "25%";
        IOReadIOPSMax = "/dev/nvme0n1 120";
        IOReadBandwidthMax = "/dev/nvme0n1 6M";
        IOWriteBandwidthMax = "/dev/nvme0n1 2M";
        MemoryHigh = "1G";
      };
    };
    services = {
      # Nested subvolume, visible with /persist itself. Never populate a plain
      # directory left behind by a snapshot restore.
      shade-cache-setup = {
        description = "Verify Shade's cache subvolume";
        wantedBy = ["multi-user.target"];
        before = ["user@1000.service"];
        unitConfig.RequiresMountsFor = "/persist";
        path = [pkgs.btrfs-progs pkgs.coreutils pkgs.util-linux];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          mountpoint -q /persist
          test ! -L /persist/cache
          if ! btrfs subvolume show /persist/cache >/dev/null 2>&1; then
            # A restored parent can contain an empty stub. Reject any contents.
            if [ -e /persist/cache ]; then rmdir /persist/cache; fi
            btrfs subvolume create /persist/cache
          fi
          btrfs subvolume show /persist/cache >/dev/null
          test "$(stat -c %d /persist)" != "$(stat -c %d /persist/cache)"
          test ! -L ${root}
          install -d -m0700 -o usu -g users ${root}
        '';
      };
      home-manager-usu = {
        requires = ["shade-cache-setup.service"];
        after = ["shade-cache-setup.service"];
      };

      shade-cache-clean = {
        description = "Trim inactive build and download caches";
        requires = ["shade-cache-setup.service"];
        after = ["shade-cache-setup.service"];
        unitConfig.ConditionACPower = true;
        serviceConfig = {
          Type = "oneshot";
          User = "usu";
          ExecStart = "${cleaner}/bin/shade-cache-clean --scheduled";
          Nice = 19;
          CPUSchedulingPolicy = "idle";
          IOSchedulingClass = "idle";
          Slice = "maintenance.slice";
          CPUQuota = "15%";
          ProtectSystem = "strict";
          ReadWritePaths = [root];
          NoNewPrivileges = true;
          TimeoutStartSec = "3h";
        };
      };
    };
    timers.shade-cache-clean = {
      wantedBy = ["timers.target"];
      timerConfig = {
        # Cheap eligibility checks also catch missed runs after battery use.
        OnCalendar = "*-*-* 00/6:15:00";
        RandomizedDelaySec = "45m";
        Persistent = true;
      };
    };
  };
}
