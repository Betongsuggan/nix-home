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
| Mod+X | `ai text`: a menu for the selected text (what is highlighted, else the clipboard): fix spelling and grammar, translate to English or Swedish, shorten (result on the clipboard, with a notification), explain (answer window), read aloud |
| Mod+Shift+Y | `ai screen`: drag a region, then explain it (answer window) or copy its text (clipboard). `ai screen FILE` does the same with an image file |

The **answer window** is a floating terminal (900×600, centred, on Hyprland; an ordinary terminal window elsewhere) titled `AI`: the answer streams in, then is shown as rendered Markdown in a pager; `q` closes it.

These tools act on what you hand them and always use the home backend, also when the selection comes from a work window: using one there is your decision each time.

The menus are options, so a host can add its own or change a default field:

```nix
my.ai.textTools.formal = {
  label = "Make it formal";
  prompt = "Rewrite the text in a formal register. Answer with the text only.";
  # output = "clipboard" (default) | "window" | "speech"
};
my.ai.textTools.english.label = "To English";
```

## The `ai` command

| Verb | Does |
|---|---|
| `ask [options] [PROMPT...]` | The prompt (arguments, then anything piped in) to a model; the answer on stdout |
| `transcribe FILE` | Speech-to-text (speaches) |
| `speak` | Text on stdin to speech (speaches), played with `pw-play` |
| `backend PATH` | `home` or `claude` for that path |
| `text`, `screen [IMAGE]` | The Mod+X and Mod+Shift+Y tools |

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
| textTools.\<name\>, screenTools.\<name\> | `{ label; prompt ? null; output ? "clipboard"; }` | see above | The menus of `ai text` and `ai screen`. `prompt = null` hands the text on unchanged (read aloud) |
| package | package (read-only) | | The `ai` command |

## Notes

- **The wall is about `--from`.** A tool that acts on what the user explicitly hands it (a selection, a screenshot) passes no `--from` and uses the home backend; a feature that reads something by itself (a session transcript, a checkout) must pass the path it reads from.
- **The AI server sleeps.** The first request wakes it through controller's wake-proxy (up to a minute), then the model loads (about 8 s for `qwen3.5:9b`, measured 2026-12-15); a warm answer starts within a second. Requests wait 30 s for the connection.
- **Speech-to-text is slow**: 17 s for a two-second clip with the server warm (CPU container, 2026-12-15). Fine for voice notes, not for dictation.
- The claude backend runs with no tools, no MCP servers and no session persistence, in `$XDG_RUNTIME_DIR/ai`; a call takes about 3 s. While it runs, Claude Code lists it as a session in that directory, which `modules/agents` must ignore.
