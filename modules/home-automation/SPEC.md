# Home automation

The home's devices and what they do together, on top of the Home Assistant that `modules/voice-assistant` runs. Plan and decisions: Deck, Projects "AI-automated home"; work on the **Home** board.

Principles:

- **Home Assistant is the device hub; automations are code.** Devices are paired in Home Assistant's interface (the pairing secrets live in its state). What they do together is declared in this repo and runs without a language model in the loop
- **Three AI roles.** Operator: the voice assistant and the AI box, limited to what is exposed to them. Author: a behaviour described in words becomes a reviewed automation in this module. Observer: a nightly review files suggestions as cards and can change nothing
- **Limits on what a model may touch.** Free: lights, music, scenes, announcements. Ask first: robot vacuum, heat pump, the printer and desktop plugs. Never exposed: the plug that powers the host Home Assistant runs on, anything that locks
- **Home data stays home**: history and sensor data are summarised by the home AI server only

## Usage

```nix
my.home-automation.enable = true;   # NixOS, on the host with my.voice-assistant
```

## Options

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| enable | bool | false | The integrations below in Home Assistant |
| integrations | list of str | hue, shelly, webostv, xiaomi_miio, mobile_app, smhi, nordpool, caldav, mqtt, wake_on_lan | Device families Home Assistant can talk to; each device is then added in its interface. The printers come through the custom component `prusa_connect` (Prusa Connect (on-premise), `prusa-connect-integration.nix`), not this list |
| location | null or `{ latitude; longitude; }` | null | The home, to a town's precision: Home Assistant's location and the SMHI forecast |
| priceArea | null or string | null | Nord Pool price area |
| plugs | attrs name → address | the registry's plugs without this host's | Shelly plugs in Home Assistant |
| automations | attrs of attrs | `{ }` | The home's automations by id, as Home Assistant automations written in Nix |
| sentences | attrs (language → file → content) | `{ }` | More ways of saying what Home Assistant understands by itself (custom sentences: `intents`, `lists`, `expansion_rules`), preferred over the built-in ones; no language model. Rendered to `custom_sentences/` in the state directory; a change restarts Home Assistant |
| announce | function (read-only) | | `announce "text or template"`: the action that says something in the home |
| printer.url / tokenFile | strings | Prusa Connect Local on this host (`my.printing-3d.connect`, loopback) / null | The printers through their server (state, progress, file, temperatures); declared when the token file is set. Replaces the PrusaLink entry, which `ha-provision` then removes |
| provision.enable | bool | false | Apply the declaration below after every start |
| provision.owner.{name,username,passwordFile,language} | strings | the operator; vault `services/home-assistant/owner-password`; `sv` | The owner account it logs in as, or creates on an empty instance |
| provision.exposeNew | bool | false | Let Home Assistant expose new entities to the assistant by itself |
| provision.exposed / neverExposed | lists of globs | `[ ]` | Entities always / never exposed to the assistant |
| provision.aliases | attrs of lists | `{ }` | Said names per entity |
| provision.entries | list of `{ domain; match; steps; }` | `[ ]` | Integrations that have to be set up; created when missing |
| provision.removedEntries | list of `{ domain; match; }` | `[ ]` | Entries deleted when they exist, last and only after everything else went through: how an entry is replaced |
| provision.createEntries | bool | true | Off: missing entries are only reported |
| provision.secrets | attrs of files | `{ }` | Secrets that entry steps name with `{ secret = "…"; }` |
| provision.selects | attrs of str | `{ }` | Dropdown choices of devices (a node's assistant, its wake word), kept at the declared option |
| provision.agents / assistants | lists | `[ ]` | The language model's agents and the voice assistants; unlike entries, kept equal to the declaration. Declared by `modules/voice-assistant` |
| provision.dryRun | bool | false | Only report what would change |

Also installed: the custom integration `adaptive_lighting` (lamps follow the sun).

Home Assistant is built here with one Python package changed: `urllib3-future`, which `caldav` needs, without its test suite (one gzip test fails in nixpkgs 26.05). Home Assistant itself is therefore built on the host rather than fetched; drop the override when nixpkgs builds the package again.

## Declared setup (`provision`)

Home Assistant keeps what is done in its interface in its own state. `provision.enable` runs `ha-provision` after every start of Home Assistant (and when the declaration changes): it logs in as the owner with the password from the vault and applies the declaration through the same API the interface uses. On an instance that has never been set up it creates the owner itself, so an empty `/var/lib/hass` ends up with the declared setup instead of the onboarding wizard.

```nix
my.home-automation.provision = {
  enable = true;
  exposed = [ "calendar.*" "script.play_music" ];    # the assistant may use these
  neverExposed = [ "switch.*controller*" ];         # never, whatever was clicked
  aliases."media_player.kitchen" = [ "köket" ];
};
```

Setting up: `services.home-assistant.owner-password` in the host's vault file has to hold the local password of the owner account (the one made at the first start; login name = `lib.operator.login`). `ha-provision <declaration> --dry-run` prints what would change.

What it covers today, and what it does not:

| Declared | Not yet (still clicked, in the backup) | Cannot be declared |
| --- | --- | --- |
| The owner account; that new entities are not exposed by themselves; which entities the assistant sees and which never; aliases; integrations whose setup is a form: the speech services (Wyoming), the fleet's tools (MCP), the Ollama server, the calendar (CalDAV, password from the vault); the language model's agent (model, instructions, tool sets) and the voice assistants (speech services, agent, language, voice) | Music Assistant's link (its setup ends in a browser login) and its own settings | A TV's on-screen pairing, the YouTube Music cookie, a new node's Wi-Fi |

What the declaration does not name is left alone, so exposing something by hand still works; only `neverExposed` overrides a click.

**Entries.** An integration added in the interface is a "config entry". `provision.entries` lists the ones that have to exist: the integration, what tells an entry apart (`match`: fields of its stored data, such as host and port), and the answers to its setup dialogue (`steps`). A menu page (Home Assistant's `menu` step) is answered with `{ next_step_id = "<option>"; }`. A missing one is created through that dialogue; an existing one is never changed or removed. Whether one exists is read from Home Assistant's own state file, because the API tells an entry's title but not its data, and two services of one kind share a title; for that the job runs as Home Assistant's user. `modules/voice-assistant` contributes its own entries (speech services, the fleet's tools, `llmUrl`). With `createEntries = false` missing entries are only reported: the way to check a declaration against entries made by hand before it may add anything.

**Agents and assistants.** The language model's conversation agent (model, instructions, which tool sets) and the voice assistants (speech services, agent, language, voice, which one is the default) are the opposite of entries: their settings are the point, so they are kept equal to the declaration on every run, and a change made in the interface is put back. Change them in Nix (`my.voice-assistant.agent`, `languages`). `dryRun = true` prints the differences without applying them, which is how a declaration is first brought in line with a setup made by hand.

## Which address to give a connection

- **If the service has a name, use the name** (`https://cloud.<domain>`, `https://music.<domain>`, `https://assistant.<domain>`, `https://llm.<domain>`). It survives the service moving to another host, and it is the only thing that works where a program hands the address on to a browser: Music Assistant and Home Assistant both reuse what they were given in links they show
- **Loopback (`127.0.0.1`) only for what exists only on loopback**: the speech services and the fleet's MCP gateway listen nowhere else, by design, so they have no name
- Never the LAN address: ports other than the proxy's are closed on the LAN side

The name goes through the reverse proxy and its certificate, a dependency loopback does not have; accepted for the sake of one rule. An existing entry is never edited, so an address is changed by declaring the entry with the new one and naming the old one in `provision.removedEntries` (done on controller for the Ollama server: `http://127.0.0.1:11434` → `https://llm.<domain>`).

## Automations

What the home does by itself is written in Nix and runs in Home Assistant with no language model involved: `automations.<id>` holds a Home Assistant automation as an attrset (`triggers`, `conditions`, `actions`, as in its YAML; `id`, `alias` and `mode = "single"` are filled in). The automations of a particular home are in its host's files (`hosts/controller/home.nix`), not in this module.

```nix
my.home-automation.automations.print_finished = {
  alias = "Säg till när en utskrift är klar";
  triggers = [ { trigger = "state"; entity_id = "sensor.prusa_core_one_state"; from = "printing"; to = "finished"; } ];
  actions = [ (config.my.home-automation.announce "Utskriften är klar.") ];
};
```

`announce` is the action for saying something: it calls the script `script.announce`, which speaks the message on every room node (`my.voice-assistant.satellites`) and leaves it as a notice in Home Assistant. Without a node there is only the notice.

An automation taken out of Nix is gone after the rebuild. Ones made in Home Assistant's interface still work (they live in its state) and are the place to try something before it is written here.

## The devices

Declared, set up by `ha-provision` when missing:

| Device | Option | Note |
| --- | --- | --- |
| Weather (SMHI) | `location` | Also Home Assistant's own location (sun times). A town's coordinates are enough |
| Electricity price (Nord Pool) | `priceArea` | `SE3` for Stockholm |
| Shelly plugs | `plugs` | From the registry (`lib.plugs`), without the plug of this host. Their switches are not exposed to the assistant unless `provision.exposed` names them |
| Printers (Prusa Connect Local) | `printer.tokenFile` | An API credential of the server (`pcl_…`), made in its web app under Settings → API credentials with scope operate and a 365-day expiry, renewed yearly (Connect Local mints credentials only for a signed-in session and has no password accounts beside Kanidm, so this cannot be declared; steps in `modules/printing-3d/SPEC.md`); vault key `services/home-assistant/prusa-connect-token` in `controller.yaml`. The setup dialogue is answered from the declaration: server elsewhere, its loopback address, paste a token |
| Calendar (Nextcloud) | `provision.entries` in the host file | App password from the vault |

Not declared yet:

| Device | Why |
| --- | --- |
| TV (LG webOS) | Its pairing is confirmed on the TV's screen: a manual step by nature |
| Robot vacuum | Needs the device token extracted from its app first |
| Phones | The Home Assistant app signs in on the phone (`https://assistant.<domain>`, tailnet on) |

## Not here yet

- Rooms and scenes declared in Nix; helpers for the recurring automation shapes (motion light, button scene, phone notification)
- The `home` command and the AI box action
- Zigbee (coordinator, Zigbee2MQTT) and the first sensors
- The nightly review that suggests automations
