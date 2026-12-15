# AI

The one door to a model. The `ai` command has two backends, and every desktop feature that wants a model calls it instead of an endpoint:

- **home**: Ollama and speaches on the fleet's AI server (`modules/ai-server`, on desktop, tailnet-only, behind the wake-proxy). For the laptop's own tooling. Nothing leaves the fleet.
- **claude**: Claude Code in print mode (`claude -p`, `my.development`). For anything that comes out of a work path.

Which backend is used is decided in this command and nowhere else (`workPaths`), so work content cannot reach the home server through a mistake in another script. Home Manager only.

## Usage

```nix
my.ai = {
  enable = true;
  workPaths = [ "/home/me/Development" ];   # content from here goes to Claude, never home
};
```

```
ai ask "How do I undo a git rebase?"                 # home
journalctl -b -p err | ai ask "What is wrong here?"  # piped input is the material
ai ask --from ~/Development/cloud "Summarise:" <f    # work path: Claude
ai ask --image shot.png "What does this error say?"  # vision model (home only)
echo "Hello" | ai speak
ai transcribe clip.wav
ai backend ~/nix-home                                # prints home
```

## Desktop tools (home backend)

| Keys | Tool |
|---|---|
| Mod+Y | `ai box`: one prompt in the launcher (the last ten prompts are listed for reuse). The model either answers, in the answer window, or runs one of the declared actions |
| Mod+X | `ai text`: a menu for the text you selected or copied, whichever happened last (the menu's first line shows the text; a last line switches to the other one): fix spelling and grammar, translate to English or Swedish, shorten (the result is put on the clipboard and shown in the answer window, as plain text with a line saying it was copied), explain (answer window), read aloud. While something is being read, the menu starts with `Stop reading aloud` |
| Mod+Shift+Y | `ai screen`: drag a region, then explain it (answer window) or copy its text (clipboard and answer window). `ai screen FILE` does the same with an image file |

The **answer window** is a floating terminal (900×600, centred, on Hyprland; an ordinary terminal window elsewhere) titled `AI`: the answer streams in, then is shown as rendered Markdown in a pager; `q` closes it.

These tools act on what you hand them and always use the home backend, also when the selection comes from a work window: using one there is your decision each time.

The menus are options, so a host can add its own or change a default field:

```nix
my.ai.textTools.formal = {
  label = "Make it formal";
  prompt = "Rewrite the text in a formal register. Answer with the text only.";
  # output = "clipboard" (default: copied and shown) | "notification" (copied, only a notification) | "window" | "speech"
};
my.ai.textTools.english.label = "To English";
```

### Actions

What the box may do is declared in Nix, by the module that owns the command:

```nix
my.ai.actions.speaker_voicing = {
  description = "Change how the laptop speakers sound";   # the model matches requests against this
  command = [ "speaker-tuning" "{voicing}" ];             # run directly, no shell
  parameters.voicing.enum = [ "balanced" "detailed" "warm" "off" ];
  # confirm = true;   asks in the launcher before running
};
```

The actions are handed to the model as tools. When it calls one, the server runs it only if the name is declared, every argument is a declared parameter, none is missing, and an `enum` parameter has one of its values; anything else ends in a "Not done" or "Failed" notification. A parameter without `enum` accepts any text, as one argument. The command's output is shown in a notification, or in the answer window when it is long.

Declared today: `lock_screen`, `stop_reading` (`ai quiet`), `explain_failures` (`ai why`) and `system_changes` (`ai changes`) (here), `taildrop_clipboard` (`modules/taildrop`), `deck_board` (`modules/deck`), `agents_status` and `new_agent_task` (`modules/agents`), and per host (`speaker_voicing` on bits).

The box does not run commands itself: every action is a tool of an MCP server, and the box calls it through `fleet`, the MCP client (`modules/fleet-actions`). The actions declared here are served by this user's own server (`~/.config/fleet/servers.json`); the tools of **other hosts** (`my.fleet-actions` there) appear next to them as `<host>_<tool>`, described as "On the host desktop: …". Calling one wakes the host first when it sleeps. `fleet tools` shows everything the box can call.

## The system explains itself (home backend)

```
ai why                      # failed units (system and user) with their status and journal; without any, the errors logged since boot
ai why bluetooth.service    # one unit
ai changes                  # nvd diff of the two newest system generations, then a summary
ai run make test            # the command as usual; when it fails its output is kept
ai explain                  # why the newest failed run failed
rebuild [switch|boot|test]  # `ai run nh os switch`
```

- **`ai run`** runs the command on the terminal through `script`, so it keeps its colours, progress display and password prompt. On success nothing is kept. On failure the output stays in `$XDG_STATE_HOME/ai/runs/` (the ten newest failures) and a notification with an `Explain` button opens the explanation in the answer window; `ai explain` prints it in the terminal. The model gets the last 120 distinct lines and, when nix names one, the end of the failed derivation's `nix log`. The directory the command ran in decides the backend, so a command that failed in a work path is explained by Claude.
- **`rebuild`** is installed when `programs.nh` is on (`modules/general`).
- **Journal review** (`journalReview.enable`): the user timer `ai-journal-review` runs `ai review` daily (`Persistent`, so at the next login after a day off). It takes the error-priority journal lines since the last run plus the failed units, folds repeats, and asks the model for one problem per source with a severity; `medium` and `high` become cards (`<source>: <title>`, labelled). The model can only name sources that are in the material, and the evidence on the card is the journal's own lines, not the model's quotation. A source that got a card is left alone for 30 days (`$XDG_STATE_HOME/ai/review-filed`). When the server does not answer, nothing is recorded and the next run covers the same period. `ai review --dry-run` prints what would be filed.
- The journal is machine-wide and goes to the home server; it holds unit and program messages, not the content of work checkouts.

## The `ai` command

| Verb | Does |
|---|---|
| `ask [options] [PROMPT...]` | The prompt (arguments, then anything piped in) to a model; the answer on stdout |
| `transcribe FILE` | Speech-to-text (speaches) |
| `speak` | Text on stdin to speech (speaches), played with `pw-play` |
| `quiet` | Stop what is being read aloud |
| `backend PATH` | `home` or `claude` for that path |
| `box`, `text`, `screen [IMAGE]` | The Mod+Y, Mod+X and Mod+Shift+Y tools |
| `why [UNIT]`, `changes`, `run CMD...`, `explain`, `review [--dry-run]` | The system explains itself, see below |

`ask` options:

| Option | Meaning |
|---|---|
| `--from PATH` | Where the content comes from. Inside a work path the backend is `claude`; otherwise, and without `--from`, it is `home`. There is no option to choose a backend |
| `--system TEXT` | System prompt |
| `--schema FILE` | JSON schema the answer must match (Ollama's structured output; on the claude backend an instruction in the system prompt) |
| `--image FILE` | An image for the vision model; home backend only |
| `--model NAME` | Another Ollama model than `home.model` |
| `--stream` | Print the answer as it is generated (home backend) |
| `--notify` | A person is waiting: a notification when the server has not answered after 3 s (it is probably waking up) and one when it fails |

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Install `ai` and bind its tools |
| workPaths | list of str | `[ ]` | Directories whose content is work; needs `my.development` (Claude Code) |
| home.llmUrl | str | `https://llm.<domain>` | Ollama. Also read by `my.development` for opencode, whether or not `enable` is set |
| home.voiceUrl | str | `https://voice.<domain>` | speaches |
| home.model | str | `qwen3.5:9b` | Ollama model, called with `think: false` |
| home.visionModel | str | `home.model` | Model for `--image` |
| home.sttModel / ttsModel / ttsVoice | str | as `my.ai-server.voice` | speaches models and voice |
| claude.model | str | `haiku` | Claude model for the small jobs out of a work path |
| actions.\<name\> | `{ description; command; parameters ? { }; confirm ? false; }` (`lib.actionType`) | `{ }` plus what modules declare | What the box may run, see Actions |
| textTools.\<name\>, screenTools.\<name\> | `{ label; prompt ? null; output ? "clipboard"; }` | see above | The menus of `ai text` and `ai screen`. `prompt = null` hands the text on unchanged (read aloud) |
| journalReview.enable | bool | false | The daily journal review; needs `my.deck` |
| journalReview.board | str | (required) | Deck board the cards are filed on |
| journalReview.stack | str | `Backlog` | Stack of that board |
| journalReview.label | str | `health` | Label of the cards; create it once with `deck new-label <board> health 2e7d32` |
| package | package (read-only) | | The `ai` command |

## Notes

- **The wall is about `--from`.** A tool that acts on what the user explicitly hands it (a selection, a screenshot) passes no `--from` and uses the home backend; a feature that reads something by itself (a session transcript, a checkout) must pass the path it reads from.
- **The AI server sleeps.** The first request wakes it through controller's wake-proxy (up to a minute), then the model loads (about 8 s for `qwen3.5:9b`, measured 2026-12-15); a warm answer starts within a second. Requests wait 30 s for the connection.
- **The model is small.** `qwen3.5:9b` picks actions reliably (tested 2026-12-15) but gets facts and arithmetic wrong now and then; the box is for quick questions and desktop actions, not for work that has to be right.
- **Explanations are a first reading, not a diagnosis.** On the tests of 2026-12-15 `ai why` and `ai explain` found the right lines and named the failing thing, but also suggested a unit that does not exist and a cause the log did not support; the journal review judged the same journal differently on two runs. Read the quoted lines, not only the conclusion.
- **Speech-to-text is slow**: 17 s for a two-second clip with the server warm (CPU container, 2026-12-15). Fine for voice notes, not for dictation.
- The claude backend runs with no tools, no MCP servers and no session persistence, in `$XDG_RUNTIME_DIR/ai`; a call takes about 3 s. While it runs, Claude Code lists it as a session in that directory, which `modules/agents` must ignore.
- **Selection or clipboard.** The user service `ai-selection-watch` (two `wl-paste --watch`) notes when each changes, so `ai text` takes the newer one; a selection made long ago does not win over something just copied. Without the service's timestamps the selection wins when it has text.
