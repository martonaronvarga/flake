{pkgs, ...}: let
  pythonValidity = pkgs.callPackage ../../packages/python-validity.nix {};
  openFprintd = pkgs.open-fprintd.overrideAttrs (old: {
    patches =
      (old.patches or [])
      ++ [
        ../../packages/open-fprintd-trust.patch
        ../../packages/open-fprintd-disconnect.patch
      ];
  });
  # Install only the client binaries. The upstream daemon ships a competing
  # D-Bus activation file even when its systemd unit is disabled.
  fingerprintClients = pkgs.buildEnv {
    name = "fprintd-clients";
    paths = [pkgs.fprintd];
    pathsToLink = ["/bin"];
  };
  resetReader = pkgs.writeShellScript "reset-validity-reader" ''
    ${pkgs.coreutils}/bin/timeout 5s ${pkgs.usbutils}/bin/usbreset 06cb:009a
  '';
  recoverReader = pkgs.writeShellScript "recover-validity-reader" ''
    case "$SERVICE_RESULT" in
      exit-code|timeout) exec ${resetReader} ;;
    esac
  '';
  resumeReader = pkgs.writeShellScript "resume-validity-reader" ''
    ${resetReader} || echo "Fingerprint USB reset failed; trying to start the driver anyway" >&2
    ${pkgs.systemd}/bin/systemctl reset-failed python-validity.service
    exec ${pkgs.systemd}/bin/systemctl --no-block start python-validity.service
  '';
in {
  environment = {
    etc."python-validity/dbus-service.yaml".text = ''
      user_to_sid: {}
    '';
    systemPackages = [
      fingerprintClients
      pythonValidity
    ];
  };

  services.dbus.packages = [
    openFprintd
    pythonValidity
  ];

  systemd = {
    packages = [openFprintd];
    services = {
      # The sensor loses its TLS session during sleep while the driver can
      # remain alive. Close the USB connection before sleep and reinitialize
      # it after wake instead of leaving a healthy-looking stale daemon.
      python-validity-sleep = {
        description = "Reconnect the fingerprint sensor across sleep";
        wantedBy = ["sleep.target"];
        before = ["sleep.target"];
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.systemd}/bin/systemctl stop python-validity.service";
          ExecStop = resumeReader.outPath;
          TimeoutSec = 30;
        };
      };
      python-validity = {
        description = "Validity fingerprint sensor driver";
        wantedBy = ["multi-user.target"];
        wants = ["open-fprintd.service"];
        after = ["open-fprintd.service"];
        unitConfig = {
          StartLimitBurst = 3;
          StartLimitIntervalSec = 180;
        };
        serviceConfig = {
          Type = "notify";
          # The driver can exit successfully after the sensor disconnects. It
          # still needs to come back, independently of its exit status.
          Restart = "always";
          RestartSec = 5;
          TimeoutStartSec = 30;
          TimeoutStopSec = 10;
          RuntimeDirectory = "python-validity";
          RuntimeDirectoryMode = "0700";
          # Retain sensor calibration between restarts and sleep cycles.
          RuntimeDirectoryPreserve = "yes";
          ExecStartPre = "${pkgs.coreutils}/bin/install -m 0400 ${pythonValidity}/share/python-validity/6_07f_lenovo_mis_qm.xpfwext /run/python-validity/6_07f_lenovo_mis_qm.xpfwext";
          ExecStart = "${pythonValidity}/lib/python-validity/dbus-service";
          ExecStopPost = recoverReader.outPath;
        };
      };
    };
  };

  security.pam.services = {
    login.fprintAuth = false;
    "polkit-1".fprintAuth = false;
  };
}
