# Shell

Configures shell environments with support for bash, fish, and nushell backends. Provides shared aliases, editor settings, vi mode, and extra PATH entries that apply across all shell backends.

## Usage

```nix
my.shell = {
  enable = true;
  backend = "fish";
  aliases = {
    ll = "ls -la --color=auto";
  };
  viMode = true;
};
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable shell configuration |
| backend | enum ["bash" "fish" "nushell"] | "bash" | The interactive shell: what the terminals start. The login shell stays bash |
| aliases | attrsOf str | ll, ls, gw (each mkDefault) | Shell aliases shared across all shells; hosts add their own (e.g. bits' work-project shortcuts) |
| editor | str | "nvim" | Default editor (`EDITOR`) |
| viMode | bool | true | Enable vi mode in shells |
| extraPaths | listOf str | ["${config.home.homeDirectory}/.cargo/bin"] | Extra paths to add to PATH via `home.sessionPath` (use absolute paths) |
| bash.enable | bool | true (with `enable`) | Enable bash; on whatever the backend, since bash is the login and script shell |
| bash.extraInit | lines | "" | Extra bash initialization commands |
| fish.enable | bool | (true if backend == "fish") | Enable fish shell |
| fish.enableNixIndex | bool | true | Enable nix-index integration for fish |
| fish.extraInit | lines | "" | Extra fish initialization commands |
| nushell.enable | bool | (true if backend == "nushell") | Enable nushell |
| nushell.showBanner | bool | false | Show nushell banner on startup |
| nushell.extraConfig | lines | "" | Extra nushell configuration |
| command | null or str (read-only) | per backend | The interactive shell for terminals: null for bash (the login shell), else fish/nu. foot (`main.shell`) and Alacritty (`terminal.shell`) start it |

## Notes

- Setting `backend` automatically enables the corresponding shell sub-module, and the terminals start that shell (`command`). The account keeps bash as its login shell: logins, ssh, sudo, cron, `#!/usr/bin/env bash` scripts and the Home Manager session variables all stay bash; only the shell you type in changes. A non-bash shell inherits the session environment the login bash set up (`__HM_SESS_VARS_SOURCED` is in the systemd user environment, so the socket-activated foot server has it too).
- You can override individual shell enables independently of `backend` if you want multiple shells configured simultaneously.
- `editor` only sets `EDITOR`; the editor itself is installed by `modules/editor` (`my.editor`).
- zoxide in every enabled shell: `z <part of a path>` jumps to the best match among visited directories, `zi` picks with fzf.

### nushell

- Settings go through `programs.nushell.settings` (assigned one by one to `$env.config`, so the integrations' completer and hooks survive): vi mode with a line/block cursor, `buffer_editor` = `editor` (Ctrl+O in vi insert mode opens the command line in Neovim), SQLite history (100 000 entries, shared between sessions), fuzzy case-insensitive completion, and prompt marks (OSC 133) for foot's Ctrl+Shift+G.
- carapace (`programs.carapace`, nushell only) completes external commands (git, nix, docker, systemctl, …) in nushell's menu; starship, direnv, zoxide and yazi's `y` hook in through their Home Manager integrations.
- Aliases: `my.shell.aliases` without `ls` (POSIX flags), plus `ll = ls -la` (nushell's own `ls`, a table).
- Bash is one word away: `bash` for a session, `bash -c '<pasted snippet>'` for a one-liner, `^cmd` to force the external binary instead of a nushell built-in (`^ls`). Scripts with a bash shebang run as before. `source venv/bin/activate` doesn't work in nushell; direnv (`.envrc`) does.
