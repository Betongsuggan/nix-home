# Fleet actions

What a host lets the rest of the fleet do, by name. A host declares actions in Nix; the fleet's admin identities reach them through an SSH account that can run nothing else, the `fleet` command calls them from another host (waking the target first when it sleeps), and every AI box (`modules/ai`, Mod+Y) lists the other hosts' actions next to its own. NixOS only.

## Usage

On the host that offers something:

```nix
my.fleet-actions.actions.sessions = {
  description = "Show who is logged in on the desktop, and which session is on screen";
  command = [ "${pkgs.systemd}/bin/loginctl" "list-sessions" ];
};

my.fleet-actions.actions.mode = {
  description = "Switch the desktop between desk, TV and stream mode";
  command = [ "mode" "{mode}" ];                       # run directly, no shell
  parameters.mode.enum = [ "desk" "tv" "stream" ];
  # confirm = true;   the AI box asks before calling it
};
```

From another host:

```
fleet desktop                     # that host's actions and their parameters
fleet desktop sessions
fleet desktop mode mode=tv
```

In the AI box the same actions appear as `<host>_<action>` ("On the host desktop: …"), so "who is logged in on the desktop" in Mod+Y runs `fleet desktop sessions`.

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| actions.\<name\> | `{ description; command; parameters ? { }; confirm ? false; }` (`lib.actionType`, the type of `my.ai.actions`) | `{ }` | What the fleet may ask this host to do. `{param}` in a command argument is replaced by that parameter's value; a parameter with `enum` only accepts those values, one without accepts any text as one argument |
| package | package (read-only) | | `fleet-act`, the host side |
| client | package (read-only) | | `fleet`, the calling side |

## How it works

- **The `fleet` account.** A host with at least one action (and sshd) gets a system user `fleet` whose authorized keys are the fleet's admin identities on the other hosts (`lib.fleetPeers`), each as `restrict,command="fleet-act-dispatch"`: no shell, no pty, no forwarding. The dispatcher accepts `list` and `call NAME [ARGUMENTS]` and refuses everything else. Same pattern as the `wake` account (`modules/common`). No daemon and no port besides sshd on `tailscale0`.
- **`fleet-act call`** looks the action up in the host's own declaration and builds the command with `lib.actionArgv`, the check the AI box uses for its local actions: an undeclared name, an unknown or missing argument, or a value outside an `enum` is refused (exit 64) and nothing runs. Arguments are a JSON object, plain or base64 (what `fleet` sends, so nothing needs quoting through ssh).
- **Commands run as `fleet`**, an unprivileged system user, with `/run/current-system/sw/bin` on the PATH. An action that needs more starts a systemd unit that a polkit rule opens to `fleet`; it does not get sudo.
- **`fleet HOST ACTION name=value…`** (installed where a user has the AI box) connects as `fleet@<host>` with the caller's own fleet key. When ssh fails and sshd does not answer, the host is asleep or off: `fleet` runs the registry's wake path (`wake-<host>` on the relay, e.g. `ssh controller wake-desktop`), waits up to 90 s for sshd and calls again. When sshd answers but refuses, it says so and does not wake.
- **The box's list is built at evaluation time**: `modules/ai` reads `nixosConfigurations.<host>.config.my.fleet-actions.actions` of every other host with fleet sshd (about a second of evaluation, measured 2026-12-15) for a user who is a fleet peer. A new action on desktop therefore reaches the box on bits at bits' next rebuild, and can be called by hand with `fleet` before that.

## Notes

- The admin keys accepted here can also open a full shell on the same host (`lib.sshFrom`). The restricted account is not a defence against the key's holder: it is the narrow, shell-less path that a model's choice travels, so that a wrong choice can only be another declared action.
- `confirm` is honoured by the caller (the AI box asks in the launcher); `fleet` on the command line runs at once.
- Not here yet: an MCP server on the same connection (`ssh fleet@<host> mcp`), the actions in the fleet dashboard (Mod+G), a gateway for a phone.
