{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

{
  options.my.controller = {
    enable = mkEnableOption "Enable controller support and custom mappings";

    type = mkOption {
      type = types.enum [
        "ps5"
        "xbox"
        "generic"
      ];
      default = "ps5";
      description = "Type of controller to configure";
    };

    mangohudToggle = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable MangoHud toggle via controller buttons";
      };

      buttons = mkOption {
        type = types.listOf (
          types.enum [
            "square"
            "triangle"
            "circle"
            "x"
            "share"
            "options"
            "l3"
            "r3"
          ]
        );
        default = [
          "square"
          "triangle"
        ];
        description = "Controller buttons that trigger MangoHud toggle";
      };

      autoStart = mkOption {
        type = types.bool;
        default = true;
        description = "Automatically start controller monitoring service";
      };

      package = mkOption {
        type = types.package;
        internal = true;
        readOnly = true;
        description = "The generated toggle script.";
      };
    };

    steamOverlay = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Open the Steam overlay from the streamed gamepad by injecting its
          keyboard shortcut (Shift+Tab) on a button chord. Needed over Moonlight
          because Steam Input is off for the Sunshine virtual pad (so the pad's
          Guide button can't reach Steam), and there is no keyboard.
        '';
      };

      buttons = mkOption {
        type = types.listOf (
          types.enum [
            "a"
            "b"
            "x"
            "y"
            "l1"
            "r1"
            "l2"
            "r2"
            "select"
            "start"
            "guide"
            "l3"
            "r3"
          ]
        );
        default = [
          "l3"
          "r3"
        ];
        description = "Chord (all buttons held together) that opens the Steam overlay";
      };

      holdSeconds = mkOption {
        type = types.float;
        default = 0.2;
        description = "How long the chord must be held so an accidental single click doesn't fire";
      };

      padName = mkOption {
        type = types.str;
        default = "Sunshine X-Box One (virtual) pad";
        description = "Name (in /proc/bus/input/devices) of the streamed gamepad to watch";
      };
    };

    keepAwake = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Hold a logind idle inhibitor while a gamepad is in use. The
          compositor never sees gamepad input, so without it the session
          reads as idle mid-game and logind's IdleAction suspends the host.
        '';
      };

      holdSeconds = mkOption {
        type = types.ints.positive;
        default = 1800;
        description = ''
          How long the inhibitor outlives the last gamepad input. The session
          may have been idle for longer than IdleActionSec by then, so logind
          acts as soon as it is released: this is the gamepad's idle timeout,
          the same 30 minutes as the gaming-station profile's IdleActionSec.
        '';
      };

      onUse = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          Command run when a gamepad comes into use after a pause (the
          moment the inhibitor is taken). The compositor's backend sets it
          to turning the outputs back on: screens that were powered off for
          idleness wake for a key or the mouse, but the compositor never
          sees a gamepad.
        '';
      };
    };
  };

  config = mkIf config.my.controller.enable {
    # MangoHud toggle: watches the controller and flips MangoHud on the chord
    my.controller.mangohudToggle.package = pkgs.writeScriptBin "controller-mangohud-toggle" (
      let
        controllerType = config.my.controller.type;
        buttons = config.my.controller.mangohudToggle.buttons;

        buttonMappings = {
          ps5 = {
            square = "BTN_WEST";
            triangle = "BTN_NORTH";
            circle = "BTN_EAST";
            x = "BTN_SOUTH";
            share = "BTN_SELECT";
            options = "BTN_START";
            l3 = "BTN_THUMBL";
            r3 = "BTN_THUMBR";
          };
          xbox = {
            x = "BTN_WEST";
            y = "BTN_NORTH";
            b = "BTN_EAST";
            a = "BTN_SOUTH";
            back = "BTN_SELECT";
            start = "BTN_START";
            l3 = "BTN_THUMBL";
            r3 = "BTN_THUMBR";
          };
          generic = {
            btn1 = "BTN_SOUTH";
            btn2 = "BTN_EAST";
            btn3 = "BTN_WEST";
            btn4 = "BTN_NORTH";
            select = "BTN_SELECT";
            start = "BTN_START";
            l3 = "BTN_THUMBL";
            r3 = "BTN_THUMBR";
          };
        };

        controllerNames = {
          ps5 = "DualSense Wireless Controller";
          xbox = "Xbox.*Controller";
          generic = ".*[Cc]ontroller.*";
        };

        generateButtonChecks =
          buttons:
          let
            currentMappings = buttonMappings.${controllerType};
            buttonChecks = map (btn: ''
              if echo "$line" | grep -q "${currentMappings.${btn}}.*value 1"; then
                      echo "${btn} button pressed - toggling MangoHud..."
                      toggle_mangohud
                      echo "MangoHud toggled with ${btn}!"
                      sleep 0.5  # Prevent rapid toggling
                  fi'') buttons;
          in
          concatStringsSep "\n        " buttonChecks;

      in
      ''
        #!${pkgs.bash}/bin/bash
        # Controller to MangoHud toggle script (Gamescope compatible)
        # Generated by NixOS controller module

        set -euo pipefail

        # Logging function
        log() {
            echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >&2
        }

        # MangoHud toggle function for gamescope
        toggle_mangohud() {
            # Method 1: Try to find and signal the gamescope process
            if pgrep -f "gamescope" >/dev/null; then
                log "Found gamescope process, sending F12 to toggle MangoHud"
                # Use gamescope's built-in MangoHud toggle (F12 by default)
                if command -v wtype >/dev/null 2>&1; then
                    wtype -k F12
                elif [ -e /dev/input/by-path/*kbd* ]; then
                    # Fallback: write directly to keyboard device
                    echo -ne '\e[24~' > /dev/tty 2>/dev/null || true
                fi
            else
                log "No gamescope process found, trying alternative methods"
                # Method 2: Toggle via MangoHud control file if it exists
                if [ -w "/tmp/mangohud_toggle" ]; then
                    echo "toggle" > /tmp/mangohud_toggle
                elif [ -w "/run/user/$(id -u)/mangohud_toggle" ]; then
                    echo "toggle" > "/run/user/$(id -u)/mangohud_toggle"
                else
                    log "WARNING: Could not toggle MangoHud - no gamescope or control file found"
                fi
            fi
        }

        # Find controller device
        find_controller() {
            local controller_name="${controllerNames.${controllerType}}"
            log "Looking for controller: $controller_name"

            local controller_event
            controller_event=$(cat /proc/bus/input/devices 2>/dev/null | \
                grep -B 5 -A 5 "$controller_name" | \
                grep "Handlers" | \
                grep -o "event[0-9]*" | \
                head -1)

            if [ -n "$controller_event" ]; then
                echo "/dev/input/$controller_event"
                return 0
            fi
            return 1
        }

        # Monitor single controller
        monitor_controller() {
            local controller_path="$1"

            if [ ! -r "$controller_path" ]; then
                log "ERROR: No read permission for $controller_path"
                log "Current user: $(whoami), Groups: $(groups)"
                log "Device permissions: $(ls -la "$controller_path" 2>/dev/null || echo "Device not found")"
                return 1
            fi

            log "Successfully found ${controllerType} controller at $controller_path"
            log "Enabled buttons: ${concatStringsSep ", " buttons}"
            log "Starting event monitoring..."

            # Monitor controller events
            evtest "$controller_path" 2>/dev/null | while IFS= read -r line; do
                ${generateButtonChecks buttons}
            done
        }

        # Main loop with hotplug support
        main() {
            log "Controller MangoHud Toggle Service started"
            log "Monitoring for ${controllerType} controllers..."
            log "Supported buttons: ${concatStringsSep ", " buttons}"

            while true; do
                local controller_path
                if controller_path=$(find_controller); then
                    log "Controller connected: $controller_path"
                    monitor_controller "$controller_path" || {
                        log "Controller monitoring failed, will retry..."
                    }
                else
                    log "No controller found, waiting for connection..."
                fi

                # Wait before retrying
                sleep 2

                # Check for new devices using inotify if available
                if command -v inotifywait >/dev/null 2>&1; then
                    log "Waiting for new input devices..."
                    timeout 30 inotifywait -e create /dev/input/ 2>/dev/null || true
                fi
            done
        }

        # Handle signals gracefully
        trap 'log "Service stopping..."; exit 0' TERM INT

        main
      ''
    );

    home.packages =
      with pkgs;
      [
        evtest
        coreutils
        inotify-tools
        wtype
        procps
      ]
      ++ optional config.my.controller.mangohudToggle.enable config.my.controller.mangohudToggle.package;

    # SystemD service for MangoHud toggle
    systemd.user.services.controller-mangohud-toggle =
      mkIf (config.my.controller.mangohudToggle.enable && config.my.controller.mangohudToggle.autoStart)
        {
          Unit = {
            Description = "Controller MangoHud Toggle Service";
          };

          Service = {
            Type = "simple";
            ExecStart = "${config.my.controller.mangohudToggle.package}/bin/controller-mangohud-toggle";
            Restart = "always";
            RestartSec = "5s";
          };

          Install = {
            WantedBy = [ "default.target" ];
          };
        };

    # Steam overlay via a gamepad chord (default L3+R3). Over Moonlight there is
    # no keyboard and Steam Input is off for the Sunshine virtual pad, so the
    # pad's Guide button can't open the overlay — instead we watch the pad's
    # evdev node and inject the overlay hotkey (Shift+Tab) via hyprctl on the
    # chord. Same listener pattern as modules/games switch-quit-listener; both
    # open the pad read-only (no grab) and use distinct chords, so they coexist.
    systemd.user.services.controller-steam-overlay = mkIf config.my.controller.steamOverlay.enable (
      let
        so = config.my.controller.steamOverlay;
        # evdev key codes (Linux input-event-codes.h), Xbox pad layout.
        btnCodes = {
          a = 304;
          b = 305;
          x = 308;
          y = 307;
          l1 = 310;
          r1 = 311;
          l2 = 312;
          r2 = 313;
          select = 314;
          start = 315;
          guide = 316;
          l3 = 317;
          r3 = 318;
        };
        chordPy = "{" + concatMapStringsSep ", " (b: toString btnCodes.${b}) so.buttons + "}";
        script = pkgs.writeText "controller-steam-overlay.py" ''
          import os
          import re
          import select
          import struct
          import subprocess
          import time

          PAD_NAME = "${so.padName}"
          CHORD = ${chordPy}
          HOLD_SECONDS = ${toString so.holdSeconds}
          HYPRCTL = "${pkgs.hyprland}/bin/hyprctl"
          EVENT_FORMAT = "llHHi"
          EVENT_SIZE = struct.calcsize(EVENT_FORMAT)


          def find_pad():
              try:
                  blocks = open("/proc/bus/input/devices").read().split("\n\n")
              except OSError:
                  return None
              for block in blocks:
                  if PAD_NAME in block:
                      m = re.search(r"event(\d+)", block)
                      if m:
                          return "/dev/input/event" + m.group(1)
              return None


          def hypr_env():
              env = dict(os.environ)
              hypr_dir = os.path.join(env.get("XDG_RUNTIME_DIR", ""), "hypr")
              try:
                  sigs = sorted(
                      os.listdir(hypr_dir),
                      key=lambda s: os.path.getmtime(os.path.join(hypr_dir, s)),
                      reverse=True,
                  )
                  if sigs:
                      env["HYPRLAND_INSTANCE_SIGNATURE"] = sigs[0]
              except OSError:
                  pass
              return env


          def open_overlay():
              # Send Shift+Tab (Steam's overlay hotkey) to the focused window.
              subprocess.run(
                  [HYPRCTL, "dispatch", "sendshortcut", "SHIFT,TAB,activewindow"],
                  env=hypr_env(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
              )


          while True:
              dev = find_pad()
              if dev is None:
                  time.sleep(2)
                  continue
              try:
                  fd = os.open(dev, os.O_RDONLY)
              except OSError:
                  time.sleep(2)
                  continue
              down = {}
              fired = False
              try:
                  while True:
                      ready, _, _ = select.select([fd], [], [], 0.2)
                      if ready:
                          data = os.read(fd, EVENT_SIZE)
                          if len(data) < EVENT_SIZE:
                              break
                          _, _, etype, code, value = struct.unpack(EVENT_FORMAT, data)
                          if etype == 1 and code in CHORD:
                              if value == 1:
                                  down[code] = time.monotonic()
                              elif value == 0:
                                  down.pop(code, None)
                                  fired = False
                      if (
                          not fired
                          and len(down) == len(CHORD)
                          and time.monotonic() - max(down.values()) >= HOLD_SECONDS
                      ):
                          fired = True
                          open_overlay()
              except OSError:
                  pass  # pad unplugged (Moonlight disconnect) — rediscover
              finally:
                  os.close(fd)
        '';
      in
      {
        Unit = {
          Description = "Open Steam overlay from a gamepad chord on the streamed pad";
          After = [ "graphical-session.target" ];
        };

        Service = {
          Type = "simple";
          ExecStart = "${pkgs.python3}/bin/python3 ${script}";
          Restart = "always";
          RestartSec = "5s";
        };

        Install = {
          WantedBy = [ "default.target" ];
        };
      }
    );

    # Gamepad input keeps the host awake: every joystick (a `jsN` handler,
    # which leaves out the DualSense's motion sensors) is read without a grab,
    # and a button press or axis event holds `systemd-inhibit --what=idle`
    # until holdSeconds pass without one. Rescans every 5 s for hotplugged pads.
    systemd.user.services.gamepad-keep-awake = mkIf config.my.controller.keepAwake.enable (
      let
        script = pkgs.writeText "gamepad-keep-awake.py" ''
          import os
          import re
          import select
          import struct
          import subprocess
          import time

          HOLD_SECONDS = ${toString config.my.controller.keepAwake.holdSeconds}
          ON_USE = ${builtins.toJSON config.my.controller.keepAwake.onUse}
          INHIBIT = [
              "${pkgs.systemd}/bin/systemd-inhibit", "--what=idle", "--mode=block",
              "--who=gamepad-keep-awake", "--why=A gamepad is in use",
              "${pkgs.coreutils}/bin/sleep", "infinity",
          ]
          EVENT_FORMAT = "llHHi"
          EVENT_SIZE = struct.calcsize(EVENT_FORMAT)
          EV_KEY, EV_ABS = 1, 3


          def joysticks():
              try:
                  blocks = open("/proc/bus/input/devices").read().split("\n\n")
              except OSError:
                  return set()
              found = set()
              for block in blocks:
                  handlers = re.search(r"Handlers=(.*)", block)
                  if handlers and re.search(r"\bjs\d+", handlers.group(1)):
                      event = re.search(r"\bevent(\d+)", handlers.group(1))
                      if event:
                          found.add("/dev/input/event" + event.group(1))
              return found


          fds = {}
          inhibitor = None
          last_input = None
          next_scan = 0.0
          while True:
              if time.monotonic() >= next_scan:
                  next_scan = time.monotonic() + 5
                  present = joysticks()
                  for dev in set(fds) - present:
                      os.close(fds.pop(dev))
                  for dev in present - set(fds):
                      try:
                          fds[dev] = os.open(dev, os.O_RDONLY | os.O_NONBLOCK)
                      except OSError:
                          pass

              if fds:
                  ready = select.select(list(fds.values()), [], [], 5)[0]
              else:
                  time.sleep(5)
                  ready = []
              for fd in ready:
                  try:
                      data = os.read(fd, EVENT_SIZE * 64)
                  except OSError:
                      next_scan = 0  # unplugged: dropped on the next scan
                      continue
                  for i in range(0, len(data) - EVENT_SIZE + 1, EVENT_SIZE):
                      _, _, etype, _, value = struct.unpack_from(EVENT_FORMAT, data, i)
                      if (etype == EV_KEY and value == 1) or etype == EV_ABS:
                          last_input = time.monotonic()

              active = last_input is not None and time.monotonic() - last_input < HOLD_SECONDS
              if active and inhibitor is None:
                  inhibitor = subprocess.Popen(INHIBIT)
                  if ON_USE:
                      subprocess.run(ON_USE, shell=True)
              elif not active and inhibitor is not None:
                  inhibitor.terminate()
                  inhibitor.wait()
                  inhibitor = None
        '';
      in
      {
        Unit.Description = "Hold a logind idle inhibitor while a gamepad is in use";
        Service = {
          ExecStart = "${pkgs.python3}/bin/python3 ${script}";
          Restart = "always";
          RestartSec = "5s";
        };
        Install.WantedBy = [ "default.target" ];
      }
    );
  };
}
