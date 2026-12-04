{
  config,
  lib,
  pkgs,
  ...
}:
with lib;

{
  imports = [
    ./brightness
    ./volume
    ./media-player
    ./power
    ./utils
  ];

  options.my.controls = {
    enable = mkEnableOption "Enable system controls";

    windowManager = mkOption {
      description = "Window manager type for controls integration";
      type = types.enum [
        "hyprland"
        "i3"
        "niri"
        "sway"
        "generic"
      ];
      default = if config.my.window-manager.enable then config.my.window-manager.backend else "generic";
      defaultText = literalExpression "my.window-manager.backend, or \"generic\" without one";
    };

    brightness = {
      enable = mkOption {
        description = "Enable brightness controls";
        type = types.bool;
        default = true;
      };

      backend = mkOption {
        description = "Brightness control backend";
        # `light` was removed in nixpkgs 26.05 (unmaintained upstream);
        # brightnessctl is the maintained replacement.
        type = types.enum [ "brightnessctl" ];
        default = "brightnessctl";
      };

      notifications = mkOption {
        description = "Enable brightness change notifications";
        type = types.bool;
        default = true;
      };

      # wluma: brightness from an ambient light sensor, learnt from the
      # manual adjustments made in each light condition
      auto = {
        enable = mkEnableOption "automatic brightness from the ambient light sensor (wluma)";
        output = mkOption {
          description = "Compositor output name of the built-in panel";
          type = types.str;
          default = "eDP-1";
        };
        backlight = mkOption {
          description = "Backlight device under /sys/class/backlight";
          type = types.str;
          example = "intel_backlight";
        };
        keyboard = mkOption {
          description = "Keyboard backlight LED under /sys/class/leds, also driven by the light level; null leaves it alone";
          type = types.nullOr types.str;
          default = null;
          example = "chromeos::kbd_backlight";
        };
        screenContent = mkEnableOption ''
          adjusting for what is on screen as well (wluma's Wayland capturer:
          a dark page gets a brighter backlight). Captures frames all the
          time, so it costs GPU and battery
        '';
      };
    };

    volume = {
      enable = mkOption {
        description = "Enable volume controls";
        type = types.bool;
        default = true;
      };

      backend = mkOption {
        description = "Volume control backend";
        type = types.enum [
          "pamixer"
          "pactl"
        ];
        default = "pamixer";
      };

      notifications = mkOption {
        description = "Enable volume change notifications";
        type = types.bool;
        default = true;
      };
    };

    mediaPlayer = {
      enable = mkOption {
        description = "Enable media player controls";
        type = types.bool;
        default = true;
      };

      notifications = mkOption {
        description = "Enable media player notifications";
        type = types.bool;
        default = true;
      };
    };

    power = {
      enable = mkOption {
        description = "Enable power management controls";
        type = types.bool;
        default = true;
      };

      confirmActions = mkOption {
        description = "Require confirmation for destructive power actions";
        type = types.bool;
        default = true;
      };

      notifications = mkOption {
        description = "Enable power action notifications";
        type = types.bool;
        default = true;
      };
    };

    utils = {
      enable = mkOption {
        description = "Enable utility notifications (time, battery, system info)";
        type = types.bool;
        default = true;
      };

      time = mkOption {
        description = "Enable time notifications";
        type = types.bool;
        default = true;
      };

      battery = mkOption {
        description = "Enable battery notifications";
        type = types.bool;
        default = true;
      };

      system = mkOption {
        description = "Enable system resource notifications";
        type = types.bool;
        default = true;
      };

      workspaces = mkOption {
        description = "Enable workspace notifications";
        type = types.bool;
        default = true;
      };

      autoScreenRotation = mkOption {
        description = "Rotate the built-in panel (my.window-manager.touchOutput, default eDP-1) with the accelerometer while in tablet mode; Hyprland and niri. Adds the user to the `input` group (to read the tablet-mode switch).";
        type = types.bool;
        default = false;
      };
    };
  };

  config = mkIf config.my.controls.enable {
    # Auto-enable notifications when controls are enabled
    my.notifications.enable = mkDefault true;

    # Provide access to individual control modules through config.my.controls
    home.packages = with pkgs; [
      # Common dependencies for all controls
      coreutils
      gnugrep
      gnused
      gawk
      which
      procps
    ];
  };
}
