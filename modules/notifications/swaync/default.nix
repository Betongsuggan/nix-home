{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.my.notifications;
  controls = config.my.controls;
  agents = config.my.agents;
  swaync = config.services.swaync.package;
  client = "${swaync}/bin/swaync-client";
  c = config.lib.stylix.colors;
  rgb = base: "${c."${base}-rgb-r"}, ${c."${base}-rgb-g"}, ${c."${base}-rgb-b"}";
  radius = config.my.theming.cornerRadius * 3;

  # swaync has no clock widget and labels are fixed text, so the panel runs
  # from a copy of the config in $XDG_RUNTIME_DIR whose clock and date labels
  # are filled in each time the panel opens (a config reload keeps the
  # notifications and an open panel)
  writeConfig = pkgs.writeShellScript "swaync-write-config" ''
    dir="$XDG_RUNTIME_DIR/swaync"
    ${pkgs.coreutils}/bin/mkdir -p "$dir"
    ${getExe pkgs.jq} \
      --arg time "$(${pkgs.coreutils}/bin/date +%H:%M)" \
      --arg date "$(${pkgs.coreutils}/bin/date '+%A %-d %B')" \
      --arg agents "${optionalString agents.enable "$(${getExe agents.package} summary 2>/dev/null)"}" \
      '.["widget-config"]["label#clock"].text = $time | .["widget-config"]["label#date"].text = $date
       | if .["widget-config"]["label#agents"] then .["widget-config"]["label#agents"].text = (if $agents == "" then "No agents running" else $agents end) else . end' \
      ${config.xdg.configFile."swaync/config.json".source} >"$dir/config.json.tmp"
    ${pkgs.coreutils}/bin/mv "$dir/config.json.tmp" "$dir/config.json"
  '';
  panel = pkgs.writeShellScriptBin "swaync-panel" ''
    # swaync-panel [toggle|open|close]
    case "''${1:-toggle}" in
      close) exec ${client} --skip-wait --close-panel ;;
      open) action=--open-panel ;;
      *) action=--toggle-panel ;;
    esac
    ${writeConfig}
    ${client} --skip-wait --reload-config >/dev/null
    exec ${client} --skip-wait "$action" >/dev/null
  '';

  # Quick actions close the panel first, so the menu they open gets focus.
  # swaync runs a command as `/bin/sh -c "<command>"` built with printf, so
  # a command must not contain double quotes
  run = cmd: "${client} --close-panel; ${cmd}";
  launcherAction =
    label: icon: menu:
    optional (config.my.launcher.enable && menu != null) {
      label = "${icon}\n${label}";
      command = run (menu { });
    };
  launcher = config.my.launcher;

  # The volume and backlight widgets are swaync's own (PulseAudio API and
  # logind): its generic `slider` reads a getter's output racily (the value
  # is blanked when the pipe's end-of-file is handled before the exit), and
  # came up at 0. The backlight slider is linear in the raw value, unlike
  # the brightness keys' perceptual curve
  hasVolume = controls.enable && controls.volume.enable;
  backlight =
    if controls.enable && controls.brightness.auto.enable then
      controls.brightness.auto.backlight
    else
      null;
in
{
  options.my.notifications.swaync = {
    settings = mkOption {
      type = types.attrs;
      default = { };
      description = "Additional SwayNotificationCenter configuration (merged with defaults)";
    };

    panel = mkOption {
      type = types.package;
      readOnly = true;
      internal = true;
      default = panel;
      description = "`swaync-panel [toggle|open|close]`: the panel with the clock filled in";
    };
  };

  config = mkIf (cfg.enable && cfg.backend == "swaync") {
    # Fonts from stylix; the colors go into the variables of swaync's own
    # stylesheet below (stylix's base.css only colors, without layout)
    stylix.targets.swaync = {
      enable = true;
      colors.enable = false;
    };

    home.packages = [ panel ];

    services.swaync = {
      enable = true;
      # Vim keys in the panel (j/k, g/G, x/d, o, q), and Tab, Space and the
      # arrows left to GTK, which swaync otherwise swallows (so focus could
      # never reach the buttons and sliders)
      package = pkgs.swaynotificationcenter.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./vim-keys.patch ];
      });
      settings = recursiveUpdate {
        positionX = "right";
        positionY = "top";
        layer = "overlay";
        control-center-layer = "overlay";
        layer-shell = true;
        layer-shell-cover-screen = true;
        cssPriority = "user";
        control-center-width = 420;
        control-center-margin-top = 10;
        control-center-margin-bottom = 10;
        control-center-margin-right = 10;
        notification-window-width = 360;
        notification-icon-size = 32;
        notification-body-image-height = 120;
        notification-body-image-width = 200;
        notification-grouping = true;
        relative-timestamps = true;
        # Esc closes; Up/Down move through the notifications, Delete
        # dismisses one, Shift+C clears all, D toggles do-not-disturb; Tab
        # moves through the buttons and sliders
        keyboard-shortcuts = true;
        # Seconds, per urgency (the category presets set their own)
        timeout-low = 10;
        timeout = 30;
        timeout-critical = 300;
        fit-to-screen = true;
        hide-on-clear = false;
        hide-on-action = true;
        text-empty = "All caught up";
        widgets = [
          "label#clock"
          "label#date"
        ]
        # "2 waiting · 3 working" (modules/agents)
        ++ optional agents.enable "label#agents"
        ++ [ "buttons-grid" ]
        ++ optional hasVolume "volume"
        ++ optional (backlight != null) "backlight"
        ++ [
          "dnd"
          "mpris"
          "title"
          "notifications"
        ];
        widget-config = optionalAttrs agents.enable {
          "label#agents" = {
            text = "";
            max-lines = 1;
          };
        }
        // {
          # Filled in by swaync-panel when the panel opens
          "label#clock" = {
            text = "--:--";
            max-lines = 1;
          };
          "label#date" = {
            text = "";
            max-lines = 1;
          };
          buttons-grid = {
            buttons-per-row = 4;
            actions =
              launcherAction "Wi-Fi" "󰖩" (launcher.wifi or null)
              ++ launcherAction "Bluetooth" "󰂯" (launcher.bluetooth or null)
              ++ launcherAction "Audio" "󰕾" (launcher.audioOutput or null)
              ++ launcherAction "Displays" "󰍹" (launcher.monitor or null)
              ++ launcherAction "Clipboard" "󰅌" (
                if launcher ? show then _: launcher.show { mode = "clipboard"; } else null
              )
              ++ [
                {
                  label = "󰹑\nScreenshot";
                  command = run "sleep 0.4; screenshot region";
                }
                {
                  label = "󰌾\nLock";
                  command = run "loginctl lock-session";
                }
                {
                  label = "󰐥\nPower";
                  command = run "power-control menu";
                }
              ];
          };
          volume = {
            label = "󰕾";
            show-per-app = false;
          };
          backlight = {
            label = "󰃠";
            device = backlight;
            subsystem = "backlight";
            min = 1;
          };
          dnd.text = "Do not disturb";
          mpris = {
            image-size = 72;
            blur = true;
          };
          title = {
            text = "Notifications";
            clear-all-button = true;
            button-text = "Clear all";
          };
        };
        # Discord shows its own badge: no popup, but kept in the panel
        # (dunst's skip_display)
        notification-visibility.discord = {
          app-name = "^[Dd]iscord$";
          state = "muted";
        };
      } cfg.swaync.settings;

      # swaync loads its own stylesheet (the layout) first; this sets its
      # variables from the base16 scheme, then the look: frosted cards (Hyprland
      # blurs behind them when on AC), an accent edge per urgency, large touch
      # targets and a visible keyboard focus
      style = ''
        :root {
          --cc-bg: rgba(${rgb "base00"}, 0.97);
          --noti-border-color: rgba(${rgb "base03"}, 0.55);
          --noti-bg: ${rgb "base01"};
          --noti-bg-alpha: 0.95;
          --noti-bg-darker: #${c.base00};
          --noti-bg-hover: #${c.base02};
          --noti-bg-focus: rgba(${rgb "base02"}, 0.9);
          --noti-close-bg: rgba(${rgb "base05"}, 0.08);
          --noti-close-bg-hover: rgba(${rgb "base08"}, 0.35);
          --noti-bg-alt: rgba(${rgb "base02"}, 0.6);
          --text-color: #${c.base05};
          --text-color-disabled: #${c.base03};
          --bg-selected: #${c.base0D};
          --border-radius: ${toString radius}px;
          --notification-icon-size: 32px;
          --font-size-summary: 0.95rem;
          --font-size-body: 0.88rem;
          --mpris-button-hover: rgba(${rgb "base05"}, 0.15);
        }

        /* Popups: off the screen edge, one card each, urgency on the left edge */
        .floating-notifications .notification-row {
          padding: 4px 6px 0 0;
        }
        .notification-row .notification-background .notification {
          border: 1px solid var(--noti-border-color);
          border-left: 4px solid #${c.base0D};
          padding: 2px;
        }
        .notification-row .notification-background .notification.low {
          border-left-color: #${c.base03};
        }
        .notification-row .notification-background .notification.critical {
          border-left-color: #${c.base08};
          background: rgba(${rgb "base08"}, 0.18);
        }
        .notification-row .notification-background .notification .notification-default-action .notification-content {
          padding: 6px 10px;
        }
        .notification-row .notification-background .notification .notification-default-action .notification-content .text-box .summary {
          font-weight: 700;
        }
        .notification-row .notification-background .notification .notification-default-action .notification-content .text-box .time {
          color: #${c.base04};
          font-weight: 400;
        }
        .notification-row .notification-background .notification .notification-default-action .notification-content progressbar progress {
          background: #${c.base0D};
        }

        /* Panel */
        /* Set directly: the --cc-bg variable does not reach it */
        .control-center {
          background: rgba(${rgb "base00"}, 0.97);
          border: 1px solid rgba(${rgb "base0D"}, 0.45);
          padding: 6px 4px;
        }
        .widget-dnd {
          padding: 4px 12px;
        }
        .widget-dnd switch:checked {
          background: #${c.base0D};
        }
        .widget-label#clock > label,
        .widget-label.clock > label {
          font-size: 3.2rem;
          font-weight: 300;
          margin: 4px 8px 0;
        }
        .widget-label#date > label,
        .widget-label.date > label {
          font-size: 1.05rem;
          color: #${c.base04};
          margin: 0 8px 4px;
        }
        .widget-label#agents > label,
        .widget-label.agents > label {
          font-size: 0.95rem;
          color: #${c.base09};
          margin: 0 8px 4px;
        }
        .widget-buttons-grid {
          padding: 4px;
        }
        .widget-buttons-grid flowboxchild > button {
          min-height: 64px;
          min-width: 82px;
          padding: 6px 4px;
          background: var(--noti-bg-alt);
          color: var(--text-color);
          border: 1px solid transparent;
        }
        .widget-buttons-grid flowboxchild > button,
        .widget-buttons-grid flowboxchild > button label {
          font-size: 0.9rem;
          font-weight: 500;
        }
        .widget-buttons-grid flowboxchild > button:hover {
          background: var(--noti-bg-hover);
        }
        .widget-buttons-grid flowboxchild > button.toggle:checked {
          background: #${c.base0D};
          color: #${c.base00};
        }
        .widget-volume,
        .widget-backlight {
          padding: 4px 12px;
        }
        .widget-volume label,
        .widget-backlight label {
          font-size: 1.4rem;
          min-width: 32px;
        }
        .widget-volume scale trough,
        .widget-backlight scale trough {
          min-height: 10px;
          border-radius: 999px;
          background: rgba(${rgb "base05"}, 0.12);
        }
        .widget-volume scale highlight,
        .widget-backlight scale highlight {
          border-radius: 999px;
          background: #${c.base0D};
        }
        .widget-volume scale slider,
        .widget-backlight scale slider {
          min-width: 22px;
          min-height: 22px;
          background: #${c.base05};
          border-radius: 999px;
        }
        .widget-title > label {
          font-size: 1.1rem;
          font-weight: 700;
        }
        .widget-title > button {
          padding: 6px 14px;
          background: var(--noti-bg-alt);
          color: var(--text-color);
        }
        .widget-title > button:hover {
          background: rgba(${rgb "base08"}, 0.35);
        }
        .close-button {
          min-width: 28px;
          min-height: 28px;
        }

        /* Keyboard focus, always visible */
        button:focus-visible,
        scale:focus-visible,
        .notification-row:focus,
        .notification-row:focus-visible {
          outline: 2px solid #${c.base0D};
          outline-offset: 1px;
        }
      '';
    };

    # The panel reads the runtime copy of the config (see writeConfig)
    systemd.user.services.swaync.Service = {
      ExecStartPre = "${writeConfig}";
      ExecStart = mkForce "${swaync}/bin/swaync --config %t/swaync/config.json";
    };
  };
}
