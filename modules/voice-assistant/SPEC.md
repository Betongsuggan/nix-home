# Voice assistant

The hub of the home voice assistant: Home Assistant with its Assist pipeline, and speech-to-text (Whisper) and text-to-speech (Piper) running next to it as Wyoming services. Room nodes (ESPHome voice satellites such as the Home Assistant Voice Preview Edition) hear the wake word themselves and stream to Home Assistant; the phone app and the browser can talk to it as well.

Plan and decisions: Deck, Projects "Home voice assistant".

## Usage

```nix
my.voice-assistant.enable = true;   # NixOS, on the always-on host (controller)
```

Then, once, by the operator:

1. A public A record for `assistant.<domain>` (certificate) and the name in the host's MagicDNS overrides (`hosts/controller/system.nix`, next to `photos`)
2. Open `https://assistant.<domain>` on the tailnet and create the owner account, **with the operator's Kanidm login name as username** (`birger`) and a password kept in the password manager. Home Assistant insists on a local owner; from then on "Kanidm" on the login page signs in as that same user (see Single sign-on)
3. Settings → Devices & services → Add integration → **Wyoming Protocol**, four times: `127.0.0.1` with ports 10300 (Swedish speech-to-text), 10200 (Swedish voice), 10301 and 10201 (English)
4. Settings → Voice assistants → Add assistant: one named "Svenska" (language Swedish, speech-to-text `faster-whisper` on 10300, text-to-speech `piper` on 10200) and one "English" (10301, 10201); now applied by the declared setup, voices `sv_SE-alma-medium` and `en_US-kristin-medium`. Conversation agent: Home Assistant, until the language model is added
5. Try it: the chat icon at the top right, pick the assistant, hold the microphone

Steps 2-4 are stored in Home Assistant's own state (`/var/lib/hass`), not in this repository. `backupPaths` puts that directory into the host's backup.

## Options

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| enable | bool | false | Home Assistant, Whisper and Piper on this host |
| domain | string | `assistant.<domain>` | FQDN; tailnet sources only |
| port | port | 8123 | Loopback port of Home Assistant |
| languages | attrs | `sv`, `en` | Per Whisper language code: `sttModel`, `voice`, `sttPort`, `ttsPort`. Each language gets its own pair of services. `voiceFiles` (a directory with the voice's `.onnx` and `.onnx.json`) is for a voice the packaged wyoming-piper does not know by name and cannot download: Swedish Alma is fetched this way |
| preferredLanguage | string | `sv` | The language whose assistant is the default |
| agent.name / model / think / tools / instructions | strings, bool, list, lines | `Ollama Conversation` / `gemma4:12b` / false / Assist + fleet / a few lines | The language model's conversation agent, applied by the declared setup |
| languages.<l>.assistant / ttsLanguage | strings | `Svenska`, `sv_SE` / `English`, `en_US` | The assistant's name and the voice's language |
| llmUrl | null or string | null | The Ollama server as Home Assistant reaches it; declared as an entry when `my.home-automation.provision` is on |
| nodes | attrs | `lib.voiceNodes` | Room nodes by name: `address`, `mac`, optional `language` and `wakeWord` (overrides its language's). Everything else about a node follows from this (see Adding a room node) |
| speechRouter.enable | bool | false | Put the speech router in front of each language's speech-to-text |
| speechRouter.remote | string | | Inference URL of the remote `whisper-server` (`my.ai-server.gpuStt` on the machine with the graphics card) |
| speechRouter.remotes | attrs of string | `{ }` | Per language, another inference URL than `remote`: a `whisper-server` with that language's own model (`my.ai-server.gpuStt.languages`) |
| ttsRouter.remotes | attrs of string | `{ }` | Per language, a remote Wyoming text-to-speech service (`host:port`) preferred over this host's Piper when it answers (`my.ai-server.swedishVoice`); see Voices |
| speechRouter.wake | list of str | `[ ]` | Command that wakes the remote's host |
| speechRouter.speakers.enable | bool | false | Work out who is speaking from enrolled voiceprints; `sensor.speaker` in Home Assistant |
| speechRouter.speakers.model / threshold | package / float | 3D-Speaker CAM++ / 0.6 | The speaker-embedding model, and the similarity from which a voice counts as a person's |
| sso.enable | bool | `my.sso.enable` | Log in through Kanidm (community `auth_oidc` integration) |
| sso.clientId | string | `home-assistant` | Kanidm client id; a public client (PKCE), no secret in the vault |
| sso.adminGroup / sso.admins | string / list | `homeassistant_admins` / the operator | Who is a Home Assistant administrator; every other Kanidm person who logs in becomes a regular user |
| music.speakers / defaultSpeaker | attrs / string | `{ }` / null | Said name → Music Assistant media player entity; the one used when none is named and the request does not come from a node that has a `speaker` |
| music.players | attrs (`provider`, `id`, `settings`) | `{ }` | Speakers Music Assistant finds on the network by itself (Google Cast, ...), by a name of your choosing: `provider` (built in and set up), `id` (what it knows the device by; for Cast the Cast UUID), `settings` (default: handed on to Home Assistant). See Adding a Cast speaker |
| music.provision.onlyDeclared | list of string | the providers of `music.players` | Providers of which only declared players stay switched on |
| music.provision.providerSettings | attrs of attrs | `{ }` | Settings of providers by domain, kept as declared (e.g. `heos.ip_address` when mDNS does not find the speaker) |
| music.radioStations | list of str | `[ ]` | Station names told to the language model, so "play Bandit Rock" becomes a radio request |
| music.defaultMix | null or string | null | Playlist (name or URI) for "play some music" |
| music.playCheck.enable / user / board / stack / label / track | bool / string / … | off / - / `nix-home` / `To do` / `health` / a known track | Daily YouTube Music play check with a Deck card on failure; `user` needs `my.deck` |
| music.poTokenServer.enable / image / port | bool / string / port | on with `ytmusic` / upstream image 2.0.2 / 4416 | The token server YouTube Music needs, as a container |
| music.enable | bool | false | Music Assistant on this host |
| music.domain / port / streamPort | string / port / port | `music.<domain>` / 8095 / 8097 | Interface behind the proxy; stream port open on the LAN side |
| music.providers | list of str | radio, podcasts, YouTube Music, Home Assistant, metadata | Providers whose dependencies are installed |
| music.provision.enable / dryRun | bool / bool | false / false | Set Music Assistant up from the declaration after every start (`ma-provision`); dry run only reports |
| music.provision.admin / adminPasswordFile | strings | the operator / vault `services/music-assistant/admin-password` | The admin it logs in as, or creates on an empty instance |
| music.provision.sources | list of str | `[ "radiobrowser" ]` | Sources and plugins set up without any input |
| music.provision.linkHomeAssistant | bool | `my.home-automation.provision.enable` | Link Music Assistant and Home Assistant in both directions when they are not, with access tokens made for it |
| backupPaths | list (read-only) | Home Assistant's state directory | For the host's backup |

## Adding a room node

A node is an ESPHome voice satellite on the home Wi-Fi, e.g. the Home Assistant Voice Preview Edition. Two steps are done by hand, because nothing else is possible; everything after them follows from one registry entry.

By hand:

1. **Wi-Fi.** Power the node and give it the Wi-Fi from the Home Assistant phone app or `https://assistant.<domain>` in Chrome (over Bluetooth). With the stock firmware there is no other way in; a firmware built from this repo with the Wi-Fi credentials from the vault would remove the step and is the plan for when a custom wake word is added. Do **not** accept Home Assistant's "discovered device" offer: the declared setup adds the node
2. **Address.** On the router, make its address a DHCP reservation. Until the router's configuration is in the repo this is a setting on the router

Declared: add the node to the registry (`devices` in `lib/default.nix`):

```nix
kitchen = {
  type = "voice-node";
  description = "Kitchen voice node";
  address = "192.168.50.x";
  mac = "aa:bb:cc:dd:ee:ff";
  # language = "sv";          # which assistant it uses; default: the preferred one
  # wakeWord = "Okay Nabu";   # as the device offers it; default: its language's (languages.<code>.wakeWord)
};
```

A rebuild of this host then:

- lets the node's address through to the vhost (it fetches what it should say from `https://assistant.<domain>`; the LAN's resolver, `my.dns-filter`, answers that name with this host's LAN address)
- adds the node to Home Assistant (an ESPHome entry for its address, port 6053)
- sets its two wake words and the assistant each calls (`select.home_assistant_voice_<last six of the MAC>_assistant` / `_wake_word`, and `_assistant_2` / `_wake_word_2`; the Voice Preview Edition names itself after its MAC): the first slot is the node's own language, the second the next language with a wake word. By default "Hey Jarvis" calls the Swedish assistant and "Hey Mycroft" the English one (`languages.<code>.wakeWord`)
- makes it a player in Music Assistant (`hass_players` takes in the node's media player) and hands that player back to Home Assistant (`expose_player_to_ha`), which is what `music.speakers` names

What stays for the declaration afterwards: the node's name for music (`music.speakers."köket" = "<the Music Assistant player's entity in Home Assistant>"`), which is known once the player exists (Developer tools → States shows it), and `speaker = "köket"` on the node in the registry. With that, a request to play that names no speaker plays on the node that was asked: the play tool takes the speaker of the node whose satellite is busy with the request, and `defaultSpeaker` only when none is (the chat in a browser).

**Waking the AI host at the wake word**: with `speechRouter.wake` set, an automation runs that command the moment any node starts listening, so the host of the language model is waking while the request is still being spoken.

## Music

`music.enable` runs Music Assistant next to Home Assistant, at `music.<domain>` (tailnet only; public A record and MagicDNS override like the other names). Its state (providers, library, playlists) is its own, under `/var/lib/private/music-assistant`, and is in `backupPaths`.

Once, in its interface:

1. Create the admin account on first open
2. Settings → System → Webserver: **Base URL** = `https://music.<domain>`. On automatic it hands out `http://<LAN address>:8095` in login links, a port that is closed from outside this host. Settings → System → Streams: the published IP address has to be this host's LAN address (the players fetch audio from port 8097, open on the LAN side); automatic picked it correctly here
3. Settings → Music providers (sources) and Plugins: add **RadioBrowser**, **Podcasts** (iTunes search, or a feed URL), **YouTube Music** (needs a Premium account; an unofficial provider that breaks at times), and **Home Assistant** (under Plugins; URL `https://assistant.<domain>`, long-lived token from the Home Assistant profile page). Use the public name, not loopback: "sign in with Home Assistant" sends the browser to this URL. The Home Assistant provider is what makes the room nodes appear as players
4. In Home Assistant: Add integration → **Music Assistant** → `http://127.0.0.1:8095`. Its players become media players that the assistant can be asked to play on

**YouTube Music** additionally needs a token server (YouTube's proof-of-origin tokens), which the provider checks at `http://127.0.0.1:4416` before it lets itself be set up. It is not in nixpkgs, so `music.poTokenServer` (on whenever `ytmusic` is among the providers) runs the upstream container image with podman, on loopback, pinned by digest to the version of the yt-dlp plugin in Music Assistant's environment. After a Music Assistant upgrade, check that plugin's version and bump the image with it.

Only providers listed in `music.providers` have their dependencies installed. The package is `pkgs.musicPkgs.music-assistant`, from a pin of its own (flake input `nixpkgs-music`, `overlays/music.nix`); nixpkgs 26.05's 2.8.7 does not build (the tests of its dependency `gql` fail).

### Declared setup

`music.provision.enable` runs `ma-provision` after every start of Music Assistant: it logs in as the admin with the password from the vault (on an instance without users it creates that admin) and applies, through the API the interface uses:

- the addresses Music Assistant hands out (`https://music.<domain>` as base and external URL), kept equal to the declaration
- the sources and plugins in `music.provision.sources`, set up when there is none of that kind; an existing one is left alone
- the link between the two (`linkHomeAssistant`), in both directions and only where it is missing: Music Assistant's Home Assistant plugin, with a long-lived Home Assistant token made for it, and Home Assistant's Music Assistant integration, with a Music Assistant token made for it (that integration asks for a token when no browser is there to log in with). It logs in to Home Assistant as the owner of `my.home-automation.provision`. A Music Assistant token expires after a year; Home Assistant then asks to log in again

It reports sources and plugins that exist without being declared. It also keeps the room nodes as its players (which Home Assistant players it takes in, and that each is handed back to Home Assistant). Not covered: YouTube Music (its login is a cookie pasted by hand, and it expires), and the library, favourites and playlists, which are data and in the backup. The settings file itself cannot be written from Nix: its secrets are encrypted with a key in the state directory.

### Playing by voice

Home Assistant's own play intent finds tracks, albums and artists but no radio stations or podcasts. The module therefore declares the script `script.play_music` (fields: what to play, its kind including `radio` and `podcast`, and the speaker by the name people say, from `music.speakers`; the language model is told entity names but never entity ids, so a field that wants an entity cannot be filled by it), which calls `music_assistant.play_media`. Exposed to the assistant it is a tool of the language model. Once, in the UI: The tool hands the playing on to `script.play_music_start` and does not wait for it: the assistant answers first and the music starts a few seconds later (finding a playlist at YouTube Music takes about five). The model is therefore not told when nothing was found.

**Next, previous, pause, continue, stop, louder, quieter** are sentences Home Assistant recognises itself (automations `music_next` … `music_quieter`, Swedish and English, with or without "kan du" and "tack"), so they act at once and no language model is asked. Nothing is said in answer: the music changing is the answer. They act on the speaker of the node that was asked if it has music, else on a speaker that has, else on the asking one. A phrasing that is not covered still goes to the model: add it to the sentences in `musicControl`.

**Play requests that say what kind of thing they want** are Home Assistant's own sentences too (automation `music_play`), so they work while the language model's host is asleep or hung: "spela (lite) musik" / "play some music" (the `defaultMix`), "spela P3" (each of `radioStations` by name), "spela radio …", "spela podden …", "spela musik av …" / "play music by …". They call the same `script.play_music` as the model and answer "Okej." / "Okay.". A request that names no kind ("spela Kent") still goes to the model, which tells a song from a station. Every trigger sentence that matches fires, so none of these is a bare "spela {…}": it would also fire on "spela nästa låt". Until 2026-12-28 every play request went to the model, and with desktop hung for days "spela lite musik" failed after 60 s every time.

**Timers** are the node's own (it rings by itself, also with Home Assistant away). The module adds the ways people ask for one (`my.home-automation.sentences`, Swedish and English): "sätt/ställ en timer om/på …", "kan du sätta ett alarm om …", "väck mig om …", "timer fem minuter". Without them "sätt en timer **om** tio minuter" matched Home Assistant's delayed-command sentence ("<do something> om <time>"): it acknowledged, set no timer, and ten minutes later ran "sätt en timer" as a command (2026-12-17). A delayed command proper ("släck lampan om fem minuter") still works. There is no alarm at a time of day.

1. In Music Assistant, per player: Settings → Players → the player → **expose to Home Assistant** (browser players are not passed on by default)
2. In Home Assistant: Settings → Voice assistants → Expose: the media players (with a sayable alias each) and the script **Play music**
`music.defaultMix` names the playlist that plays, shuffled, for a request that names nothing ("play some music"): the script then offers the kind `mix`. On controller it is YouTube Music's Supermix, the mix of what the account listens to most, given as a URI (`ytmusic://playlist/<id>`): by name, Music Assistant's search found an unrelated public playlist.

3. The agent's instructions say to use the Play music tool and to answer with one word afterwards (`agent.instructions`, applied by the declared setup); without that the spoken reply talks over the music that has already started

### When YouTube Music stops playing

YouTube Music has no interface for outside players. The provider imitates a browser: a login cookie, the token server, and yt-dlp's solver for the puzzles in YouTube's player code, which YouTube changes every few weeks. Playback then fails ("this media item cannot be played"; `Error solving ... challenge requests` in `journalctl -u music-assistant`) until yt-dlp is newer than the change.

- **Fix**: `nix flake update nixpkgs-music`, rebuild this host. Nothing else in the fleet comes from that input. If the plugin `bgutil-ytdlp-pot-provider` in the new set has another version, bump `music.poTokenServer.image` to match
- **Notice**: `music.playCheck` runs `ytmusic-play-check` daily at 05:30 as `playCheck.user`: it asks the same yt-dlp, solver and token server for the audio of one track (twice, two minutes apart), and on failure files one card on the Deck board (none while one is open) and leaves the unit failed. `systemctl start ytmusic-play-check` runs it now. It does not use the login cookie, so an expired cookie is not caught: that shows as a provider error in Music Assistant, and is fixed by pasting a new cookie

## Speech router

The always-on host can only run a small Whisper model (about 2 s per request, some misheard words). With `speechRouter.enable`, each language's port (10300, 10301) is served by `speech-router` instead, and the local Whisper moves ten ports up (10310, 10311); Home Assistant keeps its entries.

- A request goes to the remote whisper.cpp server when it accepts a connection within 0.4 s: a large model on a graphics card. Measured on desktop (RX 9070 XT, whisper.cpp over Vulkan, large-v3-turbo, 2026-12-16): about 2.2 s per request, nearly all of it the encoder, whatever the quantisation or beam size. So the gain over the local model is accuracy, not speed
- Otherwise the local Whisper answers, and the `wake` command runs in the background (at most every two minutes), so the next request a little later is heard by the better model
- A remote that fails mid-request falls back to the local service for that request
- `journalctl -u speech-router-sv` shows for every request which side heard it, how long it took and the text

## Who is speaking

With `speechRouter.speakers.enable`, the speech router also works out who is speaking. Every request's audio passes through it anyway; a small speaker-embedding model (sherpa-onnx, on this host's CPU, a few hundredths of a second) turns the request into a voiceprint and compares it with the ones people have enrolled. The closest person at or above `threshold` is the speaker, otherwise `unknown`.

- **Home Assistant** is told before the request's text goes back, over a webhook only this host can call: `sensor.speaker` holds the name or `unknown`, with `score` and `heard_at` as attributes. Automations and the model's instructions can read it
- **The model is told** who is speaking (a line at the end of its instructions: "The person speaking is Birger, recognised by voice"), for a request spoken at a node within the last half minute. Not for a typed chat, where the sensor would still hold the last speaker
- **"Vem är jag?"** ("vem är det som pratar", "who am I", "do you recognise me") is answered by Home Assistant itself from the sensor (automation `who_is_speaking`): "Du är Birger." or "Jag känner inte igen din röst." The quickest check that recognition works
- **Enrolling** is the one manual step, since a voice cannot be declared: `sudo speakers enrol <name>` makes the next 8 requests spoken to the assistant that person's voiceprints (say ordinary sentences of a few seconds, from where you usually stand); `sudo speakers list`, `sudo speakers forget <name>`. The voiceprints are in `/var/lib/speech-router/voices` on this host only, and in `backupPaths`
- `journalctl -u speech-router-sv` shows for every request who it took the speaker for and every person's score

It is a convenience for choosing whose calendar or music, **never a proof of identity**: a recording or a similar voice passes. Requests shorter than a second are not judged. The router does not know which room a request came from, so `sensor.speaker` is the last speaker in the home.

Measured so far only with synthetic voices (2026-12-17, 6 sentences enrolled each, 6 short commands tested each): the same voice scored 0.70-0.85, the other enrolled voice at most 0.37, a voice that was not enrolled at most 0.49; all 18 were judged right at 0.6. Real voices across a kitchen will score lower and closer together; the threshold is to be set from the log.

First real use (2026-12-17 on controller, one person enrolled with eight requests, 90 requests judged): 49 recognised at 0.61-0.88; the same person's short commands scored 0.40-0.59 ("Sätt en timer på en minut." 0.52-0.61, "Vad är klockan?" 0.42-0.44), commands that were also misheard 0.31-0.36, and what was certainly not that person (the assistant hearing itself 0.04-0.14, a Piper voice 0.25, silence) 0.25 or less. Controller therefore runs with `threshold = 0.45`; the module's default stays 0.6. Open: how a second real person scores against the first.

## The fleet's tools

With `my.fleet-actions.gateway.enable` on the same host, Home Assistant can call the fleet's MCP tools (desktop's modes and the rest). Once, in the UI: Add integration → **Model Context Protocol** → URL `http://127.0.0.1:8767/mcp`. Then in the Ollama conversation agent's settings, tick the new entry next to Assist under "Control Home Assistant". Tools that ask for a confirmation are not offered to it.

## Single sign-on

Home Assistant has no OIDC login of its own; `auth_oidc` (hass-oidc-auth, from nixpkgs' `home-assistant-custom-components`) adds one and is configured from Nix. The module registers the Kanidm client, the admin group and its members itself (`my.sso`).

- The login page offers "Kanidm" next to the local username and password. A first login creates the Home Assistant user and a person entry; a Kanidm person with the same name as an existing Home Assistant user is linked to it (`automatic_user_linking`), which is how the onboarding owner becomes the operator's SSO account
- Administrator or not comes from the claim `ha_role`, mapped in Kanidm from `sso.adminGroup`. Adding a family member is a person in `my.sso.persons`
- A public client: PKCE instead of a client secret, so nothing goes into the vault
- Tokens are ES256 (Kanidm's default), set explicitly because the integration assumes RS256
- It is a community integration: after a Home Assistant upgrade the SSO button may be broken until the integration follows. The local owner login keeps working; `sso.enable = false` removes the integration

## Adding a Cast speaker

A soundbar, a speaker or a TV with Google Cast is found by Music Assistant on the network once its `chromecast` provider is there. That provider has no list of what it may take in: **every** Cast device it sees becomes a player. So a Cast speaker is declared, and declaring one switches the others off:

```nix
my.voice-assistant.music.players.soundbaren = {
  provider = "chromecast";
  id = "8297455f-4b6e-3479-56aa-bbc156d7735d";   # ssdp_udn in http://<address>:8008/setup/eureka_info
};
```

- `ma-provision` sets the provider up, waits up to a minute for the device to appear, keeps its settings, and switches every other player of that provider off (`provision.onlyDeclared`; a switched-off player also disappears from Home Assistant). The log says which: `player not declared, switched off: …`
- A Cast device that is not Google's own (this soundbar) is shown as a player that only wraps it, under an id Music Assistant makes up (`up…`). It is found by the Cast id among the wrapper's settings, which are named `<cast id>||protocol||<key>`; a Cast-specific setting is declared under that name (`settings."<cast id>||protocol||use_mass_app" = false` falls back to the default Cast receiver if the device refuses Music Assistant's own)
- What stays for the declaration afterwards, as with a room node: the entity Home Assistant gets for it (Developer tools → States), for `music.speakers."<name>"`, and the host's exposure list and aliases
- **The window**: a Cast device that turns up between two runs is a player of Music Assistant until the next run (every start of Music Assistant, every rebuild that changes the declaration). The assistant never reaches it, since what it may use is a list of its own
- Playing in sync with a room node is not possible over plain Cast. Music Assistant can start a Sendspin receiver on a Cast device (`spb_<mac>||protocol||enabled`, experimental, and not every Cast firmware runs it); the node already speaks Sendspin. Not set up yet
- Do not start a second Music Assistant on the home LAN for a test: its Sendspin server finds the room nodes and connects to them (seen 2026-12-18 with a scratch instance on a laptop)

## Adding a HEOS speaker (Denon, Marantz)

The same as a Cast speaker, with `provider = "heos"` and the HEOS player id as `id`. The `heos` provider needs no HEOS account. It is meant to find the speakers by mDNS, but on controller it did not (2026-12-18); it is then given one speaker's address, `music.provision.providerSettings.heos.ip_address`, and finds the others in the same HEOS system from there:

```nix
my.voice-assistant.music.players.koket = {
  provider = "heos";
  id = "1397115356";   # pid in: printf 'heos://player/get_players\r\n' | nc <address> 1255
};
```

- **Onto the Wi-Fi** without the HEOS app (it wants an account): the speaker's WPS button with the router's. The one manual step, since a speaker's Wi-Fi cannot be declared. Then a DHCP reservation on the router (registry: `devices.<name>`)
- **As a room's speaker**: `music.speakers."<the room's name>"` names the speaker's entity, and the node there keeps `speaker = "<the room's name>"`. Music asked for at that node then plays on the speaker, and replies stay on the node's own speaker (unplug an aux cable from the node to the speaker, or the replies play there too)
- **Ducking**: for each node whose `speaker` is not the node itself, the module declares `music_duck_<node>`. While the node listens and answers, its speaker is turned down to 30 % of its level if music is playing. When the node is idle again, the level is put back. A volume command given meanwhile is kept, added as a step to the level from before

## Voices

Each language has a Piper voice on this host, which always answers. Piper's Swedish voices (Lisa, Alma, NST) share one weakness: the words are turned into sounds by espeak's rules, and some come out wrong. With `ttsRouter.remotes.<language>` a router (`tts-router-<language>`) takes the language's port, Piper moves ten ports up, and each request goes to the remote service when it answers within 0.4 s, to Piper otherwise (a remote that did not answer is not asked again for 20 s). For Swedish the remote is Klara on the AI host (`my.ai-server.swedishVoice`).

- Home Assistant sees one service and one voice name (the Piper voice): what a service is and which voices it has is always answered by Piper, so nothing in Home Assistant changes when the remote comes and goes. The remote speaks with its own voice whatever name is asked for
- So the voice differs with the AI host awake or asleep. Timers, "god morgon" and the music sentences are spoken either way
- **Short answers are kept by the router, per voice** (`/var/cache/tts-router-<language>`): what the remote voice has said (up to 20 s, the newest 1000) is played from there the next time the same words are asked for, at once, and also while the remote is away, so "Okej." and "Timer startad" keep the same voice. What Piper says is never kept; another voice on the remote starts from nothing (the router asks the remote which voice it has once a minute). Home Assistant's own speech cache on disk is switched off for this (`tts:` legacy options, carried by a MaryTTS entry that is otherwise unused): it knows one service and one voice name and kept whoever spoke first. In memory it still keeps an answer for a minute
- `journalctl -u tts-router-sv` says for each request which one spoke and how long the first audio took

## Notes

- **Speech models** (measured on controller, Intel N250, 2026-12-16, clips of 3-5 s): Whisper `base` and KB-Whisper `base` answer in about 2 s, the `small` ones in about 9 s. Swedish uses `KBLab/kb-whisper-base` (the National Library's fine-tune), which got test sentences nearly right where stock `base` did not; English uses stock `base`. Greedy decoding (`beamSize = 1`). Models and voices are downloaded on first start into `/var/lib/wyoming`
- **One language per pipeline**: Home Assistant does not switch language inside a pipeline, hence one assistant per language; a room node maps a wake word to each ("Hey Jarvis" Swedish, "Hey Mycroft" English). The Voice Preview Edition has two slots, so a third language would need a third wake word it cannot hold
- **Components** built into Home Assistant here: the default set, `wyoming`, `esphome`, `assist_pipeline`, `ollama`, `mcp`, `music_assistant`, `radio_browser`, `hue`, `shelly`. An integration that is not in the list cannot be added from the UI; add it to `extraComponents`
- Home Assistant is built on the host with this component set (not in the binary cache): the first build takes a while
- Home Assistant listens on loopback only; nginx (`my.reverse-proxy`) serves it with the tailnet allow-list. Automations, scripts and scenes made in the UI are kept in the state directory (`automations.yaml` etc.)

## Not here yet

- Node firmware built from this repo (Wi-Fi from the vault, a custom wake word)
