# What is on this host's screen, for the fleet: named modes that choose the
# screens that are on, the audio output and whose session is in front, plus
# reports of the screens and audio outputs. All of it as tools of the host's
# MCP server (modules/fleet-actions). See SPEC.md
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;

let
  cfg = config.my.modes;

  # The users whose session can be the one on screen
  sessionUsers = attrNames (
    filterAttrs (
      _: user: user.my.window-manager.enable && user.my.window-manager.backend == "hyprland"
    ) config.home-manager.users
  );

  # Run as a session's user but started outside the session: only the
  # runtime directory tells where its compositor, bus and PipeWire are
  sessionEnvironment = ''
    XDG_RUNTIME_DIR="/run/user/$(id -u)"
    DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
    export XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS
    # hyprctl is the user's own (Home Manager), so that it matches the
    # compositor it talks to
    PATH="/etc/profiles/per-user/$(id -un)/bin:$PATH:/run/current-system/sw/bin"
  '';

  report =
    name: runtimeInputs: text:
    pkgs.writeShellApplication {
      name = "session-${name}";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.jq
      ]
      ++ runtimeInputs;
      text = ''
        ${sessionEnvironment}
        echo "Session on screen: $(id -un)"
        ${text}
      '';
    };

  screens = report "screens" [ ] ''
    hyprctl -i 0 monitors all -j | jq -r '
      .[] | "\(.name): \(.description)\n"
        + "  make: \(.make), model: \(.model), serial: \(.serial)\n"
        + "  \(if .disabled then "off" else "on, \(.width)x\(.height)@\(.refreshRate | round), scale \(.scale), at \(.x),\(.y)" end)"
        + (if .focused then ", focused" else "" end)'
  '';

  audio = report "audio-outputs" [ pkgs.pulseaudio ] ''
    echo "Default output: $(pactl get-default-sink)"
    echo "Outputs:"
    pactl -f json list sinks | jq -r '
      .[] | "  \(.name)\n    \(.description), \(.state | ascii_downcase)"
        + (if .active_port then ", port \(.active_port)" else "" end)'
    # An output only exists while its card's profile is active: the HDMI
    # outputs of a card set to another profile show up here and not above
    echo "Cards and their profiles (* is active):"
    pactl -f json list cards | jq -r '
      .[] | "  \(.name) (\(.properties["device.description"] // "?"))",
        (.active_profile as $active | .profiles | to_entries[]
          | select(.key != "off" and (.key | startswith("output") or contains("hdmi")) and (.key | contains("surround") | not))
          | "    \(if .key == $active then "*" else " " end) \(.key): \(.value.description)\(if .value.available then "" else " (nothing connected)" end)")'
  '';

  # As `fleet`: find whose session is in front and report as that user
  # (the sudo rule below allows exactly these commands, as these users)
  asSessionUser =
    package:
    pkgs.writeShellScript "on-screen-${package.name}" ''
      session=$(${pkgs.systemd}/bin/loginctl show-seat seat0 -p ActiveSession --value)
      if [ -z "$session" ]; then
        echo "No session is on screen"
        exit 1
      fi
      user=$(${pkgs.systemd}/bin/loginctl show-session "$session" -p Name --value)
      exec /run/wrappers/bin/sudo -n -u "$user" ${getExe package}
    '';

  # mode-session MODE, as the session's user: the mode's screens on and the
  # other declared screens off, its audio output, then its commands
  modeSession = pkgs.writeShellApplication {
    name = "mode-session";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.pulseaudio
    ];
    text = ''
      ${sessionEnvironment}
      HYPRLAND_INSTANCE_SIGNATURE=$(hyprctl instances -j | jq -r '.[0].instance // empty')
      if [ -z "$HYPRLAND_INSTANCE_SIGNATURE" ]; then
        echo "$(id -un) has no Hyprland session running"
        exit 1
      fi
      export HYPRLAND_INSTANCE_SIGNATURE

      # The connector of a declared screen (a connector name, or the start
      # of the description `hyprctl monitors` prints); empty when it is not
      # connected
      connector() {
        hyprctl monitors all -j | jq -r --arg match "$1" \
          'first(.[] | select(.name == $match or (.description | startswith($match))) | .name) // empty'
      }
      is_on() {
        hyprctl monitors -j | jq -e --arg name "$1" 'any(.[]; .name == $name)' >/dev/null
      }

      # `reapply` puts the screens of the recorded mode back and nothing else
      screensOnly=
      run() {
        [ -z "$screensOnly" ] || return 0
        "$@" || echo "$1 failed (exit status $?)"
      }

      # screens NAME=MATCH... -- WANTED...: everything is checked before
      # anything changes
      screens() {
        local -A match=()
        while [ "$1" != -- ]; do
          match[''${1%%=*}]=''${1#*=}
          shift
        done
        shift
        local -A wanted=()
        local name reload=
        for name in "$@"; do
          wanted[$name]=$(connector "''${match[$name]}")
          if [ -z "''${wanted[$name]}" ]; then
            echo "The screen '$name' (''${match[$name]}) is not connected; nothing was changed"
            exit 1
          fi
          is_on "''${wanted[$name]}" || reload=1
        done
        # A screen that is off comes back with its declared rule (mode, HDR,
        # VRR, scale) only through the config, which turns every screen on
        if [ -n "$reload" ]; then
          hyprctl reload >/dev/null
          sleep 1
        fi
        # Windows follow the picture: a screen that goes off hands its
        # workspaces to the first screen Hyprland knows, which can be one
        # nobody looks at (a virtual streaming output). Move the workspaces
        # with windows from the screens that go off to the first wanted one.
        # Screens that are not declared keep theirs
        local target=''${wanted[$1]} workspace other
        local -a off=()
        for name in "''${!match[@]}"; do
          if [ -n "''${wanted[$name]:-}" ]; then
            echo "Screen on: $name"
            continue
          fi
          other=$(connector "''${match[$name]}")
          if [ -n "$other" ] && is_on "$other"; then
            off+=("$other")
          fi
          echo "Screen off: $name"
        done
        for workspace in $(hyprctl workspaces -j | jq -r --arg off "''${off[*]}" \
          '($off | split(" ")) as $off | .[] | select(.id > 0 and .windows > 0 and (.monitor as $monitor | $off | index($monitor))) | .id'); do
          hyprctl dispatch moveworkspacetomonitor "$workspace $target" >/dev/null
        done
        for other in "''${off[@]}"; do
          hyprctl keyword monitor "$other,disable" >/dev/null
        done
        hyprctl dispatch focusmonitor "$target" >/dev/null
      }

      audio() {
        [ -z "$screensOnly" ] || return 0
        if pactl list short sinks | cut -f2 | grep -qxF "$1"; then
          pactl set-default-sink "$1"
          echo "Audio output: $1"
        else
          echo "Audio output $1 is not there now; the output was left as it was"
        fi
      }

      # After something else reloaded the compositor's config (which turns
      # every screen on): the recorded mode's screens again, when the mode
      # was applied in this session
      if [ "$1" = reapply ]; then
        [ -s /run/host-mode/current ] || exit 0
        read -r mode user </run/host-mode/current
        [ "$user" = "$(id -un)" ] || exit 0
        screensOnly=1
        set -- "$mode"
      fi

      case "$1" in
        ${concatStrings (
          mapAttrsToList (name: mode: ''
            ${escapeShellArg name})
              ${optionalString (mode.screens != null) ''
                screens ${
                  escapeShellArgs (mapAttrsToList (screen: match: "${screen}=${match}") cfg.screens)
                } -- ${escapeShellArgs mode.screens}
              ''}
              ${optionalString (mode.audio != null) "audio ${escapeShellArg mode.audio}"}
              ${concatMapStringsSep "\n" (command: "run ${escapeShellArgs command}") mode.commands}
              ;;
          '') cfg.modes
        )}
        # Leaving a mode: what undoes its commands
        ${concatStrings (
          mapAttrsToList (name: mode: ''
            ${escapeShellArg "leave-${name}"})
              ${concatMapStringsSep "\n" (command: "run ${escapeShellArgs command}") mode.leave}
              ;;
          '') cfg.modes
        )}
        *)
          echo "no such mode: $1"
          exit 1
          ;;
      esac
    '';
  };

  # host-mode MODE [USER] | status, as root: brings the user's session to
  # the front and applies the mode in it. Arguments are only ever compared,
  # never run
  hostMode = pkgs.writeShellApplication {
    name = "host-mode";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.getent
      pkgs.kbd
      pkgs.systemd
      pkgs.util-linux
    ];
    text = ''
      state=/run/host-mode
      mkdir -p "$state"

      if [ "''${1:-status}" = status ]; then
        if [ -s "$state/current" ]; then
          read -r mode user <"$state/current"
          echo "Mode: $mode, session: $user"
        else
          echo "No mode has been set since boot"
        fi
        for pending in "$state"/pending-*; do
          [ -s "$pending" ] && echo "Waiting for ''${pending##*pending-} to log in: $(cat "$pending")"
        done
        exit 0
      fi

      mode=$1
      user=''${2:-default}
      case "$mode" in
        ${concatStrings (
          mapAttrsToList (name: mode: ''
            ${escapeShellArg name})
              [ "$user" != default ] || user=${
                if mode.user == null then
                  # Whoever is in front stays there
                  ''"$(loginctl show-session "$(loginctl show-seat seat0 -p ActiveSession --value)" -p Name --value)"''
                else
                  escapeShellArg mode.user
              }
              allowed=${escapeShellArg (concatStringsSep " " mode.users)}
              ;;
          '') cfg.modes
        )}
        *)
          echo "no such mode: $mode (${concatStringsSep ", " (attrNames cfg.modes)})"
          exit 1
          ;;
      esac
      case " $allowed " in
        *" $user "*) ;;
        *)
          echo "$mode mode is not for $user (only: $allowed)"
          exit 1
          ;;
      esac

      as() {
        local who=$1
        shift
        runuser -u "$who" -- env USER="$who" LOGNAME="$who" HOME="$(getent passwd "$who" | cut -d: -f6)" \
          ${getExe modeSession} "$@"
      }

      # Undo the mode that is being left, in the session it was applied in
      if [ -s "$state/current" ]; then
        read -r previous previousUser <"$state/current"
        if [ "$previous" != "$mode" ] || [ "$previousUser" != "$user" ]; then
          as "$previousUser" "leave-$previous" || true
        fi
      fi

      session=$(loginctl list-sessions --no-legend | awk -v user="$user" '$3 == user && $4 == "seat0" { print $1; exit }')
      if [ -z "$session" ]; then
        # Nobody is logged in for them: put a login prompt in front. The
        # mode applies when their session starts (host-mode-pending)
        echo "$mode" >"$state/pending-$user"
        chvt "$(fgconsole --next-available)"
        echo "$user is not logged in on the desktop: the login prompt is on screen, and $mode mode applies after the login"
        exit 0
      fi
      rm -f "$state/pending-$user"

      if [ "$(loginctl show-session "$session" -p Active --value)" != yes ]; then
        loginctl activate "$session"
        for _ in $(seq 1 20); do
          [ "$(loginctl show-session "$session" -p Active --value)" = yes ] && break
          sleep 0.25
        done
      fi
      echo "Session on screen: $user"
      as "$user" "$mode"
      echo "$mode $user" >"$state/current"
    '';
  };

  sudo = "/run/wrappers/bin/sudo";

  # `mode` for whoever sits at the host
  modeCommand = pkgs.writeShellScriptBin "mode" ''
    exec ${sudo} -n ${getExe hostMode} "$@"
  '';

  modeType = types.submodule {
    options = {
      description = mkOption {
        type = types.str;
        description = "What the mode is for, in a few words; part of the `mode` tool's description";
      };
      screens = mkOption {
        type = types.nullOr (types.listOf (types.enum (attrNames cfg.screens)));
        default = null;
        description = "The declared screens that are on in this mode; the other declared screens are turned off. null leaves the screens to the mode's commands";
      };
      audio = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "The audio output (sink name, as `audio_outputs` reports it) that becomes the default; null leaves it";
      };
      user = mkOption {
        type = types.nullOr (types.enum sessionUsers);
        default = null;
        description = "Whose session the mode shows unless the caller names one; null keeps the session that is on screen";
      };
      users = mkOption {
        type = types.listOf (types.enum sessionUsers);
        default = sessionUsers;
        description = "Whose sessions the mode may be applied in";
      };
      commands = mkOption {
        type = types.listOf (types.listOf types.str);
        default = [ ];
        description = "Commands run in the session after the screens and the audio output are set";
      };
      leave = mkOption {
        type = types.listOf (types.listOf types.str);
        default = [ ];
        description = "Commands run in the session when another mode replaces this one";
      };
    };
  };
in
{
  options.my.modes = {
    enable = mkEnableOption "modes and reports of this host's screens and audio outputs, for the fleet";

    reapply = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      default = [
        (getExe modeSession)
        "reapply"
      ];
      description = "Command that puts the screens of the current mode back, run in the session by whatever reloaded the compositor's config (e.g. `my.game-streaming.server.afterRestore`)";
    };

    screens = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = {
        tv = "LG Electronics LG TV";
      };
      description = ''
        The screens the modes switch between, by a name of your choosing.
        The value is a connector (`DP-2`) or the start of the screen's
        description as the `screens` tool prints it, which follows the
        screen to another port. Screens not listed here are never touched
      '';
    };

    modes = mkOption {
      type = types.attrsOf modeType;
      default = { };
      description = "The modes, by name";
    };
  };

  config = mkIf cfg.enable {
    my.fleet-actions.actions = {
      screens = {
        description = "List the screens of the session that is on screen: connector, make and model, whether each is on, and its resolution";
        command = [ "${asSessionUser screens}" ];
      };
      audio_outputs = {
        description = "List the audio outputs of the session that is on screen, and which one is the default";
        command = [ "${asSessionUser audio}" ];
      };
    }
    // optionalAttrs (cfg.modes != { }) {
      mode = {
        description =
          "Switch which screen, sound and session this computer uses. Modes: "
          + concatStringsSep "; " (mapAttrsToList (name: mode: "${name} = ${mode.description}") cfg.modes);
        command = [
          sudo
          "-n"
          (getExe hostMode)
          "{mode}"
          "{user}"
        ];
        parameters = {
          mode.enum = attrNames cfg.modes;
          user = {
            description = "Whose session to show: `default` unless the request names a user";
            enum = [ "default" ] ++ sessionUsers;
          };
        };
      };
      mode_status = {
        description = "Show which mode this computer is in";
        command = [
          sudo
          "-n"
          (getExe hostMode)
          "status"
        ];
      };
    };

    environment.systemPackages = optional (cfg.modes != { }) modeCommand;

    # A mode asked for while its user was logged out applies when their
    # session starts
    systemd.user.services.host-mode-pending = mkIf (cfg.modes != { }) {
      description = "Apply the mode that was waiting for this login";
      wantedBy = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      unitConfig.ConditionFileNotEmpty = "/run/host-mode/pending-%u";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = pkgs.writeShellScript "host-mode-pending" ''
          exec ${sudo} -n ${getExe hostMode} "$(${pkgs.coreutils}/bin/cat "/run/host-mode/pending-$USER")" "$USER"
        '';
      };
    };

    security.sudo.extraRules = [
      {
        users = [ "fleet" ];
        runAs = concatStringsSep "," sessionUsers;
        commands =
          map
            (package: {
              # "" in sudoers: without arguments only
              command = "${getExe package} \"\"";
              options = [ "NOPASSWD" ];
            })
            [
              screens
              audio
            ];
      }
    ]
    # The mode switch runs as root (it changes which session is in front);
    # it takes a mode and a user and checks both against the declaration
    ++ optional (cfg.modes != { }) {
      users = [ "fleet" ] ++ sessionUsers;
      runAs = "root";
      commands = [
        {
          command = getExe hostMode;
          options = [ "NOPASSWD" ];
        }
      ];
    };
  };
}
