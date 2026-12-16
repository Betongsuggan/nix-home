# Voice assistant

The hub of the home voice assistant: Home Assistant with its Assist pipeline, and speech-to-text (Whisper) and text-to-speech (Piper) running next to it as Wyoming services. Room nodes (ESPHome voice satellites such as the Home Assistant Voice Preview Edition) hear the wake word themselves and stream to Home Assistant; the phone app and the browser can talk to it as well.

Plan and decisions: Deck, Projects "Home voice assistant".

## Usage

```nix
my.voice-assistant.enable = true;   # NixOS, on the always-on host (controller)
```

Then, once, by the operator:

1. A public A record for `assistant.<domain>` (certificate) and the name in the host's MagicDNS overrides (`hosts/controller/system.nix`, next to `photos`)
2. Open `https://assistant.<domain>` on the tailnet and create the owner account
3. Settings → Devices & services → Add integration → **Wyoming Protocol**, four times: `127.0.0.1` with ports 10300 (Swedish speech-to-text), 10200 (Swedish voice), 10301 and 10201 (English)
4. Settings → Voice assistants → Add assistant: one named "Svenska" (language Swedish, speech-to-text `faster-whisper` on 10300, text-to-speech `piper` on 10200) and one "English" (10301, 10201). Conversation agent: Home Assistant, until the language model is added
5. Try it: the chat icon at the top right, pick the assistant, hold the microphone

Steps 2-4 are stored in Home Assistant's own state (`/var/lib/hass`), not in this repository. `backupPaths` puts that directory into the host's backup.

## Options

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| enable | bool | false | Home Assistant, Whisper and Piper on this host |
| domain | string | `assistant.<domain>` | FQDN; tailnet sources only |
| port | port | 8123 | Loopback port of Home Assistant |
| languages | attrs | `sv`, `en` | Per Whisper language code: `sttModel`, `voice`, `sttPort`, `ttsPort`. Each language gets its own pair of services |
| backupPaths | list (read-only) | Home Assistant's state directory | For the host's backup |

## Notes

- **Speech models** (measured on controller, Intel N250, 2026-12-16, clips of 3-5 s): Whisper `base` and KB-Whisper `base` answer in about 2 s, the `small` ones in about 9 s. Swedish uses `KBLab/kb-whisper-base` (the National Library's fine-tune), which got test sentences nearly right where stock `base` did not; English uses stock `base`. Greedy decoding (`beamSize = 1`). Models and voices are downloaded on first start into `/var/lib/wyoming`
- **One language per pipeline**: Home Assistant does not switch language inside a pipeline, hence one assistant per language; a room node maps a wake word to each
- **Components** built into Home Assistant here: the default set, `wyoming`, `esphome`, `assist_pipeline`, `ollama`, `mcp`, `music_assistant`, `radio_browser`, `hue`, `shelly`. An integration that is not in the list cannot be added from the UI; add it to `extraComponents`
- Home Assistant is built on the host with this component set (not in the binary cache): the first build takes a while
- Home Assistant listens on loopback only; nginx (`my.reverse-proxy`) serves it with the tailnet allow-list. Automations, scripts and scenes made in the UI are kept in the state directory (`automations.yaml` etc.)

## Not here yet

- The language model (Ollama on desktop) and waking desktop at the wake word
- The speech router that sends listening to desktop's graphics card when it is awake
- The fleet's tools through an MCP gateway
- Room nodes (discovery needs mDNS on the LAN), Music Assistant
