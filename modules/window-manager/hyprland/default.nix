{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}:
with lib;

let
  # "suspend" or "suspend-then-hibernate" (modules/power-management)
  sleepAction = osConfig.my.power-management.sleepAction;
  wmLib = import ../lib.nix { inherit lib; };

  # `session-idle-hint true|false`: logind sees a Wayland session as idle only
  # when told (SetIdleHint); there is no tty activity to go by. hypridle runs
  # as a user service, outside the session, so the session is the user's
  # display session.
  idleHint = pkgs.writeShellScript "session-idle-hint" ''
    busctl=${pkgs.systemd}/bin/busctl
    session=$($busctl get-property org.freedesktop.login1 /org/freedesktop/login1/user/self \
      org.freedesktop.login1.User Display | ${pkgs.gawk}/bin/awk '{ gsub(/"/, "", $3); print $3 }')
    [ -n "$session" ] && [ "$session" != / ] || exit 0
    exec $busctl call org.freedesktop.login1 "$session" org.freedesktop.login1.Session SetIdleHint b "$1"
  '';

  # my.window-manager.monitors in Hyprland's `monitor = name,mode,pos,scale,...`
  # syntax, plus a catch-all rule for unlisted outputs
  monitorRule =
    m:
    if !m.enable then
      "${m.name},disable"
    else
      concatStringsSep "," (
        [
          m.name
          (
            # No mode: the highest resolution at its highest refresh rate,
            # rather than the EDID-preferred mode (often 60 Hz)
            if m.mode == null then
              "highres"
            else
              "${toString m.mode.width}x${toString m.mode.height}"
              + optionalString (m.mode.refresh != null) "@${wmLib.fmtNum m.mode.refresh}"
          )
          (if m.position == null then "auto" else "${toString m.position.x}x${toString m.position.y}")
          (wmLib.fmtNum m.scale)
        ]
        ++ optionals (m.transform != 0) [
          "transform"
          (toString m.transform)
        ]
        ++ optionals (m.mirror != null) [
          "mirror"
          m.mirror
        ]
        ++ optionals m.vrr [
          "vrr"
          "1"
        ]
        ++ optionals (m.bitdepth != null) [
          "bitdepth"
          (toString m.bitdepth)
        ]
        ++ optionals m.hdr [
          "cm"
          "hdr"
        ]
        ++ optionals (m.sdrBrightness != null) [
          "sdrbrightness"
          (wmLib.fmtNum m.sdrBrightness)
        ]
        ++ optionals (m.sdrSaturation != null) [
          "sdrsaturation"
          (wmLib.fmtNum m.sdrSaturation)
        ]
      );
  monitorRules = map monitorRule (wmLib.outputList config.my.window-manager.monitors) ++ [
    ",highres,auto,1"
  ];

  # `enable_output <name>` for the lid and monitor scripts: a bare
  # `keyword monitor "<name>, enable"` replaces the output's rule with
  # Hyprland's defaults (scale 1), so re-apply its configured rule, matched by
  # name or by `desc:<description>`, else the catch-all. Needs hyprctl().
  enableOutput = ''
    enable_output() {
      desc=$(hyprctl -j monitors all \
        | ${pkgs.jq}/bin/jq -r --arg n "$1" '.[] | select(.name == $n) | .description')
      for key in "$1" "desc:$desc"; do
        case "$key" in
          ${concatMapStrings (m: ''
            ${escapeShellArg m.name}) hyprctl keyword monitor ${escapeShellArg (monitorRule m)}; return ;;
          '') (wmLib.outputList config.my.window-manager.monitors)}
        esac
      done
      hyprctl keyword monitor "$1,highres,auto,1"
    }
  '';

  # The shared keymap (my.window-manager.keybinds) as Hyprland binds
  hyprMod = {
    Mod = "SUPER";
    Ctrl = "CTRL";
    Shift = "SHIFT";
    Alt = "ALT";
  };
  hyprKey = {
    Return = "RETURN";
    Space = "SPACE";
    Minus = "minus";
    Equal = "equal";
    Comma = "comma";
    Period = "period";
  };
  hyprBind =
    chordName: e:
    let
      c = wmLib.chord chordName;
      how = wmLib.entryFor "hyprland" e;
      key = hyprKey.${c.key} or (if stringLength c.key == 1 then toLower c.key else c.key);
      dispatcher = if how ? spawn then "exec, ${wmLib.spawnString how.spawn}" else how.native;
    in
    optional (how != null) "${concatMapStringsSep "_" (m: hyprMod.${m}) c.mods}, ${key}, ${dispatcher}";
  keybindsWhere =
    pred:
    concatLists (mapAttrsToList hyprBind (filterAttrs (_: pred) config.my.window-manager.keybinds));

  # Niri-style maximize-column toggle for the scrolling layout: full column
  # width <-> the 0.5 default, staying tiled (borders/gaps kept) — unlike
  # `fullscreen, 1`, which enters maximize mode. The layout has no native
  # width toggle, so decide based on whether the focused window already spans
  # (nearly) the monitor's usable width.
  toggleColumnMaximize = pkgs.writeShellScriptBin "hypr-toggle-column-maximize" ''
    usable=$(${pkgs.hyprland}/bin/hyprctl -j monitors \
      | ${pkgs.jq}/bin/jq '.[] | select(.focused) | ((.width / .scale) - .reserved[0] - .reserved[2])')
    win=$(${pkgs.hyprland}/bin/hyprctl -j activewindow | ${pkgs.jq}/bin/jq '.size[0]')
    if ${pkgs.gawk}/bin/awk "BEGIN { exit !($win >= 0.93 * $usable) }"; then
      ${pkgs.hyprland}/bin/hyprctl dispatch layoutmsg "colresize 0.5"
    else
      ${pkgs.hyprland}/bin/hyprctl dispatch layoutmsg "colresize 1.0"
    fi
  '';

  # Steps through the focused monitor's open workspaces, clamped at the ends
  # (no wrap) — Hyprland's `workspace m±1` selector wraps via hardcoded modulo
  # with no config to disable it.
  workspaceStep = pkgs.writeShellScriptBin "hypr-workspace-step" ''
    # Usage: hypr-workspace-step <dispatcher> <+1|-1>
    dispatcher="$1"; step="$2"
    active=$(${pkgs.hyprland}/bin/hyprctl -j activeworkspace)
    target=$(${pkgs.hyprland}/bin/hyprctl -j workspaces | ${pkgs.jq}/bin/jq \
      --argjson active "$active" --argjson step "$step" '
      [ .[] | select(.monitor == $active.monitor and .id > 0) | .id ] | sort
      | . as $ids
      | ($ids | index($active.id)) as $i
      | $ids[[[ $i + $step, 0 ] | max, (($ids | length) - 1)] | min]')
    exec ${pkgs.hyprland}/bin/hyprctl dispatch "$dispatcher" "$target"
  '';

  # Lid switch handling, gated on external displays (mirrors the logind config
  # in power-management): with an external monitor connected, lid close just
  # disables the internal panel so work continues on the external screen
  # (logind ignores the lid in that case); with the panel alone, lock and
  # blank before logind suspends. Lid open re-enables the panel from its
  # config rules.
  lidSwitch = pkgs.writeShellScriptBin "hypr-lid-switch" ''
    # Usage: hypr-lid-switch <close|open>
    hyprctl() { ${pkgs.hyprland}/bin/hyprctl "$@"; }
    ${enableOutput}
    internal=$(hyprctl -j monitors all \
      | ${pkgs.jq}/bin/jq -r '[.[] | select(.name | startswith("eDP"))][0].name // empty')
    externals=$(hyprctl -j monitors all \
      | ${pkgs.jq}/bin/jq '[.[] | select(.name | startswith("eDP") | not)] | length')
    case "$1" in
      close)
        # Only act when an external monitor is present. With the panel alone,
        # logind suspends (HandleLidSwitch) and hypridle locks via its
        # before-sleep hook under a sleep inhibitor; spawning hyprlock or
        # blanking here races the suspend freeze and can leave the panel
        # black on resume.
        if [ "$externals" -gt 0 ]; then
          [ -n "$internal" ] && hyprctl keyword monitor "$internal, disable"
        fi
        ;;
      open)
        [ -n "$internal" ] && enable_output "$internal"
        hyprctl dispatch dpms on
        ;;
    esac
  '';

  # Guards against the zero-monitor state: if the internal panel was disabled
  # by hypr-lid-switch and the last external monitor is then unplugged (lid
  # still closed), Hyprland is left with no enabled outputs and wedges. Watch
  # socket2 for monitorremoved; when no externals remain, re-enable the panel
  # and — if the lid is closed — suspend, matching the "no monitor + closed
  # lid = sleep" semantics that logind can't provide here (unplugging isn't a
  # lid event).
  monitorWatch = pkgs.writeShellScriptBin "hypr-monitor-watch" ''
    hyprctl() { ${pkgs.hyprland}/bin/hyprctl "$@"; }
    ${enableOutput}
    export HYPRLAND_INSTANCE_SIGNATURE=''${HYPRLAND_INSTANCE_SIGNATURE:-$(${pkgs.coreutils}/bin/ls -t "$XDG_RUNTIME_DIR/hypr" | ${pkgs.coreutils}/bin/head -1)}
    # Only monitor removals reach the shell loop; the socket carries every
    # focus/workspace event
    ${pkgs.socat}/bin/socat -u "UNIX-CONNECT:$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock" - \
    | ${pkgs.gnugrep}/bin/grep --line-buffered '^monitorremoved' \
    | while IFS= read -r event; do
      case "$event" in
        monitorremoved*)
          externals=$(hyprctl -j monitors all \
            | ${pkgs.jq}/bin/jq '[.[] | select(.name | startswith("eDP") | not)] | length')
          [ "$externals" -gt 0 ] && continue
          internal=$(hyprctl -j monitors all \
            | ${pkgs.jq}/bin/jq -r '[.[] | select(.name | startswith("eDP")) | select(.disabled)][0].name // empty')
          [ -n "$internal" ] || continue
          enable_output "$internal"
          hyprctl dispatch dpms on
          if ${pkgs.gnugrep}/bin/grep -qs closed /proc/acpi/button/lid/*/state; then
            ${pkgs.systemd}/bin/systemctl ${sleepAction}
          fi
          ;;
      esac
    done
  '';
in
{
  options.my.window-manager.hyprland = {
    enable = mkEnableOption "Enable Hyprland";
    lockscreen.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable lockscreen functionality (hyprlock, idle lock, etc.)";
    };
    cmFsPassthrough = mkOption {
      type = types.int;
      default = 2;
      description = "Fullscreen CM passthrough (0=off, 1=always, 2=HDR-only)";
    };
    touchscreen.enable = mkEnableOption ''
      touchscreen gestures (the hyprgrass plugin): a swipe in from the right
      edge opens the notification panel (swaync), three fingers swipe
      between workspaces
    '';
    windowRules = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Additional Hyprland window rules (unified 0.55 windowrule format, e.g. \"float on, match:class ^(foo)$\")";
    };
    workspaceRules = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Additional Hyprland workspace rules";
    };
  };

  config = mkIf config.my.window-manager.hyprland.enable {
    # A gamepad picked up turns the outputs back on (see `misc` below for
    # keys and the mouse). The watcher is a user service outside the
    # session, so it finds the running Hyprland itself
    my.controller.keepAwake.onUse = mkDefault "${pkgs.writeShellScript "outputs-on" ''
      instance=$(ls "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -n 1)
      [ -n "$instance" ] || exit 0
      HYPRLAND_INSTANCE_SIGNATURE=$instance exec ${pkgs.hyprland}/bin/hyprctl dispatch dpms on
    ''}";

    # On battery, skip the blur and shadow passes (extra GPU work on every
    # redraw); back on when plugged in
    my.battery-monitor.onBattery = [
      "${pkgs.hyprland}/bin/hyprctl --batch 'keyword decoration:blur:enabled false; keyword decoration:shadow:enabled false'"
    ];
    my.battery-monitor.onAC = [
      "${pkgs.hyprland}/bin/hyprctl --batch 'keyword decoration:blur:enabled true; keyword decoration:shadow:enabled true'"
    ];

    home = {
      # name/package/size come from stylix (stylix.cursor in the theming
      # module); hyprcursor is the only part stylix doesn't manage.
      pointerCursor.hyprcursor = {
        enable = true;
        inherit (config.my.theming.cursor) size;
      };
      packages = with pkgs; [
        # Helpers the keymap's Hyprland actions call
        toggleColumnMaximize
        workspaceStep
        hyprlock
        grim
        slurp
        wl-clipboard
        systemd
      ];
    };

    # Screen-share restore tokens: Electron apps (Slack) re-request the portal
    # for every thumbnail refresh, popping hyprland-share-picker over and over
    # (upstream: xdg-desktop-portal-hyprland#11, "allow the restore token and
    # on recent xdph versions it won't show up multiple times"). This
    # pre-checks the picker's restore-token checkbox so follow-up requests
    # reuse the selected stream silently. The picker itself still appears for
    # every NEW selection — full monitor/window choice is kept.
    # XDPH reads this at startup; restart xdg-desktop-portal-hyprland after
    # changing it.
    xdg.configFile."hypr/xdph.conf".text = ''
      screencopy {
        allow_token_by_default = true
      }
    '';

    services.hyprpaper = {
      enable = true;
      # hyprpaper ≥0.8 config format: wallpaper is a block keyed by monitor
      # (empty = all monitors). The pre-0.8 `preload`/`wallpaper = ,path`
      # lines are silently ignored, leaving monitors with "no target".
      settings = {
        splash = false;
        wallpaper = {
          monitor = "";
          path = "${config.my.theming.wallpaper}";
        };
      };
    };

    services.hypridle = {
      enable = true;
      settings = {
        general = {
          after_sleep_cmd = "${pkgs.hyprland}/bin/hyprctl dispatch dpms on";
          ignore_dbus_inhibit = false;
        }
        // (
          if config.my.window-manager.hyprland.lockscreen.enable then
            {
              lock_cmd = "${pkgs.procps}/bin/pgrep -x hyprlock || ${pkgs.hyprlock}/bin/hyprlock";
              before_sleep_cmd = "${pkgs.systemd}/bin/loginctl lock-session";
            }
          else
            { }
        );

        listener = [
          {
            timeout = config.my.window-manager.idle.dimAfter;
            on-timeout = config.my.window-manager.idle.dimCommand;
            on-resume = config.my.window-manager.idle.undimCommand;
          }
          # The session's idle hint, for logind's IdleAction (suspendAfter =
          # null). Like every listener it honours inhibits, which hypridle
          # applies to on-resume too: input while an app inhibits leaves the
          # hint set until the next idle cycle.
          {
            timeout = config.my.window-manager.idle.dimAfter;
            on-timeout = "${idleHint} true";
            on-resume = "${idleHint} false";
          }
        ]
        ++ (
          if config.my.window-manager.hyprland.lockscreen.enable then
            [
              {
                timeout = config.my.window-manager.idle.lockAfter;
                on-timeout = "${pkgs.systemd}/bin/loginctl lock-session";
              }
            ]
          else
            [ ]
        )
        ++ optional (config.my.window-manager.idle.screenOffAfter != null) {
          timeout = config.my.window-manager.idle.screenOffAfter;
          on-timeout = "${pkgs.hyprland}/bin/hyprctl dispatch dpms off";
          on-resume = "${pkgs.hyprland}/bin/hyprctl dispatch dpms on";
        }
        ++ optional (config.my.window-manager.idle.suspendAfter != null) {
          timeout = config.my.window-manager.idle.suspendAfter;
          on-timeout = "${pkgs.systemd}/bin/systemctl ${sleepAction}";
        };
      };
    };

    # Bind hypridle to hyprland-session.target so it restarts when Hyprland restarts
    # (e.g., after nixos-rebuild switch)
    systemd.user.services.hypridle = {
      Unit = {
        BindsTo = [ "hyprland-session.target" ];
        After = [ "hyprland-session.target" ];
      };
    };

    # See monitorWatch above: recovers from unplugging the last external
    # monitor while the lid is closed (internal panel disabled).
    systemd.user.services.hypr-monitor-watch = {
      Unit = {
        Description = "Re-enable internal panel when the last external monitor is removed";
        BindsTo = [ "hyprland-session.target" ];
        After = [ "hyprland-session.target" ];
      };
      Service = {
        ExecStart = "${monitorWatch}/bin/hypr-monitor-watch";
        Restart = "on-failure";
      };
      Install.WantedBy = [ "hyprland-session.target" ];
    };

    programs.hyprlock = mkIf config.my.window-manager.hyprland.lockscreen.enable {
      enable = true;
      settings = {
        general = {
          hide_cursor = true;
        };

        # No fade in/out (the pre-0.7 no_fade_in/no_fade_out options are gone)
        animations = {
          enabled = false;
        };

        auth = {
          fingerprint = {
            enabled = true;
            ready_message = "Touch the fingerprint sensor to unlock";
            # goodixmoc (bits) reports a finger only once the image is taken,
            # right before the match, so this is the "verifying" moment
            present_message = "Fingerprint read, verifying...";
          };
        };

        background = [
          {
            path = "${config.my.theming.wallpaper}";
            blur_passes = 2;
            blur_size = 4;
          }
        ];

        input-field = [
          {
            size = "300, 50";
            outline_thickness = 2;
            dots_size = 0.2;
            dots_spacing = 0.5;
            outer_color = "rgb(${lib.strings.removePrefix "#" config.my.theming.colors.primary.foreground})";
            inner_color = "rgb(${lib.strings.removePrefix "#" config.my.theming.colors.primary.background})";
            font_color = "rgb(${lib.strings.removePrefix "#" config.my.theming.colors.primary.foreground})";
            fade_on_empty = false;
            # The fingerprint status has its own label below
            placeholder_text = "<i>Password</i>";
            hide_input = false;
            position = "0, -50";
            halign = "center";
            valign = "center";
          }
        ];

        label = [
          {
            text = "$TIME";
            color = "rgb(${lib.strings.removePrefix "#" config.my.theming.colors.primary.foreground})";
            font_size = 64;
            font_family = "monospace";
            position = "0, 150";
            halign = "center";
            valign = "center";
          }
          # Fingerprint status, readable at a glance: ready, verifying, retry
          # hints ($FPRINTPROMPT), and below it why the reader stopped
          # ($FPRINTFAIL, e.g. too many attempts); both redraw on every event
          {
            text = "$FPRINTPROMPT";
            color = "rgb(${lib.strings.removePrefix "#" config.my.theming.colors.primary.foreground})";
            font_size = 16;
            position = "0, -110";
            halign = "center";
            valign = "center";
          }
          {
            text = "$FPRINTFAIL";
            color = "rgb(${lib.strings.removePrefix "#" config.my.theming.colors.normal.red})";
            font_size = 14;
            position = "0, -140";
            halign = "center";
            valign = "center";
          }
        ];
      };
    };

    wayland.windowManager.hyprland = {
      enable = true;
      # Keep the hyprlang config format — the settings below are hyprlang
      # attrs; the new "lua" default (stateVersion >= 26.05) would change how
      # the config is generated.
      configType = "hyprlang";
      systemd.variables = [ "--all" ];
      # Touchscreen gestures. The release's hyprgrass (2025-10) no longer
      # builds against Hyprland 0.55; unstable's source (2026-06-10, still
      # with the hyprlang keywords) does, built here against this Hyprland
      # as a plugin must be. Loaded at login (exec-once hyprctl plugin load)
      plugins = optional config.my.window-manager.hyprland.touchscreen.enable (
        pkgs.hyprlandPlugins.hyprgrass.overrideAttrs (_: {
          inherit (pkgs.unstable.hyprlandPlugins.hyprgrass) src version;
        })
      );
      settings = {
        monitor = monitorRules;

        # Workspace to monitor bindings + user workspace rules
        workspace =
          (map (
            wb:
            "${toString wb.workspace}, monitor:${wb.monitor}" + (if wb.default then ", default:true" else "")
          ) config.my.window-manager.workspaceBindings)
          ++ config.my.window-manager.hyprland.workspaceRules;

        cursor = {
          enable_hyprcursor = false;
        };

        exec-once = [
          # Launcher daemons (walker, vicinae) are started via systemd services
        ]
        # Create persistent virtual/headless monitors at startup as a fast path.
        # A dedicated systemd-user unit (see modules/game-streaming/nixos.nix)
        # is the authoritative creator and is what sunshine.service orders
        # against — these exec-once lines just shorten the window in the common
        # case where Hyprland's IPC comes up immediately.
        ++ (map (
          name: "${pkgs.hyprland}/bin/hyprctl output create headless ${name}"
        ) config.my.window-manager.virtualMonitors)
        # Autostart applications
        ++ builtins.concatLists (
          builtins.attrValues (
            builtins.mapAttrs (
              name: app:
              if app == null then
                [ ]
              else
                let
                  # Autostart applications on provided worspace
                  workspacePrefix =
                    if app.hidden then
                      "[workspace special:hidden silent] "
                    else if app.workspace != null then
                      "[workspace ${toString app.workspace}] "
                    else
                      "";
                in
                [ "${workspacePrefix}${app.command}" ]
            ) config.my.window-manager.autostartApps
          )
        );

        general = {
          "col.active_border" =
            "rgb(${lib.strings.removePrefix "#" config.my.theming.colors.primary.foreground})";
          # Built-in scrollable-tiling layout (Hyprland ≥0.55), mimicking niri:
          # windows are columns on an infinite horizontal strip.
          layout = "scrolling";
          # Without this, movefocus at the strip end probes from the opposite
          # monitor edge — i.e. wraps to the first column. niri stops instead.
          no_focus_fallback = true;
        };

        # Defaults already match niri (column_width 0.5, presets
        # 0.333/0.5/0.667/1.0, follow_focus); niri does not wrap focus or
        # column movement at the strip ends, so disable wrapping.
        scrolling = {
          wrap_focus = false;
          wrap_swapcol = false;
        };

        # Kept for workspaces explicitly opting back into dwindle via rules.
        dwindle = {
          force_split = 2;
        };

        animations = {
          bezier = [
            "smooth, 0.25, 1, 0.5, 1"
            # A slight overshoot, so opening windows settle instead of stop
            "settle, 0.05, 0.9, 0.1, 1.05"
          ];
          animation = [
            # Workspaces slide vertically like niri's stacked-workspace visual
            # (also flips the workspace swipe gesture to vertical).
            "workspaces, 1, 6, default, slidevert"
            "windowsIn, 1, 5, settle, popin 85%"
            "windowsOut, 1, 4, smooth, popin 85%"
            "windowsMove, 1, 5, smooth"
            "fade, 1, 4, smooth"
            # Launcher, notifications and OSD
            "layersIn, 1, 4, settle, popin 90%"
            "layersOut, 1, 3, smooth, fade"
          ];
        };

        # Blur and shadow are switched off on battery (onBattery above)
        decoration = {
          rounding = config.my.theming.cornerRadius;
          shadow = {
            enabled = true;
            range = 20;
            render_power = 3;
            color = "rgba(00000066)";
          };
          blur = {
            enabled = true;
            size = 6;
            passes = 3;
            noise = 0.02;
            vibrancy = 0.17;
            popups = true;
          };
        };

        # Frosted glass behind the translucent layer surfaces; ignore_alpha
        # keeps the blur to the drawn parts, not the transparent margins
        layerrule =
          concatMap
            (ns: [
              "blur on, match:namespace ^(${ns})$"
              "ignore_alpha 0.3, match:namespace ^(${ns})$"
            ])
            [
              "swaync-control-center"
              "swaync-notification-window"
              "swayosd"
              "vicinae"
            ];

        bind = keybindsWhere (e: !(e.repeat or false) && !(e.bypassInhibit or false));
        binds = {
          movefocus_cycles_fullscreen = true;
          # Don't hop focus to the adjacent monitor at the strip end — niri
          # stops there too (it uses dedicated monitor binds instead).
          window_direction_monitor_fallback = false;
        };
        binde = keybindsWhere (e: e.repeat or false);
        bindp = keybindsWhere (e: e.bypassInhibit or false);

        # Lid switch bindings: external-display-aware lock/panel handling
        bindl = lib.optionals config.my.window-manager.hyprland.lockscreen.enable [
          ", switch:on:Lid Switch, exec, ${lidSwitch}/bin/hypr-lid-switch close"
          ", switch:off:Lid Switch, exec, ${lidSwitch}/bin/hypr-lid-switch open"
        ];

        render = {
          cm_enabled = true;
          # cm_fs_passthrough was removed in Hyprland 0.55 (fullscreen HDR
          # passthrough is now automatic via render:cm_auto_hdr). The
          # cmFsPassthrough option is kept for back-compat but no longer emitted.
        };

        # Unified windowrule syntax (Hyprland 0.55): comma-separated fields of
        # `match:<prop> <value>` and `<effect> <value>`; every field takes a
        # value (booleans are truthy strings like "on"). windowrulev2 is a hard
        # error in 0.55 and its rules are NOT applied.
        windowrule = [
          # xdg-desktop-portal-hyprland's screen-share picker is a dialog, not
          # a tile — float it (upstream-recommended rule).
          "float on, match:class ^(hyprland-share-picker)$"
          "center on, match:class ^(hyprland-share-picker)$"
          # Browsers' "<site> is sharing your screen" indicator bubble: tiled
          # into a column it can't be clicked or dismissed — float it instead.
          "float on, match:title ^(.* is sharing (your screen|a window|a tab)\\.?)$"
        ]
        ++ config.my.window-manager.hyprland.windowRules;

        misc = {
          disable_splash_rendering = true;
          # Any key or mouse move turns the outputs back on, whatever hypridle
          # does: it skips its on-resume `dpms on` while an app holds a dbus
          # screensaver inhibit (Steam sends one on controller input), which
          # left the screens dark for good
          key_press_enables_dpms = true;
          mouse_move_enables_dpms = true;
          # vfr moved to debug: in Hyprland 0.55 and defaults to on — no longer set here.
        };

        # Keep Hyprland's own log (tmpfs, $XDG_RUNTIME_DIR/hypr) but don't
        # also stream it into the on-disk journal
        debug = {
          enable_stdout_logs = false;
          disable_logs = false;
        };

        # Hyprland ≥0.51 gesture syntax (the old gestures:workspace_swipe
        # toggle is gone; the tuning options below remain). Workspaces stack
        # vertically (slidevert), so the 3-finger workspace swipe is vertical,
        # like niri. Horizontally, 3 fingers step focus through the scrolling
        # layout's columns — discrete dispatcher gestures, since no smooth
        # layout-scroll action exists.
        gesture = [
          "3, vertical, workspace"
          "3, left, dispatcher, movefocus, l"
          "3, right, dispatcher, movefocus, r"
        ]
        # 4 fingers pull the notification panel in from the right and push
        # it back out
        ++ optionals (config.my.notifications.enable && config.my.notifications.backend == "swaync") (
          let
            panel = getExe' config.my.notifications.swaync.panel "swaync-panel";
          in
          [
            "4, left, dispatcher, exec, ${panel} open"
            "4, right, dispatcher, exec, ${panel} close"
          ]
        );

        gestures = {
          # Viewport follows the fingers (swipe down = workspace below),
          # inverted from the content-follows-fingers default. Flip this (and
          # swap the left/right gestures above) for the opposite feel.
          workspace_swipe_invert = false;
        };

        input = {
          # Colemak first, QWERTY second; both Shift keys together toggle.
          kb_layout = "us,us";
          kb_variant = "colemak,";
          kb_options = "caps:escape,compose:${config.my.window-manager.composeKey},grp:shifts_toggle";
          resolve_binds_by_sym = 1;

          touchpad = {
            natural_scroll = false;
            # Click with one finger = left, two = right, three = middle (instead of
            # by where on the pad the click lands)
            clickfinger_behavior = true;
            disable_while_typing = true;
            scroll_factor = 1.0;
          };

          sensitivity = 0;
          accel_profile = "flat";
        }
        // optionalAttrs (config.my.window-manager.touchOutput != null) {
          touchdevice = {
            output = config.my.window-manager.touchOutput;
          };
        };

        # input-remapper (my.input-remapper) injects mapped keys through virtual
        # uinput keyboards. Its mapping symbols are evdev key names (KEY_S = the
        # physical S key), so those devices must be read with plain US: under
        # the global Colemak keymap a G13 thumbstick mapped to KEY_W/A/S/D came
        # out as "wars". Per-device settings win over `input:` and aren't
        # touched by the QWERTY/Colemak toggle; harmless when absent.
        device =
          map
            (name: {
              inherit name;
              kb_layout = "us";
              kb_variant = "";
            })
            [
              "input-remapper-keyboard"
              "input-remapper-keyboard-+-mouse"
            ];
      }
      // optionalAttrs config.my.window-manager.hyprland.touchscreen.enable {
        # hyprgrass (legacy hyprlang keys). Three fingers swipe between
        # workspaces (its default); the right edge is the notification panel
        plugin.touch_gestures = {
          sensitivity = 4.0;
          # Scaled px (bits: 1440 wide, ~5 px/mm): a swipe that starts on the
          # bezel registers its first point several mm in, 20 missed them
          edge_margin = 50;
          long_press_delay = 400;
          workspace_swipe_fingers = 3;
        };
        "hyprgrass-bind" = optional (
          config.my.notifications.enable && config.my.notifications.backend == "swaync"
        ) ", edge:r:l, exec, ${getExe' config.my.notifications.swaync.panel "swaync-panel"} open";
      };
    };
  };
}
