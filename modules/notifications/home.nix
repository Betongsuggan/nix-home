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
    }:
    let
      urgencyFlag = "-u ${urgency}";
      iconFlag = optionalString (icon != null) "-i ${icon}";
      appNameFlag = optionalString (appName != null) "-a \"${appName}\"";
      timeoutFlag = optionalString (timeout != null) "-t ${toString timeout}";

      # Build hint flags: -h key:value
      hintFlags = concatStringsSep " " (mapAttrsToList (k: v: "-h ${k}:${toString v}") hints);

      # Stack tag for replacing notifications
      stackTagFlag = optionalString (replaceTag != null) "-h string:x-dunst-stack-tag:${replaceTag}";

      # Progress bar value (rendered as a bar by dunst)
      progressFlag = optionalString (progress != null) "-h int:value:${toString progress}";

      summaryArg = "\"${summary}\"";
      bodyArg = optionalString (body != "") "\"${body}\"";

    in
    "${pkgs.dunst}/bin/dunstify ${urgencyFlag} ${iconFlag} ${appNameFlag} ${timeoutFlag} ${hintFlags} ${stackTagFlag} ${progressFlag} ${summaryArg} ${bodyArg}";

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
    }:
    let
      urgencyFlag = "-u ${urgency}";
      iconFlag = optionalString (icon != null) "-i ${icon}";
      appNameFlag = optionalString (appName != null) "-a \"${appName}\"";
      timeoutFlag = optionalString (timeout != null) "-t ${toString timeout}";

      hintFlags = concatStringsSep " " (mapAttrsToList (k: v: "-h ${k}:${toString v}") hints);

      progressFlag = optionalString (progress != null) "-h int:value:${toString progress}";

      summaryArg = "\"${summary}\"";
      bodyArg = optionalString (body != "") "\"${body}\"";

    in
    "${pkgs.libnotify}/bin/notify-send ${urgencyFlag} ${iconFlag} ${appNameFlag} ${timeoutFlag} ${hintFlags} ${progressFlag} ${summaryArg} ${bodyArg}";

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
      iconName =
        if icon == "audio-volume-high" && progress != null then
          ''"$(v=${toString progress}; if [ "$v" -ge 67 ]; then echo high; elif [ "$v" -ge 34 ]; then echo medium; else echo low; fi | sed 's/^/audio-volume-/; s/$/-symbolic/')"''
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

    # Add papirus icons for better notification visuals
    home.packages = [ pkgs.papirus-icon-theme ];

    # Centred popup with icon and bar; no history, so key presses don't
    # pile up among the notifications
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
