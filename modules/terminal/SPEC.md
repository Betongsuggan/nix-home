# Terminal

Configures a terminal emulator with support for Alacritty, urxvt, Ghostty, foot and kitty backends. Provides shared font, color, and opacity settings, and exposes an internal API (`my.terminal.command`, `my.terminal.commandWithCwd`) for other modules to launch the configured terminal.

## Usage

```nix
my.terminal = {
  enable = true;
  backend = "ghostty";
  font.size = 14;
  opacity = 0.95;
  ghostty.extraSettings = { window-padding-x = 4; };
};
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable terminal configuration |
| backend | enum ["alacritty" "urxvt" "ghostty" "foot" "kitty"] | "alacritty" | Terminal emulator backend to use |
| font.family | nullOr str | null | Terminal font family (inherits from theme if null) |
| font.size | int | 12 | Terminal font size |
| colors.useTheme | bool | true | Use theme colors for terminal |
| opacity | float | 1.0 | Terminal background opacity (0.0 - 1.0) |
| alacritty.enable | bool | (true if backend == "alacritty") | Enable Alacritty terminal |
| alacritty.extraSettings | attrs | {} | Extra Alacritty settings |
| urxvt.enable | bool | (true if backend == "urxvt") | Enable urxvt terminal |
| urxvt.extraConfig | attrs | {} | Extra urxvt configuration |
| urxvt.keybindings | attrsOf str | (Shift-Control-V/C for clipboard) | urxvt keybindings |
| ghostty.enable | bool | (true if backend == "ghostty") | Enable Ghostty terminal |
| ghostty.extraSettings | attrs | {} | Extra Ghostty settings (merged into `programs.ghostty.settings`) |
| ghostty.keybindings | listOf str | [] | Ghostty keybindings (list of "key=action" strings) |
| foot.enable | bool | (true if backend == "foot") | Enable foot |
| foot.extraSettings | attrs | {} | Extra foot.ini settings (merged into `programs.foot.settings`) |
| kitty.enable | bool | (true if backend == "kitty") | Enable kitty |
| kitty.extraSettings | attrs | {} | Extra kitty.conf settings (merged into `programs.kitty.settings`) |

## Clipboard

There is one clipboard, shared by every program on the desktop, and every backend here is set so that *highlighting text copies it* (`selection.save_to_clipboard` in Alacritty, `copy-on-select = clipboard` in Ghostty, `selection-target = both` in foot, `copy_on_select clipboard` in kitty). Four ways in, three ways out:

| Where | Copy | Paste |
|---|---|---|
| GUI app (browser, file manager, …) | Ctrl+C | Ctrl+V |
| Terminal | highlight text, or Ctrl+Shift+C | Ctrl+Shift+V (also into Neovim's insert mode) |
| Neovim | `y` (and anything else that fills the `"` register) | `p` |
| Launcher | Mod+C picks an earlier clipboard entry | it becomes the clipboard |

Why the terminal keys differ: Ctrl+C and Ctrl+V are delivered to the program running *inside* the terminal (interrupt, and literal-next or Neovim's visual block), so a terminal cannot take them for itself; Ctrl+Shift is the convention every terminal uses instead. Neither Alacritty nor Ghostty can make Ctrl+C mean "copy if something is selected", which is why highlighting is the copy.

Neovim needs nothing from this module: the editor flake sets `clipboard = unnamedplus`, so `y`/`p` go through the system clipboard via `wl-copy` (which the compositor modules install), and over SSH it switches to OSC 52 so a yank on a remote host lands in the *local* clipboard (Alacritty's default `osc52 = OnlyCopy` and Ghostty's `clipboard-write = allow` accept it). Mouse-dragging inside Neovim selects in the editor, not the terminal; `y` it, or hold Shift to select at the terminal level.

The middle mouse button pastes a second, separate buffer, the *primary selection* ("whatever was last highlighted", in any app). Since highlighting also copies here, middle click and Ctrl+V agree after a terminal selection; after Ctrl+C in a GUI app they can differ.

Beyond this host: Mod+Shift+S sends the clipboard to another tailnet device (`modules/taildrop`).

## Notes

- Setting `backend` automatically enables the corresponding terminal sub-module.
- The `my.terminal.command`, `my.terminal.commandWithCwd` and `my.terminal.execCommand` options are internal read-only values used by other modules to launch the configured terminal: plain (window-manager), in a directory (file manager), and running a program (`execCommand`, the prefix a program is appended to: `-e` for Alacritty, urxvt and Ghostty, nothing for foot and kitty, which take the program after their options; the launcher's audio mixer and fleet SSH action use it).
- **Alacritty is themed by stylix**: `colors.useTheme` toggles the stylix alacritty target (colors, font, opacity as a whole); `font.size` is wired to `stylix.fonts.sizes.terminal` and `opacity` to `stylix.opacity.terminal`. `alacritty.extraSettings` merges via the module system — use `lib.mkForce` to override a stylix-set leaf (e.g. `font.normal.style`, which stylix sets to "Regular").
- Ghostty and urxvt keep manual theming from `config.my.theming.*` (no stylix target enabled).
- Ghostty is configured through `programs.ghostty`; like alacritty, its colors, font and opacity come from stylix (`stylix.targets.ghostty`, on with `colors.useTheme`). Emoji codepoints are routed to Noto Color Emoji because Ghostty ignores fontconfig fallback.
- **foot** (`programs.foot`, themed by `stylix.targets.foot`) runs as one server per session, started by its socket (`foot-server.socket`, foot's own units) on the first window rather than at login; `my.terminal.command` is `footclient`. It draws images (sixel), so yazi shows image previews.
- **Keyboard-only selection in foot.** foot has no vi mode like Alacritty's, so the scrollback goes to Neovim instead:

  | Keys | What happens |
  |---|---|
  | Ctrl+Shift+Space | the whole scrollback opens read-only in Neovim in a new window, at the bottom: move with any motion, `/` to search, `v`/`V`/Ctrl+V to select, `y` to copy to the clipboard, `q` to close |
  | Ctrl+Shift+G | the same with only the last command's output (needs prompt marks, OSC 133: nushell and fish emit them, bash doesn't) |
  | Ctrl+Shift+R | foot's incremental search; Ctrl+W/Ctrl+Shift+W extend the match word by word, Enter keeps the selection (copied) |
  | Ctrl+Shift+O | URL hints: type the label shown next to a link to open it |

  The pager is `foot-scrollback`, a footclient window with app id `foot-scrollback`.
- **kitty** (`programs.kitty`, themed by `stylix.targets.kitty`) is bits' terminal. Keyboard selection happens in place, through [kitty-scrollback.nvim](https://github.com/mikesmithgh/kitty-scrollback.nvim) (nixpkgs' `vimPlugins.kitty-scrollback-nvim`, run as a kitten; it adds itself to Neovim's runtimepath, so the editor config needs nothing):

  | Keys | What happens |
  |---|---|
  | Ctrl+Shift+Space (also Ctrl+Shift+H) | the scrollback opens in Neovim as an overlay on the same window, colours kept, cursor where it was: move with any motion, `/` to search, `v`/`V`/Ctrl+V to select, `y` to copy to the clipboard, `q` or Esc to go back to the shell |
  | Ctrl+Shift+G | the same with only the last command's output (prompt marks: nushell emits OSC 133 itself, bash gets kitty's integration from Home Manager) |
  | Ctrl+Shift+right click | the output of the command clicked |
  | Ctrl+Shift+O | URL hints (same chord as foot) |

  The pager Neovim runs your own Neovim config plus `kitty-scrollback-init.lua` (`--nvim-args -S`), which sets the plugin's global config: its `after_ready` callback, the last thing to run, turns off line numbers, sign/fold/status columns and wrapping (your config turned them back on after the plugin had, and every full-width line of the captured screen wrapped onto a blank-looking second row); the selection is drawn reversed (the plugin's default `darken` is faint); and a winbar spells out the mode: grey "SCROLLBACK  v / V / Ctrl+V select  / search  q back to the shell" in normal mode, a purple "VISUAL  y copy to clipboard  Esc cancel" while selecting (base16 colors from stylix). It also runs without Neovim 0.12's OSC 133 prompt-mark handler (`--nvim-args -S kitty-scrollback-init.lua` clears the `nvim.terminal` TermRequest autocmds): its extmark could land past the end of the buffer the plugin was still filling, and an error from `vim/_core/defaults:683` flashed before every scrollback. Prompt marks aren't needed there, kitty finds the last output itself.

  It needs kitty's remote control: `allow_remote_control socket-only` with `listen_on unix:${XDG_RUNTIME_DIR}/kitty` (kitty appends `-<pid>`), so only processes of this user can reach it and escape sequences printed by programs can't. Images (yazi previews) use the kitty graphics protocol. Tested 2026-12-10: the overlay opens in the same window, no new window.

  `remember_window_size no`: kitty otherwise asks for the size of its last window, which on a tiling compositor is a tile (often the whole screen), and Hyprland then maximized every floating kitty and ignored its `size` rule (seen 2026-12-15; `modules/ai` opens its answers in a floating terminal).
- **Inside Neovim**, kitty's scrollback is Neovim's screen: Ctrl+Shift+Space then shows the editor as text, floating windows and all. For a terminal running inside Neovim (`:terminal`, floating terminals, Claude Code in a float) copy with Neovim itself: `Ctrl+\ Ctrl+N` puts that terminal buffer in normal mode, where `v`/`V`, motions and `y` work on its own scrollback, and `i` goes back.
