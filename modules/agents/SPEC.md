# Agents

The running Claude Code sessions as part of the desktop. Every session's terminal window carries the session's name and state in its title and, when the agent needs you, in its border colour; one notification per agent says when it starts waiting or is done; the launcher lists them most urgent first; and `agents new` starts a task as a named session on a hidden workspace, tied to a Deck card and a git worktree. Home Manager only, Hyprland only.

The source of truth is `claude agents --json` (Claude Code's own list of interactive and background sessions with `status` and `waitingFor`). Nothing is configured inside Claude Code (no hooks, `~/.claude/settings.json` stays unmanaged), so a session started by hand, in an nvim float (`<leader>aa`) or a bare terminal, is treated exactly like one started with `agents new`.

## Usage

```nix
my.agents = {
  enable = true;
  projects = {
    nix-home = {
      path = "/home/me/nix-home";
      deckBoard = "nix-home";     # offer this board's cards as tasks
    };
    cloud.path = "/home/me/Development/cloud";   # tracked elsewhere: typed titles only
  };
};
```

| Keys | Action |
|---|---|
| Mod+I | the inbox: every agent (waiting first) as `🟠 cloud-41 — WAITING: input needed · cloud` (🟢 `YOUR TURN`, ⚪ `WORKING`; the dot has the border's colour), `+ New task`, and `Show the agents workspace` when it holds a session; Enter focuses the agent's window |
| Mod+Shift+I | jump to the agent that has waited longest (then the ones whose turn it is), skipping the focused window, so repeating it walks the queue |
| Mod+Ctrl+I | show/hide the special workspace `agents` (`agents workspace`); with no session there it stays closed and says so, as an empty special workspace only dims the screen and takes the focus |

The Mod+W popup and the swaync panel (Mod+Shift+N, under the date) show the summary, e.g. `1 waiting · 3 your turn · 2 working`.

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | The `agents` command, its keybinds, the border rules and the `agents-watch` service |
| projects.\<name\>.path | str | (required) | The checkout a task's session starts in |
| projects.\<name\>.worktree | bool | true | Start each task in its own git worktree (`claude --worktree <task>`, under `.claude/worktrees/`); ignored outside a git repository |
| projects.\<name\>.deckBoard | null or str | null | Deck board whose cards (every stack but `Done`) are offered as tasks; needs `my.deck` |
| projects.\<name\>.deckStack | str | "Doing" | Stack a started card moves to, and where a typed title is created |
| pollInterval | int (s) | 600 | The watcher's unconditional sync, a safety net; state changes are picked up at once |
| package | package (read-only) | | The `agents` command |

## The `agents` command

| Verb | Does |
|---|---|
| `list [--json]` | Every session: state glyph, name, project (the directory, without the worktree part), what it waits for, workspace |
| `summary` | The one-line count; empty without sessions |
| `pick`, `next` | The Mod+I and Mod+Shift+I actions |
| `focus <session id or name>` | Focus the session's window |
| `new` | The task launcher (below) |
| `workspace` | The Mod+Ctrl+I action |
| `sync` | What the watcher runs: titles, border tags and notifications brought in line with the sessions |

States: `●` waiting (Claude Code's `waiting`: a permission prompt or a question), `○` your turn (`idle`: it finished and waits for the next prompt), `◌` working (anything else).

## How it works

- **Session to window.** From the session's pid, the first ancestor process that owns a Hyprland window (`hyprctl -j clients`): claude → nvim → the terminal. Works for any terminal that runs one process per window (kitty and Alacritty here); a single-process terminal with several windows would resolve to its first window.
- **Title.** A session inside nvim (it has `$NVIM`) gets `titlestring` set through that socket (`nvim --server … --remote-expr`), so the terminal shows `● cloud-41 · input needed` instead of `~/Development/cloud> vim`, in any terminal. Released when the session ends. A session started directly in a terminal keeps the title Claude Code sets itself. With several sessions in one window the most urgent one names and colours it.
- **Border.** The window is tagged `agent-waiting`, `agent-idle` or `agent-busy` (`hyprctl dispatch tagwindow`), and rules appended to `my.window-manager.hyprland.windowRules` colour by tag from `my.theming.colors`: orange and 2 px for waiting, green for your turn, focused or not; a working agent keeps the normal border.
- **Notifications** (`agents` category of `my.notifications.send`). One card per session: normal urgency when it starts waiting (the body says for what), low when it goes from working to your turn. None when its window has the focus. The card's action (`Focus`, also the default click; key 1 in the swaync panel) focuses the window. It is closed when the window gets the focus or the agent moves on. No cards on the very first sync of a login.
- **`agents-watch`** (user service, bound to `hyprland-session.target`) runs `agents sync` when `~/.claude/sessions/*.json` changes (inotify; Claude Code rewrites its per-session file on every state change), debounced by 0.3 s and only when a pid, its state (waiting / idle / busy: the raw status also flips on every tool call), waitingFor or name actually differs, plus every `pollInterval` seconds. Those files are internal to Claude Code and serve only as the trigger: if their place or format changes, updates fall back to the poll. It also follows Hyprland's `activewindowv2` events to close the card of the window being looked at.
- `claude agents --json` takes about half a second (node starts), so `pick`, `next`, `focus` and `summary` read the watcher's last result (`$XDG_RUNTIME_DIR/agents/rows.json`) while it is younger than `pollInterval` + 30 s.

## `agents new`

1. Pick a project (`my.agents.projects`).
2. Pick a task: a card of the project's Deck board, a typed title (created as a card in `deckStack` when the project has a board), or `Blank session`.
3. A terminal opens on the special workspace `agents`, which comes up with the new session focused (Mod+Ctrl+I hides it and brings it back; the inbox focuses a single agent), running `claude --name <task> [--worktree <task>] "<prompt>"` in the project, through `direnv exec` when the project has an `.envrc`. The name is the title as a slug, prefixed with the card id (`188-agents-module-with-cli`); the prompt is the card's title and description.
4. The card moves to `deckStack` with a comment naming the session and host. The task is recorded in `$XDG_STATE_HOME/agents/<name>.json` (shown as `task` in `list --json`).

## Notes

- Whether the launcher's dmenu returns a typed line that matches no entry decides if step 2 accepts free text; if it does not, create the card first (`deck add`) or start blank.
- `direnv exec` loads the environment of the project checkout; a worktree is created by Claude Code afterwards and shares it.
- **Names** are Claude Code's session names: `/rename` in the session (`<leader>am` in nvim, `modules/editor`), `claude --name`, or the task name from `agents new`. A session still carrying the placeholder (`<directory>-<two hex digits>`, before Claude Code generates a title) is shown with its checkout's branch, `cloud-41 (fix/optional-input)`, unless that is `main`/`master` or a detached HEAD; `focus` and the task record keep the bare name.
- With `my.ai`, the box (Mod+Y) knows two actions: `agents_status` (`agents list`) and `new_agent_task` (`agents new`).
- **Claude Code's own notification is filtered.** In kitty, Claude Code announces a waiting session itself ("Claude Code: Claude needs your permission"), also when you are looking at it. With this module on, kitty drops notifications titled `Claude Code` (`filter_notification`); the cards here replace them. Other terminals do not show them at all.
- The card only has `Focus`: a permission prompt is answered in the session, where the whole command is visible.
- Not here yet: a phone push when away from the desk (Claude Code's remote control plus a presence file from the lock handler), trackers other than Deck, sessions hosted with `claude --bg`, kitty's native agent status (kitty ≥ 0.50), a Deck comment when a session ends.
