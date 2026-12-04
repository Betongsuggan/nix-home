 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
# Window Manager
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
Configures a tiling window manager with support for Hyprland, i3, Niri, and Sway backends. Provides shared options for monitor setup, workspace bindings, autostart applications, compose key, and touchscreen mapping that apply across all backends.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
## Usage
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
```nix
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
my.window-manager = {
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
  enable = true;
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
  backend = "hyprland";
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
  monitors = {
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
    DP-1 = {
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
      mode = { width = 3440; height = 1440; refresh = 100; };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
      position = { x = 0; y = 0; };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
    };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
    HDMI-A-1 = {
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
      mode = { width = 3840; height = 2160; refresh = 120; };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
      scale = 2;
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
      hdr = true;      # Hyprland only, like bitdepth / sdrBrightness / sdrSaturation
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
    };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
    DP-3.enable = false;
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
  };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
  autostartApps = {
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
    browser = { command = "firefox"; workspace = 1; };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
    chat = { command = "slack"; workspace = 3; };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
  };
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
};
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
```
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
## Options
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Option | Type | Default | Description |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
|--------|------|---------|-------------|
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| enable | bool | false | Enable window manager configuration |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| backend | enum ["hyprland" "i3" "niri" "sway"] | "hyprland" | Window manager backend to use |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| autostartApps | attrsOf submodule | {} | Applications to autostart with optional workspace assignment |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| autostartApps.\<name\>.command | str | (required) | Command to execute |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| autostartApps.\<name\>.workspace | nullOr int | null | Workspace number to launch the application in |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| monitors | attrsOf submodule | {} | Outputs by connector name: `enable`, `mode` ({ width, height, refresh }; null = the highest resolution at its highest refresh rate on Hyprland (`highres`), the preferred mode elsewhere), `position` ({ x, y }; null = auto), `scale`, `transform` (wl_output 0-7: rotate 0/90/180/270° counter-clockwise, 4-7 flipped), `mirror` (the output to show the same picture as; Hyprland and i3, asserted elsewhere), `vrr`, and the Hyprland-only `hdr`, `bitdepth`, `sdrBrightness`, `sdrSaturation`. Unlisted outputs get the same mode choice at scale 1. On Hyprland a key may also be `desc:<description>` (as `hyprctl monitors` prints it) to match a display on any port. Each backend renders this itself (Hyprland `monitor` rules, niri `outputs`, sway `output` lines, xrandr for i3). |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| virtualMonitors | listOf str | [] | Virtual/headless monitor names to create at startup (e.g., for Sunshine streaming) |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| workspaceBindings | listOf submodule | [] | Bind workspaces to specific monitors. Hyprland gives every output the next free workspace, so a `default` workspace per output (e.g. 1 on the main monitor, 11 on a TV) keeps extra outputs (a TV, a virtual monitor) from taking 2, 3, ... Binding a non-default workspace pins it: it is then always created on that monitor, even with another one focused |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| workspaceBindings.*.workspace | int | (required) | Workspace number |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| workspaceBindings.*.monitor | str | (required) | Monitor name (e.g., DP-1) |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| workspaceBindings.*.default | bool | false | Make this the default workspace for the monitor |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| composeKey | str | "ralt" | Keyboard key to use as the compose key for special characters |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| touchOutput | nullOr str | null | Output name to map touchscreen input to (e.g., "eDP-1") |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| idle.dimAfter / lockAfter / screenOffAfter / suspendAfter | int (s); screenOffAfter, suspendAfter nullOr int | 240 / 300 / 330 / 900 | Idle timeouts, shared by hypridle (Hyprland) and swayidle (niri); null screenOffAfter keeps the outputs on, null suspendAfter leaves suspend to the host (logind's IdleAction, which needs the idle hint below) With wluma on (`my.controls.brightness.auto`) the dim pauses `wluma.service` until resume, so wluma doesn't learn the dimmed value. | `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
## Session services
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- **Polkit agent** (Wayland backends): `hyprpolkitagent` runs as a user service with the Wayland session, so polkit prompts (`pkexec`, mounting, Bitwarden's system unlock) get a dialog. It accepts the fingerprint or the password when `my.fingerprint` is on.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
## Keymap
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
One keymap, `my.window-manager.keybinds` (internal, defined in `home.nix`), rendered by every backend in its own syntax: Hyprland `bind`/`binde`/`bindp`, niri `binds`, and i3/sway `keybindings` on top of their defaults. An entry is either a command run the same way everywhere (`spawn`) or a native action per compositor; a compositor without one leaves the chord unbound, as does a launcher menu the launcher lacks (`my.launcher.<menu>` null). `bypassInhibit = true` keeps a bind working while an app inhibits shortcuts, as fullscreen games do (Hyprland `bindp`, niri `allow-inhibiting=false`; ignored by i3/sway).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Keys | Action |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
|---|---|
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Return / Mod+Shift+Q | terminal / close window |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Ctrl+Shift+Q | force-kill the focused window (Hyprland `forcekillactive`, SIGKILL; works while a game inhibits shortcuts) |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+H/L, Mod+K/J | focus column left/right, workspace up/down |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Shift+H/L, Mod+Shift+K/J | move column left/right, to workspace up/down |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Ctrl+K/J, Mod+Ctrl+Shift+K/J | focus / move window within the column |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Ctrl+H/L, Mod+Ctrl+Shift+H/L | focus monitor, move window/column to monitor |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Alt+H/L | move the current workspace to the monitor left/right (Hyprland `movecurrentworkspacetomonitor`, niri `move-workspace-to-monitor-*`, sway/i3 `move workspace to output`) |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Minus/Equal, Mod+Shift+Minus/Equal | column width, window height |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+F / Mod+Shift+F | maximize column / fullscreen |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Comma/Period | consume into / expel from column |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+1..0, Mod+Shift+1..0 | focus / move to workspace |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Shift+X / Mod+Ctrl+X | lock / lock via power-control |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Escape, Mod+Shift+Escape, Mod+Ctrl+S | power menu, power status, suspend |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Shift+P / Mod+Ctrl+P | screenshot region / focused output |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+V / Mod+Shift+V | toggle recording of a region / the focused output (`screen-record`) |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
Screenshots are saved to `~/Pictures/Screenshots` (`my.window-manager.screenshotDir`, also niri's `screenshot-path`) and the same image is put on the clipboard as `image/png` (Hyprland/sway via `wl-copy`, niri through its own screenshot UI; i3 copies only). Recordings go to `~/Videos/Recordings`. Both folders are under the XDG folders and created on login.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+B, Mod+Space, Mod+W, Mod+T | battery, system, workspace, clock notifiers |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+S, Mod+N, Mod+P (+ XF86 media keys) | play/pause, next, previous |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+O, D, E, C, U, Z, M, A, Shift+A | launcher: apps, web search, symbols, clipboard, wifi, bluetooth, monitors, audio out/in |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+G | fleet dashboard (`modules/fleet-status`; users with `my.fleet-status.dashboard`) |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Mod+Shift+S | send the clipboard to a tailnet device (`modules/taildrop`; users with `my.taildrop`) |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Hyprland only: Mod+R, Mod+Ctrl+C | cycle column widths, center column |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| Hyprland, sway: Left Shift + Right Shift | toggle Colemak ↔ QWERTY (`grp:shifts_toggle`) |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
| niri only: Mod+Tab, Mod+Shift+E | overview, quit |
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
## Notes
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |

 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Keyboard layout: all backends default to US Colemak (Hyprland: `input:kb_layout = us,us`, `kb_variant = colemak,`, plus `grp:shifts_toggle` so both Shift keys together switch to the second, QWERTY, group and back; sway does the same). The hyprland backend additionally pins input-remapper's virtual keyboards (`input-remapper-keyboard`, `input-remapper-keyboard-+-mouse`) to plain US via `device` blocks: `my.input-remapper` mapping symbols are evdev key names (`KEY_S` = physical S key), so reading that device through Colemak turned a WASD thumbstick mapping into "wars". Per-device settings override `input:` and are not touched by the layout toggle; the blocks are inert when no such device exists. The other backends don't carry this override yet (sway could via `input "input-remapper keyboard" xkb_layout us`; niri has no per-device xkb).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Setting `backend` automatically enables the corresponding window manager sub-module (hyprland, i3, niri, or sway).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- The hyprland backend uses Hyprland's built-in `scrolling` layout (≥0.55) configured to mimic niri's default scrollable tiling: columns on an infinite horizontal strip, new windows as new 50%-width columns. Navigation stops at the ends like niri: no focus wrap (`general:no_focus_fallback`), no monitor hop at the strip edge (`binds:window_direction_monitor_fallback = false`), and workspace stepping goes through the `hypr-workspace-step` helper script since Hyprland's `m±1` selector wraps unconditionally. Binds mirror the niri sub-module's layout: Mod+H/L focus across columns, Mod+K/J focus workspace up/down, Mod+Shift+H/L move column, Mod+Shift+K/J move to workspace up/down (window only — Hyprland can't move a whole column across workspaces), Mod+Ctrl+K/J focus within a column, Mod+Ctrl+Shift+K/J move window within a column, Mod+Minus/Equal column width ±0.1, Mod+Shift+Minus/Equal window height ±10%, Mod+F maximize-column toggle (column width 1.0 ↔ 0.5 via a helper script, stays tiled with borders/gaps), Mod+Shift+F fullscreen toggle, Mod+R cycle preset widths (0.333/0.5/0.667/1.0), Mod+Comma/Period consume/expel a window into/out of the column, Mod+Ctrl+C center column (Mod+C is the clipboard launcher). Workspace switches animate vertically (`slidevert`), matching niri's stacked-workspace visual, and a 3-finger vertical touchpad swipe scrolls through workspaces (`gesture = 3, vertical, workspace`, the ≥0.51 gesture syntax) with `workspace_swipe_invert = false` so the viewport follows the fingers; 3-finger horizontal swipes step focus through the scrolling layout's columns (`dispatcher, movefocus` gestures — discrete, as Hyprland has no smooth layout-scroll gesture action). Built-in window rules float the xdg-desktop-portal-hyprland screen-share picker and browsers' "is sharing your screen" indicator bubbles (unusable when tiled into a column); `my.window-manager.hyprland.windowRules` appends to these. Screen sharing uses the stock portal flow (app picker + hyprland-share-picker) with `screencopy:allow_token_by_default = true` in `xdph.conf`: restore tokens stop Electron apps (Slack) from re-popping the picker on every thumbnail refresh, while keeping full monitor/window choice on each new selection. (A `custom_picker_binary` auto-picker was tried earlier and rolled back — it broke Slack huddle sharing.) Workspaces can opt back into dwindle via workspace rules.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- The pointer cursor (`home.pointerCursor`) is provided by stylix from `my.theming.cursor` (see theming module); the hyprland sub-module only adds the hyprcursor part stylix doesn't manage.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Niri's swaylock lock screen: wallpaper and colors come from the stylix swaylock target; swaylock-effects extras (blur, vignette, clock, indicator, font) stay in the niri sub-module. The niri focus ring still reads `config.my.theming.*` directly (no stylix niri target).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Installs a `.XCompose` file with Swedish character mappings (e.g., Compose+o+o produces o with diaeresis).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Sets `GTK_IM_MODULE`, `QT_IM_MODULE`, and `XMODIFIERS` session variables to make `.XCompose` work in XWayland apps.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Virtual monitors are useful for headless streaming setups (e.g., Sunshine) -- configure resolution via the `monitors` option.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Lock screen (hyprlock, `my.window-manager.hyprland.lockscreen`): password field ("Password" placeholder) and, below it, the fingerprint status as its own label (`$FPRINTPROMPT`: "Touch the fingerprint sensor to unlock", then "Fingerprint read, verifying..." when fprintd reports the finger, retry hints) and a red line for why the reader stopped (`$FPRINTFAIL`). Both redraw on every fprintd event. Match-on-chip sensors (goodixmoc on bits) report the finger only after the image is captured, so nothing can show between the touch and that moment.
- Hyprland lid switch handling is external-display-aware (`hypr-lid-switch`): with an external monitor connected, lid close disables the internal panel (eDP*) and work continues on the external screen. With the panel alone, lid close does nothing in the script — logind suspends (HandleLidSwitch in power-management) and hypridle locks via its before-sleep hook (under a sleep inhibitor) and runs dpms on after resume. (Spawning hyprlock/blanking from the lid script raced the suspend freeze and could leave the panel black on resume.) Lid open re-enables the panel with its configured rule (`enable_output`: the `my.window-manager.monitors` entry by name or `desc:`, else the catch-all; a bare `keyword monitor "<name>, enable"` resets it to scale 1, seen on bits 2026-12-04) and dpms. Complements the logind lid settings in the power-management module.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- A companion user service (`hypr-monitor-watch`, bound to hyprland-session.target) watches Hyprland's socket2 for `monitorremoved`: if the last external monitor is unplugged while the internal panel is disabled (lid closed), it re-enables the panel — Hyprland wedges with zero enabled outputs — and suspends if the lid is closed, since unplugging is not a lid event logind would act on.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- `nixos.nix` (system half) configures xdg-desktop-portal from the backends the host's users run (via `lib.anyHomeUser`): Hyprland gets the gtk portal with `config.common.default = "*"`, niri gets the gtk + gnome portals and its own `niri-portals.conf`. Hosts no longer declare portals themselves.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Enabling a window manager enables `my.launcher`, `my.controls` and `my.notifications` (mkDefault); those modules read the backend from `my.window-manager.backend` themselves (the launcher passes it to the launcher flake as `programs.launcher.windowManager`).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- sway and i3 take their colors and fonts from stylix (`stylix.targets.sway` / `.i3`, and swaylock under sway).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- `checks/backends.nix` evaluates every window manager, terminal, shell, notification and file-manager backend, plus the optional desktop modules, as flake checks (`nix flake check --no-build`), so unused alternatives cannot silently break.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- The session reports its idle hint to logind after `idle.dimAfter` (hypridle: a `session-idle-hint` listener on the user's display session; niri: swayidle's `idlehint`), and clears it on input. logind treats a Wayland session as idle only when told, so without it `IdleAction` never fires: desktop ran with `IdleAction=suspend` for days without one suspend (found 2026-11-04). The listener honours inhibits like every hypridle listener, and hypridle skips on-resume as well while a dbus inhibit is held: input during an inhibit leaves the hint set until the next idle cycle.
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Hyprland wakes the outputs itself on any key press or mouse move (`misc:key_press_enables_dpms`, `mouse_move_enables_dpms`). hypridle's on-resume `dpms on` alone is not enough: it is skipped while an app holds a dbus screensaver inhibit, and Steam sends one on controller input, which left a gamer session with the screens off for good (desktop, 2026-10-27).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- Hyprland turns blur and shadows off on battery and back on on AC, through `my.battery-monitor` hooks (on hosts with the battery monitor).
 `suspendAfter` and the monitor-unplug sleep run `osConfig.my.power-management.sleepAction` (`suspend-then-hibernate` on hosts with `hibernateAfter`). |
- niri starts xwayland-satellite itself when an X11 client connects (niri ≥ 25.08); the package is on PATH, nothing spawns it at login.
