# Controls

Unified system controls module providing brightness, volume, media player, power management, and utility scripts with desktop notification integration. Each sub-control can be independently enabled and is window-manager-aware.

## Usage

```nix
my.controls = {
  enable = true;

  brightness = {
    enable = true;
    backend = "brightnessctl";
    notifications = true;
  };

  volume = {
    enable = true;
    backend = "pamixer";
    notifications = true;
  };

  mediaPlayer = {
    enable = true;
    notifications = true;
  };

  power = {
    enable = true;
    confirmActions = true;
    notifications = true;
  };

  utils = {
    enable = true;
    time = true;
    battery = true;
    system = true;
    workspaces = true;
    autoScreenRotation = false;
  };
};
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable system controls |
| windowManager | enum: "hyprland", "i3", "niri", "sway", "generic" | `my.window-manager.backend` ("generic" without one) | Window manager type for controls integration |
| brightness.enable | bool | true | Enable brightness controls |
| brightness.backend | enum: "brightnessctl" | "brightnessctl" | Brightness control backend |
| brightness.notifications | bool | true | Enable brightness change notifications |
| brightness.auto.enable | bool | false | Automatic brightness from the ambient light sensor with wluma (Home Manager `services.wluma`, IIO sensor) |
| brightness.auto.output | str | "eDP-1" | Compositor output name of the panel |
| brightness.auto.backlight | str | (required) | Backlight device under `/sys/class/backlight` (e.g. `intel_backlight`) |
| brightness.auto.keyboard | null or str | null | Keyboard backlight LED under `/sys/class/leds`, driven by the light level too (e.g. `chromeos::kbd_backlight`) |
| brightness.auto.screenContent | bool | false | Also adjust for what is on screen (wluma's Wayland capturer); captures frames continuously, so it costs GPU and battery |
| volume.enable | bool | true | Enable volume controls |
| volume.backend | enum: "pamixer", "pactl" | "pamixer" | Volume control backend |
| volume.notifications | bool | true | Enable volume change notifications |
| mediaPlayer.enable | bool | true | Enable media player controls |
| mediaPlayer.notifications | bool | true | Enable media player notifications |
| power.enable | bool | true | Enable power management controls |
| power.confirmActions | bool | true | Require confirmation for destructive power actions |
| power.notifications | bool | true | Enable power action notifications |
| utils.enable | bool | true | Enable utility notifications |
| utils.time | bool | true | Enable time notifications |
| utils.battery | bool | true | Enable battery notifications |
| utils.system | bool | true | Enable system resource notifications |
| utils.workspaces | bool | true | Enable workspace notifications (Mod+W); with `my.agents` the popup ends with the agents summary |
| utils.autoScreenRotation | bool | false | Rotate the built-in panel (`my.window-manager.touchOutput`, default eDP-1) with the accelerometer while in tablet mode, on Hyprland or niri. A `tablet-mode-watch` user service follows the switch via libinput and starts/stops `auto-screen-rotation`; the user is added to the `input` group for that. |

## Notes

- Automatically enables the `notifications` module when active. All notifications use the central category presets from the notifications module (volume, brightness, media, power, system, workspace, time), giving a coherent look: bold category header, short headline, optional one-line detail, progress bars for volume/brightness.
- Provides the following CLI scripts: `brightness-control`, `volume-control`, `media-player`, `power-control`, `time-notifier`, `workspace-notifier`, `battery-notifier`, `system-notifier`.
- `battery-notifier` (Mod+B) shows percentage, current battery power draw (W, from upower) and time left/to full.
- The `brightness-control` script accepts flags: `-i <amount>` (increase), `-d <amount>` (decrease). Amounts are percentage points on brightnessctl's exponential curve (`--exponent=4`, raw = max × (pct/100)⁴), which tracks perceived brightness: the low end has fine steps (perceived 10 % is 0.01 % of the raw range), and the bottom is raw 1, never 0. The notification shows the same perceived percentage.
- The `volume-control` script accepts flags: `-i <amount>` (increase), `-d <amount>` (decrease), `-m` (toggle mute).
- The `media-player` script accepts arguments: `play`, `next`, `previous`, `status`.
- The `power-control` script accepts arguments: `suspend`, `hibernate`, `logout`, `reboot`, `shutdown`, `lock`, `menu`, `status`. `suspend` runs the host's `osConfig.my.power-management.sleepAction` (suspend-then-hibernate where `hibernateAfter` is set).
- Power actions use window-manager-specific logout commands (e.g., `hyprctl dispatch exit` for Hyprland).
- The `power-control menu` command presents a dmenu-based power options menu (requires the `launcher` module).
- Auto screen rotation uses `iio-sensor-proxy` and only works with Hyprland.
- `brightness.auto` runs wluma with its `adaptive` predictor: it maps the light level (IIO thresholds night/dark/dim/normal/bright/outdoors) to a brightness and learns from every change it didn't make, so the brightness keys are how it is taught (a few corrections per light condition). It writes the backlight directly (video group) or through logind. Its learnt data is in `~/.local/share/wluma`; delete it to start over. The window-manager idle dim stops `wluma.service` while dimmed and starts it on resume (`my.window-manager.idle.dimCommand`), so idle dimming is not learnt as a preference.
