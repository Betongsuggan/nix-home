# Modes

What is on a host's screen, for the rest of the fleet. Today the module only reports; the modes that switch a host between screens (desk, TV, stream on desktop) are the next step and will name a screen by its model and an audio output by its name, which is what the reports give.

## Usage

```nix
my.modes.enable = true;   # NixOS, on a host with a Hyprland session
```

This adds two tools to the host's MCP server (`modules/fleet-actions`):

| Tool | Reports |
| --- | --- |
| `screens` | Every output of the session on screen: connector, description (make, model, serial), on or off, mode, scale, position |
| `audio_outputs` | The default audio output, every output by name, and each card's output profiles (an HDMI output only exists while its card's profile is active) |

```
fleet call desktop screens
fleet call desktop audio_outputs
```

Both are read-only and take no arguments.

## How it works

- The MCP server runs as the `fleet` system user, which cannot reach a user's compositor or PipeWire. Each tool asks logind whose session is active on `seat0` and runs its report as that user through `sudo`. The sudo rule allows `fleet` exactly the two report programs, without arguments, as the host's Hyprland users and nobody else
- A session only counts when it is in front: with the login prompt or a text console on screen the tools answer that no session is on screen (or sudo refuses the user)
- Hyprland only (`hyprctl monitors all`); audio through `pactl`, so PipeWire's pulse server is needed (`my.audio`)

## Not here yet

- The modes themselves and the `mode` tool
