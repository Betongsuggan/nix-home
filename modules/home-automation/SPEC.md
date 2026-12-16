| provision.enable | bool | false | Apply the declaration below after every start |
| provision.owner.{name,username,passwordFile,language} | strings | the operator; vault `services/home-assistant/owner-password`; `sv` | The owner account it logs in as, or creates on an empty instance |
| provision.exposeNew | bool | false | Let Home Assistant expose new entities to the assistant by itself |
| provision.exposed / neverExposed | lists of globs | `[ ]` | Entities always / never exposed to the assistant |
| provision.aliases | attrs of lists | `{ }` | Said names per entity |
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
| integrations | list of str | hue, shelly, prusalink, webostv, xiaomi_miio, mobile_app, smhi, nordpool, caldav, mqtt, wake_on_lan | Device families Home Assistant can talk to; each device is then added in its interface |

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
| The owner account; that new entities are not exposed by themselves; which entities the assistant sees and which never; aliases | The speech services and other integrations, the two assistants, the language model's agent and instructions, Music Assistant's own settings | A TV's on-screen pairing, the YouTube Music cookie, a new node's Wi-Fi |

What the declaration does not name is left alone, so exposing something by hand still works; only `neverExposed` overrides a click.

## Adding the devices (once, in Home Assistant: Settings → Devices & services → Add integration)

| Device | Integration | What it asks for |
| --- | --- | --- |
| Hue bridge | Philips Hue | Found by itself or by address 192.168.50.164; press the button on the bridge. Rooms and scenes come along |
| Shelly plugs | Shelly | Address of each plug (registry: `lib.plugs`). **Do not expose `controller`'s plug to the assistant**: it powers this host |
| Printer | PrusaLink | `http://192.168.50.210` and the PrusaLink API key from the printer's menu |
| TV | LG webOS TV | Address 192.168.50.204; accept the pairing on the TV |
| Weather | SMHI | Home location |
| Electricity price | Nord Pool | Price area (SE3 for Stockholm) |
| Calendar | CalDAV | `https://cloud.<domain>/remote.php/dav`, the Nextcloud login name and an app password made for it (Nextcloud → Settings → Security → Devices & sessions) |
| Phones | (the Home Assistant app) | Server `https://assistant.<domain>`; needs the tailnet on the phone |

## Not here yet

- Rooms, scenes and automations declared in Nix, with helpers for the recurring shapes
- The `home` command and the AI box action
- Zigbee (coordinator, Zigbee2MQTT) and the first sensors
- The nightly review that suggests automations
