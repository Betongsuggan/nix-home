# Fleet actions

Every host is an MCP server. What a host lets the rest of the fleet do is declared in Nix as actions, and those are the server's tools. The server is reached over SSH through an account that can run nothing else, so there is no daemon and no port besides sshd on the tailnet. `fleet` is the MCP client for all of them, and the AI box (`modules/ai`, Mod+Y) uses it for every action it runs, its own included. NixOS only.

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
  # confirm = true;   marks the tool as one to ask about first
};
```

From another host:

```
fleet tools                       # every server's tools and their parameters
fleet tools desktop --refresh     # ask desktop now instead of using what is remembered
fleet call desktop sessions
fleet call desktop mode mode=tv   # or one JSON object: '{"mode":"tv"}'
```

Any other MCP client works the same way, since the server is plain MCP on stdio:

```
claude mcp add desktop -- ssh fleet@desktop.ts.<domain>
```

In the AI box the tools appear as `<host>_<tool>` ("On the host desktop: …"), so "who is logged in on the desktop" in Mod+Y calls `sessions` on desktop.

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| actions.\<name\> | `{ description; command; parameters ? { }; confirm ? false; }` (`lib.actionType`, the type of `my.ai.actions`) | `{ }` | The tools of this host's server. `{param}` in a command argument is replaced by that parameter's value; a parameter with `enum` only accepts those values, one without accepts any text as one argument |
| server | package (read-only) | | `actions-mcp ACTIONS.json NAME`, the MCP server for a set of actions |
| client | package (read-only) | | `fleet`, the MCP client |
| gateway.enable | bool | false | The fleet's tools as one MCP server over HTTP on loopback (see Notes) |
| gateway.port | port | 8767 | Loopback port; the server is at `/mcp` |
| gateway.user | string | the host's admin account | Account whose SSH identity reaches the other hosts' `fleet` accounts |

## How it works

- **The server** (`server.py`, the official MCP Python SDK, stdio). One tool per action: the description, an input schema built from the parameters (all strings, all required, nothing else allowed, `enum` where declared) and `destructiveHint` for `confirm`. A call is validated against that schema and checked once more against the declaration, then the command runs without a shell; its output is the result, and a non-zero exit or a refused argument comes back as an error result.
- **The `fleet` account.** Every host that runs the fleet's sshd (registry `ssh.host`) has a system user `fleet` whose authorized keys are the fleet's admin identities on the other hosts (`lib.fleetPeers`), each as `restrict,command="fleet-mcp"`: whatever the caller asks for, sshd starts this host's server; no shell, no pty, no forwarding. Same pattern as the `wake` account (`modules/common`). A host with no declared action serves an empty tool list.
- **Commands run as `fleet`**, an unprivileged system user, with `/run/current-system/sw/bin` on the PATH. An action that needs more starts a systemd unit that a polkit rule opens to `fleet`; it does not get sudo.
- **The client** (`client.py`, same SDK; installed where a user has the AI box). Its servers are the other hosts (`/etc/fleet/servers.json`, generated from the registry: `ssh fleet@<host>`, and how to wake the host) and the user's own (`~/.config/fleet/servers.json`, written by `modules/ai`: the user's `my.ai.actions` served by the same server program, started locally).
- **Tool lists are remembered** per server in `~/.cache/fleet/`. `fleet tools` answers from that at once, so the tools of a sleeping host are still known; `--refresh` asks every server that answers now and never wakes one. A server that has never answered is remembered as empty until a refresh reaches it. The AI box starts a refresh in the background on every prompt.
- **A call wakes the host when needed.** If the connection fails and sshd does not answer, `fleet` runs the registry's wake path (`wake-<host>` on the relay, e.g. `ssh controller wake-desktop`), waits up to 90 s and calls again. If sshd answers but refuses, it says so and does not wake.

## Notes

- The admin keys accepted here can also open a full shell on the same host (`lib.sshFrom`). The restricted account is not a defence against the key's holder: it is the narrow, shell-less path that a model's choice travels, so that a wrong choice can only be another declared tool.
- `confirm` is a hint to the client: the AI box asks in the launcher before calling; `fleet call` on the command line runs at once.
- A new action reaches the other hosts without rebuilding them: their next refresh lists it.
- **Gateway** (`my.fleet-actions.gateway.enable`, on controller): `fleet-gateway` serves every tool the `fleet` client knows as one MCP server over streamable HTTP at `http://127.0.0.1:<port>/mcp` (default 8767), for clients that cannot start `ssh` themselves: Home Assistant's MCP integration, so the voice assistant can switch desktop's mode. It calls the `fleet` client for the listing and for each call, so the remembered tool lists and the wake-on-call are the same; it refreshes the lists in the background at most every five minutes. Tools that ask for a confirmation are not offered, since nobody is there to answer. It runs as the host's admin account (`gateway.user`), whose SSH identity the `fleet` accounts accept. Loopback only and without a login: anything that can reach the port can call the tools
- Not here yet: the actions in the fleet dashboard (Mod+G), resources (state to read, such as the current mode), the gateway reachable from outside the host (a phone app) with a login.
