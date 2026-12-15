# Notifications

A backend-agnostic notification system that supports dunst, mako and SwayNotificationCenter (swaync) as notification daemons, plus swayosd for transient feedback. Exposes a unified `my.notifications.send` function that other modules can use to send notifications without knowing which backend is active.

## Usage

```nix
my.notifications = {
  enable = true;
  backend = "swaync";   # default "dunst"
  osd.enable = true;    # volume/brightness as a swayosd popup
};
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable notification system |
| backend | enum | "dunst" | Which notification daemon to use: "dunst", "mako", "swaync" |
| osd.enable | bool | false | Show `osd.categories` with swayosd (centred icon + bar, no history) instead of as notifications |
| osd.categories | list of category | ["volume" "brightness"] | Categories routed to the OSD |
| panel | null or argv (read-only) | per backend | Shows missed notifications: swaync toggles its panel (through `swaync-panel`, which fills in the clock), dunst pops the history, mako restores. Bound to Mod+Shift+N |
| dnd | null or argv (read-only) | per backend | Toggles do-not-disturb (swaync; dunst pauses); null on mako. Bound to Mod+Ctrl+N |

### Backend-specific options

**dunst:**

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| dunst.settings | attrs | {} | Additional dunst configuration (merged with defaults) |

**swaync:**

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| swaync.settings | attrs | {} | Additional swaync `config.json` settings (recursively merged with defaults) |
| swaync.panel | package (read-only) | | `swaync-panel [toggle\|open\|close]`, for keybinds and gestures |

**mako:**

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| mako.settings | attrs | {} | Mako configuration |

## Notes

- Other modules can use `config.notifications.send { category = "battery"; summary = "Battery low"; body = "15% remaining"; }` to send notifications.
- **Category presets** give all notifications a coherent look. A `category` fixes the header (appName), icon, urgency, stack tag, and timeout; any of these can still be overridden per call (e.g. `urgency = "critical"` for a battery-critical alert). The clean-minimal convention: bold category header, short headline in `summary`, optional one-line detail in `body` — no emojis, no HTML field labels.

  | Category | Header | Icon | Urgency | Stack tag | Timeout |
  |----------|--------|------|---------|-----------|---------|
  | volume | Volume | audio-volume-high | low | volume | 2s |
  | brightness | Brightness | display-brightness | low | brightness | 2s |
  | media | Media | multimedia-player | low | media | 5s |
  | battery | Battery | battery | low | battery | urgency default |
  | network | Network | network-wireless | low | network | urgency default |
  | power | Power | system-shutdown | normal | power | 2s |
  | system | System | utilities-system-monitor | low | system | urgency default |
  | workspace | Workspaces | virtual-desktops | low | workspace | 3s |
  | time | Time | clock | low | time | 5s |
  | recording | Recording | media-record | normal | recording | 3s |
  | agents | Agents | utilities-terminal | normal | none (one card per session, see `modules/agents`) | urgency default |
  | ai | AI | dialog-information | low | none | 6s |

- `actions = { key = "Label"; }` adds buttons (`notify-send -A`, `dunstify -A`): the command then blocks until the notification closes and prints the chosen key; `printId = true` prints the notification id first, for closing it later (`CloseNotification`). Used by `modules/agents`.
- The `progress` argument (0-100) renders a progress bar (dunst `int:value` hint), used by volume, brightness, and battery.
- Icon names (presets and per-call overrides) must resolve in dunst's icon path, which home-manager builds from the Papirus 24x24 contexts (theme from `stylix.icons`) (`actions`, `apps`, `devices`, `status`, `places`, ...) but **not `panel/`** — panel-only icons like `battery-good-charging` or `network-wireless-disconnected` silently render icon-less.
- The dunst backend uses dunstify and supports features like stack tags for replacing notifications and hint-based progress bars.
- The swaync backend uses notify-send; the stack tag becomes the `x-canonical-private-synchronous` hint, so e.g. network notifications replace each other. Popups sit top right on the overlay layer: one compact card each (360 px wide, 32 px icons, 0.95/0.88 rem text), a 4 px accent edge on the left (blue normal, grey low, red with a red tint critical), relative timestamps; Discord is `muted` (no popup, still in the panel, dunst's `skip_display`).
- **The swaync panel** (Mod+Shift+N; a 4-finger swipe left on the touchpad, 4 fingers right closes it; a swipe in from the right edge of the touchscreen), top to bottom: clock and date; with `my.agents`, the agents summary (`1 waiting · 3 working`, filled in like the clock when the panel opens); quick actions (Wi-Fi, Bluetooth, Audio, Displays, Clipboard: the launcher's menus; Screenshot of a region; Lock through `loginctl lock-session`; Power menu), each closing the panel before it runs; volume (swaync's PulseAudio widget, default sink) and brightness (its backlight widget, on hosts with `my.controls.brightness.auto.backlight`); do not disturb; the media player; the notification list grouped per app, with "Clear all".
- Keyboard, vim style (swaync is patched, `swaync/vim-keys.patch`): `j`/`k` (or Down/Up) move through the notifications, `g`/`G` (Home/End) jump to the first/last, `o` or Enter opens the focused one (or expands its group), `x`/`d` (Delete/BackSpace) dismiss it, Shift+C clears all, Shift+D toggles do-not-disturb, 1-9 run its actions, `q` or Esc closes the panel. Tab / Shift+Tab move to the buttons, sliders and switches (blue outline), Space presses the focused button, Left/Right move a slider. Unpatched swaync handles every key itself and returns "handled" for all of them, so Tab, Space and the arrows never reached GTK and the buttons could not be reached by keyboard; the patch passes those five keys on and adds the vim aliases.
- Touch: a swipe in from the right edge of the touchscreen opens the panel (Hyprland's hyprgrass plugin, `my.window-manager.hyprland.touchscreen.enable`), a tap outside it closes it; every target is at least 64 px high, sliders have a 22 px knob, notifications swipe away.
- **Clock.** swaync has no clock widget and its labels are fixed text, so `swaync-panel` (what Mod+Shift+N and the gesture run, `my.notifications.swaync.panel`) writes the time and date into a copy of the config at `$XDG_RUNTIME_DIR/swaync/config.json`, reloads it and opens the panel; the unit starts swaync with `--config` on that copy (written by `ExecStartPre`). A reload keeps the notifications and an open panel. The time is the moment of opening; it doesn't tick while the panel stays open.
- **Why no custom sliders.** swaync's generic `slider` widget reads the getter's output line by line and blanks it when the pipe's end-of-file is handled before the process exit, so getters raced to 0 (same for toggle buttons' `update-command`, hence the do-not-disturb switch instead of a toggle button). The built-in volume and backlight widgets don't run commands. The backlight slider is linear in the raw value, unlike the brightness keys' perceptual curve (`--exponent=4`), so it sits far left at everyday brightness; the keys and wluma stay the main way to set it. Every widget command runs as `/bin/sh -c "<command>"` built with printf, so commands must not contain double quotes.
- Styling: swaync loads its own stylesheet (layout) first; this module sets its CSS variables from the base16 scheme (`config.lib.stylix.colors`) and adds the look; stylix's swaync target supplies only the font (`colors.enable = false`, its stylesheet has no layout). The panel background is 97 % opaque (set on `.control-center` directly, the `--cc-bg` variable does not reach it), so it stays readable on battery when Hyprland's blur is off.
- The OSD (`osd.enable`) runs `swayosd-server` as a user service; `send` for an OSD category renders `swayosd-client --custom-icon <icon>-symbolic --custom-progress <0..1> --custom-progress-text <summary>`, or `--custom-message <summary>` without progress (volume muted). Symbolic icons take the OSD's text colour; the volume icon follows the level (`audio-volume-low/medium/high-symbolic`, `audio-volume-muted-symbolic`), brightness too (`brightness-low/high-symbolic`, split at 50 %). The OSD looks them up in **breeze-dark**, not the desktop's Papirus: Papirus' volume `-symbolic` names are links to its tray icons, which GTK4 can't load as symbolics (the OSD showed the missing-image icon), and it has no muted one. swayosd gets `XDG_CONFIG_HOME` pointing at a store path holding only `gtk-4.0/settings.ini` with that icon theme (GTK reads it from there, there is no settings portal); `kdePackages.breeze-icons` is installed with the OSD. The control scripts don't change. Styled from `my.theming.colors` (background, foreground, blue bar) with a pill shape.
- Icons come from the desktop icon theme (Papirus-Dark, `stylix.icons` in `modules/theming`). The GTK4 daemons (swaync, swayosd) need it: without a theme they found no themed icons at all.
- The mako backend uses notify-send from libnotify; mako is themed by stylix (`stylix.targets.mako`), and `mako.settings` is passed to `services.mako.settings`.
- The dunst backend auto-enables the launcher module for dmenu context menu support.
- Installs the Papirus icon theme for notification icons.
- Dunst font and colors come from stylix (`stylix.targets.dunst`): sans-serif font at the popup size, per-urgency base16 colors. Layout, icons, per-app rules, and timeouts remain configured in this module.
