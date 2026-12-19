{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  font_family = "Terminess Nerd Font";
in {
  systemd.user.services.hyprlock-session = {
    Unit = {
      Description = "Lock the Wayland session";
      PartOf = ["graphical-session.target"];
      Requisite = ["graphical-session.target"];
      ConditionEnvironment = "WAYLAND_DISPLAY";
    };
    Service = {
      Type = "notify";
      ExecStart = lib.getExe config.programs.hyprlock.package;
      TimeoutStartSec = 10;
    };
  };

  programs.hyprlock = {
    enable = true;

    package = inputs.hyprlock.packages.${pkgs.stdenv.hostPlatform.system}.hyprlock.overrideAttrs (old: {
      patches =
        (old.patches or [])
        ++ [
          ../../../../packages/hyprlock-session-ready.patch
          ../../../../packages/hyprlock-fingerprint-recovery.patch
        ];
    });

    settings = {
      general = {
        hide_cursor = true;
      };

      auth = {
        "fingerprint:enabled" = true;
      };

      background = [
        {
          monitor = "";
          path = "color";
          color = "rgba(0, 0, 0, 0.95)";
          blur_passes = 4;
          blur_size = 12;
          noise = 0.0117;
          contrast = 0.8916;
          brightness = 0.8125;
          vibrancy = 0.1696;
          vibrancy_darkness = "0.0";
        }
      ];

      input-field = [
        {
          monitor = "";

          size = "300, 50";

          outline_thickness = 3;

          outer_color = "rgba(25, 25, 25, 1)";
          inner_color = "rgba(0, 0, 0, .8)";
          font_color = "rgba(255, 255, 255, .8)";

          fade_on_empty = false;
          placeholder_text = ''Password...'';

          dots_size = 0.25;
          dots_spacing = 0.2;
          dots_center = true;
          position = "0, -250";

          halign = "center";
          valign = "center";
        }
      ];

      label = [
        {
          monitor = "";
          text = "cmd[update:1000] date +'%H:%M'";
          inherit font_family;
          font_size = 50;
          color = "rgba(255, 255, 255, .3)";

          position = "0, 250";

          valign = "center";
          halign = "center";
        }
        {
          monitor = "";
          text = "cmd[update:3600000] date +'%a %b %d'";
          inherit font_family;
          font_size = 20;
          color = "rgba(255, 255, 255, 0.6)";

          position = "0, 150";

          valign = "center";
          halign = "center";
        }
        {
          text = "cmd[update:30000] cat /sys/class/power_supply/BAT0/capacity";
          position = "0, -350";
        }
      ];
    };
  };
}
