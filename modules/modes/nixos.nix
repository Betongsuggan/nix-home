# What is on this host's screen, for the fleet: the screens and audio outputs
# of the session in front, as tools of the host's MCP server
# (modules/fleet-actions). The modes that switch between them build on what
# these report. See SPEC.md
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

  # Runs as the session's user, started outside the session: only the
  # runtime directory tells where its compositor and PipeWire are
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
        XDG_RUNTIME_DIR="/run/user/$(id -u)"
        export XDG_RUNTIME_DIR
        # hyprctl is the user's own (Home Manager), so that it matches the
        # compositor it talks to
        PATH="/etc/profiles/per-user/$(id -un)/bin:$PATH"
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
in
{
  options.my.modes.enable = mkEnableOption "reporting this host's screens and audio outputs to the fleet";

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
    ];
  };
}
