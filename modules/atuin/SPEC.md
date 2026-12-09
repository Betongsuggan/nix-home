# Atuin

Shell history in a SQLite database with a full-screen fuzzy search, synced end-to-end encrypted between the fleet's machines through a self-hosted server. Every command keeps its directory, exit code, duration and host, so "that docker command I ran on desktop last week" is a Ctrl+R away on bits.

## Usage

```nix
# Home Manager (on for the desktop profile)
my.atuin.enable = true;

# NixOS, the server (controller)
my.atuin.server.enable = true;
my.reverse-proxy = {
  domains = [ config.my.atuin.server.domain ];
  vhosts.atuin = {
    inherit (config.my.atuin.server) domain;
    upstream = "http://127.0.0.1:${toString config.my.atuin.server.port}";
    extraConfig = inputs.self.lib.tailnet.nginxAllowOnly [ ];
  };
};
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| my.atuin.enable (HM) | bool | false (desktop profile: true) | atuin with the shell integrations of the enabled shells (bash, fish, nushell) |
| my.atuin.sync (HM) | bool | true | Sync with `lib.atuin.url` every 10 min and after commands |
| my.atuin.server.enable | bool | false | The sync server (`services.atuin`) on loopback |
| my.atuin.server.domain | str | `lib.atuin.domain` (`atuin.<domain>`) | Name the server is reached under |
| my.atuin.server.port | port | 8887 | Loopback port |
| my.atuin.server.openRegistration | bool | false | Allow `atuin register`; only while creating the accounts |

## Using it

- **Ctrl+R** opens the search over every host's history; **Up** searches this session's history first. The search starts in vim insert mode (`keymap_mode`, following `my.shell.viMode`); Esc for normal mode, `j`/`k` to move, Tab puts the command on the prompt for editing, Enter as well (`enter_accept = false`: it never runs straight away).
- In the search, Ctrl+R cycles the filter: global → host → session → directory.
- `atuin stats` shows the most used commands; `atuin search --exit 0 --cwd . docker` from scripts.
- Secrets: `secrets_filter` drops commands that look like tokens (AWS keys, GitHub tokens, ...), and `history_filter` drops `export *TOKEN=`-style lines. A command that starts with a space is not recorded either.

## Setup (once)

1. Deploy controller with `openRegistration = true` (the server, the vhost, and `atuin` in headscale's DNS records). The public A record for `atuin.<domain>` must point at controller's WAN IP for the ACME HTTP-01 challenge, like the other vhosts.
2. On the first machine: `atuin register -u birger -e <email>` creates the account and the encryption key; `atuin key` shows the key (a word list). Store it in the password manager.
3. On every other machine: `atuin login -u birger` (password + that key), then `atuin sync`. Existing shell history is imported with `atuin import auto` (bash's `~/.bash_history`).
4. Set `openRegistration = false` on controller again and redeploy.

The key never leaves the clients; the server only stores encrypted records. If it is lost the history on the server is unreadable, the local databases still work.

## Notes

- Server: `services.atuin` with `database.createLocally`: database and role `atuin` in the shared PostgreSQL, peer auth over the socket. The database is in controller's `postgresqlBackup` list and so in the restic backups.
- Tailnet only: nginx allows `100.64.0.0/10` only, and headscale's DNS override sends tailnet members to controller's tailnet IP. Off the tailnet the client keeps recording locally and syncs on the next connection.
- The clients' integrations come from Home Manager's `programs.atuin` (bash through `bash-preexec`); they take over Ctrl+R and Up in each shell.
