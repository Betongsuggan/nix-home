# Voice notes

Talk instead of type: **Mod+Shift+R** starts a recording, Mod+Shift+R again stops it. A minute later the note is in Nextcloud Notes (category `Voice`), cleaned up and titled, and every action item said in it is a card on the Deck **Inbox** board (stack `To do`, label `voice`), linking back to the note. Nothing leaves the fleet: speech-to-text is speaches on the AI server (`modules/ai-server`), the cleanup an Ollama model there, storage Nextcloud on controller.

## Usage

```nix
# hosts/<host>/user-<name>.nix (needs my.deck: its app password and the deck command)
my.voice-notes.enable = true;
```

```
voice-note            toggle recording (what the keybind runs)
voice-note process    send everything queued now
voice-note queue      list what is waiting
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Install `voice-note`, the Mod+Shift+R bind and the retry timer |
| transcription.url | str | `https://voice.<domain>/v1/audio/transcriptions` | OpenAI-compatible speech-to-text endpoint |
| transcription.model | str | `deepdml/faster-whisper-large-v3-turbo-ct2` | A model speaches has pulled (`modules/ai-server`); detects the language itself |
| llm.enable | bool | true | Title, cleanup and action items from Ollama; off files the raw transcript with no cards |
| llm.url | str | `https://llm.<domain>` | Ollama endpoint |
| llm.model | str | `qwen3.5:9b` | An Ollama model the AI server has pulled; called with `think: false` and a JSON schema (structured output) |
| category | str | `Voice` | Notes category (folder) |
| board / stack / label | str | `Inbox` / `To do` / `voice` | Where the action items go; the label must exist on the board |
| package | package (read-only) | the script | For the keybind |

## How it works

1. **Record.** `pw-record` (16 kHz mono WAV) runs as a transient user unit, `voice-note-record`, so it survives the keybind's process; stopping it sends SIGINT, which makes pw-record finish the file. Recordings go to `~/.local/state/voice-notes/queue/<timestamp>.wav`.
2. **Transcribe.** The WAV is posted to speaches. The transcript is saved next to the recording (`.txt`), so a later failure doesn't transcribe again. An empty transcript (silence) drops the recording.
3. **Structure.** Ollama gets the transcript and returns `{title, note, actions[]}` (prompt and schema in `home.nix`): a title of at most eight words, the note as clean Markdown in the spoken language, and only the tasks the speaker actually said. If the model is unreachable or answers off-schema, the first eight words become the title, the raw transcript the note, and there are no cards.
4. **File.** The note goes to the Notes API (`/index.php/apps/notes/api/v1/notes`) with the raw transcript and recording time under it; each action becomes a card with `deck add`. Auth is the `my.deck` app password, read from its secret file into curl's config on a pipe (never in argv).
5. **Clean up and tell.** The recording and transcript are deleted once the note is saved; a notification shows the title and how many tasks were filed.

A step that fails leaves the recording in the queue. `voice-notes-process.service` runs right after each recording and from `voice-notes-process.timer` every 15 minutes (and 2 minutes after login) while anything is queued (`ConditionPathExistsGlob`). The AI server sleeps and is woken by controller's wake-proxy, so the first note after a quiet period takes longer (measured 2026-12-09 with desktop awake: 22 s to transcribe a 10 s clip on the CPU container, 13 s for the LLM step).

## Notes

- Works off the tailnet too: recordings queue up and go out when the endpoints answer again; the "Queued" notification says so.
- The Inbox board was created for this (2026-12-09) with stacks `To do` / `Doing` / `Done` and the `voice` label. Cards are ordinary Deck cards: move them, give them due dates (then they show in the Calendar), or archive them.
- Privacy: audio and text stay on the fleet's hosts; the transcript is kept inside the note, the audio is not kept.
- Phone: not covered yet. Nextcloud's own Notes app syncs the results; recording from the phone would need a share target posting to the same endpoints.
