{
  config,
  lib,
  pkgs,
  ...
}:
with lib;

let
  cfg = config.my.controls.brightness;

  # Build notification command using the notifications module
  notifyBrightness = optionalString cfg.notifications (
    config.my.notifications.send {
      category = "brightness";
      summary = "\$brightness%";
      progress = "\$brightness";
    }
  );

  brightnessBackend = pkgs.brightnessctl;

  cmds = {
    set = "${brightnessBackend}/bin/brightnessctl set";
    get = "${brightnessBackend}/bin/brightnessctl get";
  };

  brightnessControl = pkgs.writeShellScriptBin "brightness-control" ''
    #!/usr/bin/env bash

    while getopts i:d:ms option
    do
        case "''${option}"
            in
            i) ${cmds.set} +''${OPTARG}%;;
            d) ${cmds.set} ''${OPTARG}%-;;
        esac
    done

    # Calculate percentage for brightnessctl (raw value / max * 100)
    current="$(${cmds.get})"
    max="$(${brightnessBackend}/bin/brightnessctl max)"
    brightness="$((current * 100 / max))"

    ${notifyBrightness}
  '';
in
{
  config = mkIf (config.my.controls.enable && cfg.enable) {
    home.packages = [
      brightnessControl
      brightnessBackend
    ];

    # Writes go through logind (no group or udev rule needed). The default
    # `adaptive` predictor learns from every change wluma didn't make, so the
    # idle dim pauses the service (window-manager module)
    services.wluma = mkIf cfg.auto.enable {
      enable = true;
      settings = {
        als.iio = {
          path = "/sys/bus/iio/devices";
          thresholds = {
            "0" = "night";
            "20" = "dark";
            "80" = "dim";
            "250" = "normal";
            "500" = "bright";
            "800" = "outdoors";
          };
        };
        output.backlight = [
          {
            name = cfg.auto.output;
            path = "/sys/class/backlight/${cfg.auto.backlight}";
            capturer = if cfg.auto.screenContent then "wayland" else "none";
          }
        ];
      }
      // optionalAttrs (cfg.auto.keyboard != null) {
        keyboard = [
          {
            name = "keyboard";
            path = "/sys/class/leds/${cfg.auto.keyboard}";
          }
        ];
      };
    };
  };
}
