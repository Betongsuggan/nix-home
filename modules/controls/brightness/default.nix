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

  # Percentages on brightnessctl's exponential curve (raw = max * (pct/100)^4),
  # close to how bright it looks: the steps are fine at the low end (perceived
  # 10 % is 0.01 % of the raw range) instead of linear 10 % being the dimmest
  # lit step. brightnessctl never goes below raw 1, so 0 % is not "off"
  brightnessctl = "${brightnessBackend}/bin/brightnessctl --class=backlight --exponent=4";

  brightnessControl = pkgs.writeShellScriptBin "brightness-control" ''
    #!/usr/bin/env bash

    while getopts i:d:ms option
    do
        case "''${option}"
            in
            i) ${brightnessctl} set +''${OPTARG}%;;
            d) ${brightnessctl} set ''${OPTARG}%-;;
        esac
    done

    # Percentage on the same curve (machine-readable info, 4th field)
    brightness="$(${brightnessctl} --machine-readable info 2>/dev/null | cut -d, -f4)"
    brightness="''${brightness%\%}"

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
