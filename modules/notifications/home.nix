{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.my.notifications;

  # Category presets: one visual identity per kind of notification.
  # Senders pick a category and supply the text; any field can still be
  # overridden per call (e.g. urgency for battery-critical).
  categories = {
    volume = {
      appName = "Volume";
      icon = "audio-volume-high";
      urgency = "low";
      replaceTag = "volume";
      timeout = 2000;
    };
    brightness = {
      appName = "Brightness";
      icon = "display-brightness";
      urgency = "low";
      replaceTag = "brightness";
      timeout = 2000;
    };
    media = {
      appName = "Media";
      icon = "multimedia-player";
      urgency = "low";
      replaceTag = "media";
      timeout = 5000;
    };
    battery = {
      appName = "Battery";
      icon = "battery";
      urgency = "low";
      replaceTag = "battery";
    };
    network = {
      appName = "Network";
      icon = "network-wireless";
      urgency = "low";
      replaceTag = "network";
    };
    power = {
      appName = "Power";
      icon = "system-shutdown";
      urgency = "normal";
      replaceTag = "power";
      timeout = 2000;
    };
    system = {
      appName = "System";
      icon = "utilities-system-monitor";
      urgency = "low";
      replaceTag = "system";
    };
    workspace = {
      appName = "Workspaces";
      icon = "virtual-desktops";
      urgency = "low";
      replaceTag = "workspace";
      timeout = 3000;
    };
    time = {
      appName = "Time";
      icon = "clock";
      urgency = "low";
      replaceTag = "time";
      timeout = 5000;
    };
    recording = {
      appName = "Recording";
      icon = "media-record";
      urgency = "normal";
      replaceTag = "recording";
      timeout = 3000;
    };
    # One card per agent session (modules/agents closes and re-sends them)
    agents = {
      appName = "Agents";
      icon = "utilities-terminal";
      urgency = "normal";
    };
    # Answers and notices from the `ai` command (modules/ai)
    ai = {
      appName = "AI";
      icon = "dialog-information";
      urgency = "low";
      timeout = 6000;
    };
  };

  # Helper to build dunst command
  buildDunstifyCmd =
    {
      urgency ? "normal",
      icon ? null,
      appName ? null,
      summary,
      body ? "",
      hints ? { },
      timeout ? null,
      replaceTag ? null,
      progress ? null,
      actions ? { },
      printId ? false,
    }:
    let
      urgencyFlag = "-u ${urgency}";
      iconFlag = optionalString (icon != null) "-i ${icon}";
      appNameFlag = optionalString (appName != null) "-a \"${appName}\"";
      timeoutFlag = optionalString (timeout != null) "-t ${toString timeout}";
      actionFlags = concatStringsSep " " (
        optional printId "-p" ++ mapAttrsToList (key: label: "-A \"${key},${label}\"") actions
      );

      # Build hint flags: -h key:value
      hintFlags = concatStringsSep " " (mapAttrsToList (k: v: "-h ${k}:${toString v}") hints);

      # Stack tag for replacing notifications
      stackTagFlag = optionalString (replaceTag != null) "-h string:x-dunst-stack-tag:${replaceTag}";

      # Progress bar value (rendered as a bar by dunst)
      progressFlag = optionalString (progress != null) "-h int:value:${toString progress}";

      summaryArg = "\"${summary}\"";
      bodyArg = optionalString (body != "") "\"${body}\"";

    in
    "${pkgs.dunst}/bin/dunstify ${urgencyFlag} ${iconFlag} ${appNameFlag} ${timeoutFlag}${optionalString (actionFlags != "") " ${actionFlags}"} ${hintFlags} ${stackTagFlag} ${progressFlag} ${summaryArg} ${bodyArg}";

  # Helper to build mako/notify-send command
  buildNotifySendCmd =
    {
      urgency ? "normal",
      icon ? null,
      appName ? null,
      summary,
      body ? "",
      timeout ? null,
      hints ? { },
      replaceTag ? null, # notify-send doesn't support this natively
      progress ? null,
      actions ? { },
      printId ? false,
    }:
    let
      urgencyFlag = "-u ${urgency}";
      iconFlag = optionalString (icon != null) "-i ${icon}";
      appNameFlag = optionalString (appName != null) "-a \"${appName}\"";
      timeoutFlag = optionalString (timeout != null) "-t ${toString timeout}";
      # With actions the command blocks until the notification is closed and
      # prints the chosen key (after the id, with printId)
      actionFlags = concatStringsSep " " (
        optional printId "-p" ++ mapAttrsToList (key: label: "-A \"${key}=${label}\"") actions
      );

      hintFlags = concatStringsSep " " (mapAttrsToList (k: v: "-h ${k}:${toString v}") hints);

      progressFlag = optionalString (progress != null) "-h int:value:${toString progress}";

      summaryArg = "\"${summary}\"";
      bodyArg = optionalString (body != "") "\"${body}\"";

    in
    "${pkgs.libnotify}/bin/notify-send ${urgencyFlag} ${iconFlag} ${appNameFlag} ${timeoutFlag}${optionalString (actionFlags != "") " ${actionFlags}"} ${hintFlags} ${progressFlag} ${summaryArg} ${bodyArg}";

  # swaync replaces a notification carrying the same synchronous hint
  buildSwayncCmd =
    args:
    buildNotifySendCmd (
      args
      // {
        hints =
          (args.hints or { })
          // optionalAttrs (args.replaceTag or null != null) {
            "string:x-canonical-private-synchronous" = args.replaceTag;
          };
      }
    );

  # Transient OSD for the categories in osd.categories: the icon, the
  # progress bar (0-100 here, 0.0-1.0 for swayosd) and the summary as its
  # text, or the summary alone when there is no progress (e.g. "Muted")
  buildSwayosdCmd =
    {
      icon ? null,
      summary,
      progress ? null,
      ...
    }:
    let
      # Symbolic icons are recoloured with the OSD's text colour; the volume
      # icon follows the level (low/medium/high) at run time
      # (names from breeze-dark, the OSD's icon theme, see services.swayosd)
      iconName =
        if icon == "audio-volume-high" && progress != null then
          ''"$(v=${toString progress}; if [ "$v" -ge 67 ]; then echo high; elif [ "$v" -ge 34 ]; then echo medium; else echo low; fi | sed 's/^/audio-volume-/; s/$/-symbolic/')"''
        else if icon == "display-brightness" && progress != null then
          ''"$(if [ ${toString progress} -ge 50 ]; then echo brightness-high-symbolic; else echo brightness-low-symbolic; fi)"''
        else
          "${icon}-symbolic";
      iconFlag = optionalString (icon != null) "--custom-icon ${iconName}";
      valueFlags =
        if progress != null then
          ''--custom-progress "$(${pkgs.gawk}/bin/awk -v p="${toString progress}" 'BEGIN { print p / 100 }')" --custom-progress-text "${summary}"''
        else
          ''--custom-message "${summary}"'';
    in
    "${config.services.swayosd.package}/bin/swayosd-client ${iconFlag} ${valueFlags}";

  # Main notification function - delegates to backend after merging in the
  # category preset (explicit args win over the preset)
  notifyCmd =
    args:
    let
      preset = if args ? category then categories.${args.category} else { };
      merged = preset // removeAttrs args [ "category" ];
    in
    if cfg.osd.enable && elem (args.category or null) cfg.osd.categories then
      buildSwayosdCmd merged
    else
      {
        dunst = buildDunstifyCmd;
        mako = buildNotifySendCmd;
        swaync = buildSwayncCmd;
      }
      .${cfg.backend}
        merged;

  # Per backend: bring back what was missed (null when the backend has no
  # such thing), and toggle do-not-disturb
  panelCmd = {
    dunst = [
      "${pkgs.dunst}/bin/dunstctl"
      "history-pop"
    ];
    mako = [
      "${pkgs.mako}/bin/makoctl"
      "restore"
    ];
    # Fills in the panel's clock before it opens (swaync/default.nix)
    swaync = [ (getExe' cfg.swaync.panel "swaync-panel") ];
  };
  dndCmd = {
    dunst = [
      "${pkgs.dunst}/bin/dunstctl"
      "set-paused"
      "toggle"
    ];
    mako = null;
    swaync = [
      "${config.services.swaync.package}/bin/swaync-client"
      "--toggle-dnd"
      "--skip-wait"
    ];
  };

in
{
  imports = [
    ./dunst
    ./mako
    ./swaync
  ];

  options.my.notifications = {
    enable = mkEnableOption "notification system";

    backend = mkOption {
      type = types.enum [
        "dunst"
        "mako"
        "swaync"
      ];
      default = "dunst";
      description = "Which notification daemon to use";
    };

    osd = {
      enable = mkEnableOption "swayosd for transient feedback (volume, brightness) instead of notifications";
      categories = mkOption {
        type = types.listOf (types.enum (attrNames categories));
        default = [
          "volume"
          "brightness"
        ];
        description = "Categories shown as an OSD popup instead of a notification";
      };
    };

    panel = mkOption {
      type = types.nullOr (types.listOf types.str);
      readOnly = true;
      description = "argv that shows missed notifications (swaync: toggle the panel; dunst: history-pop; mako: restore)";
    };

    dnd = mkOption {
      type = types.nullOr (types.listOf types.str);
      readOnly = true;
      description = "argv that toggles do-not-disturb; null when the backend has none";
    };

    # Expose the notification function for other modules to use
    send = mkOption {
      type = types.functionTo types.str;
      internal = true;
      readOnly = true;
      description = ''
        Function to generate notification commands.

        Usage:
          config.my.notifications.send {
            category = "battery";   # preset: appName, icon, urgency,
                                    # replaceTag, timeout (any overridable)
            summary = "Battery low";
            body = "15% remaining";
            progress = 15;          # progress bar value (0-100)
            urgency = "normal";     # override preset: "low", "normal", "critical"
            icon = "battery-low";   # override preset icon
            appName = "Battery";    # override preset header
            hints = {};             # extra backend-specific hints
            timeout = 5000;         # milliseconds
            replaceTag = "battery"; # tag for replacing notifications (dunst)
            actions.focus = "Focus"; # buttons: the command then blocks until
                                    # the notification closes and prints the
                                    # chosen key
            printId = true;         # print the notification's id first
          }

        Returns a shell command string.
      '';
    };
  };

  config = mkIf cfg.enable {
    # Set the notification function
    my.notifications.send = notifyCmd;
    my.notifications.panel = panelCmd.${cfg.backend};
    my.notifications.dnd = dndCmd.${cfg.backend};

    # Add papirus icons for better notification visuals; breeze for the OSD
    home.packages = [
      pkgs.papirus-icon-theme
    ]
    ++ optional cfg.osd.enable pkgs.kdePackages.breeze-icons;

    # Centred popup with icon and bar; no history, so key presses don't
    # pile up among the notifications
    # The OSD alone looks icons up in breeze-dark: Papirus' volume
    # "-symbolic" names are links to its tray icons, which GTK4 can't load as
    # symbolics (the OSD showed the missing-image icon), and it has no muted
    # one. GTK reads the icon theme from settings.ini (there is no settings
    # portal), so swayosd gets a config home of its own with just that
    systemd.user.services.swayosd.Service.Environment = mkIf cfg.osd.enable [
      "XDG_CONFIG_HOME=${pkgs.writeTextDir "gtk-4.0/settings.ini" ''
        [Settings]
        gtk-icon-theme-name=breeze-dark
      ''}"
    ];

    services.swayosd = mkIf cfg.osd.enable {
      enable = true;
      topMargin = 0.8;
      stylePath =
        let
          c = config.my.theming.colors;
        in
        pkgs.writeText "swayosd.css" ''
          window#osd {
            border-radius: ${toString (config.my.theming.cornerRadius * 3)}px;
            border: 2px solid alpha(${c.primary.foreground}, 0.4);
            background: alpha(${c.primary.background}, 0.8);
          }
          window#osd #container {
            margin: 16px;
          }
          window#osd image,
          window#osd label {
            color: ${c.primary.foreground};
          }
          window#osd progressbar:disabled,
          window#osd image:disabled {
            opacity: 0.5;
          }
          window#osd progressbar {
            min-height: 6px;
            border-radius: 999px;
            background: transparent;
            border: none;
          }
          window#osd trough {
            min-height: inherit;
            border-radius: inherit;
            border: none;
            background: alpha(${c.primary.foreground}, 0.2);
          }
          window#osd progress {
            min-height: inherit;
            border-radius: inherit;
            border: none;
            background: ${c.normal.blue};
          }
        '';
    };
  };
}
