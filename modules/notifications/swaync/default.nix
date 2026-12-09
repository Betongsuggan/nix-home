{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.my.notifications;

in
{
  options.my.notifications.swaync = {
    settings = mkOption {
      type = types.attrs;
      default = { };
      description = "Additional SwayNotificationCenter configuration (merged with defaults)";
    };
  };

  config = mkIf (cfg.enable && cfg.backend == "swaync") {
    # Colors and font from stylix; the shape (rounding, translucency for the
    # compositor's blur) is added below
    stylix.targets.swaync.enable = true;

    services.swaync = {
      enable = true;
      settings = recursiveUpdate {
        positionX = "right";
        positionY = "top";
        layer = "overlay";
        control-center-layer = "overlay";
        layer-shell = true;
        cssPriority = "user";
        control-center-margin-top = 10;
        control-center-margin-bottom = 10;
        control-center-margin-right = 10;
        notification-window-width = 400;
        notification-icon-size = 48;
        notification-body-image-height = 120;
        notification-body-image-width = 200;
        # Seconds, per urgency (the category presets set their own)
        timeout-low = 10;
        timeout = 30;
        timeout-critical = 300;
        fit-to-screen = true;
        hide-on-clear = true;
        hide-on-action = true;
        widgets = [
          "title"
          "dnd"
          "mpris"
          "notifications"
        ];
        widget-config = {
          title = {
            text = "Notifications";
            clear-all-button = true;
            button-text = "Clear";
          };
          dnd.text = "Do not disturb";
          mpris = {
            image-size = 64;
            image-radius = config.my.theming.cornerRadius;
          };
        };
        # Discord shows its own badge: no popup, but kept in the panel
        # (dunst's skip_display)
        notification-visibility.discord = {
          app-name = "^[Dd]iscord$";
          state = "muted";
        };
      } cfg.swaync.settings;

      style =
        let
          radius = "${toString config.my.theming.cornerRadius}px";
        in
        ''
          .notification,
          .notification-background,
          .control-center,
          .widget-mpris .widget-mpris-player {
            border-radius: ${radius};
          }
          .notification {
            border: 2px solid alpha(@base0D, 0.6);
          }
          .control-center {
            background: alpha(@base00, 0.85);
            border: 2px solid @base0D;
          }
          .control-center .notification-row .notification-background {
            background: alpha(@base01, 0.9);
          }
        '';
    };
  };
}
