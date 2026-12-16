# Modes

Which screen, sound and session a host uses, switched by name from anywhere in the fleet. A mode says which declared screens are on, which audio output is the default and whose session is in front. The module also reports the screens and audio outputs, which is where the names in a declaration come from.

Everything is offered as tools of the host's MCP server (`modules/fleet-actions`), so the AI box on any host, `fleet call` and Claude Code can use it.

## Usage

```nix
# NixOS, on a host whose users run Hyprland
my.modes = {
  enable = true;
  # The screens the modes switch between: a connector, or the start of the
  # description the `screens` tool prints (follows the screen to another port)
  screens = {
    monitor = "Dell Inc. AW3425DW";
    tv = "LG Electronics LG TV";
  };
  modes = {
    desk = {
      description = "the ultrawide monitor at the desk with the desk speakers";
      screens = [ "monitor" ];          # on; the other declared screens go off
      audio = "alsa_output.usb-…";      # sink name from `audio_outputs`
      user = "betongsuggan";            # whose session, unless the caller names one; unset = whoever is on screen
    };
    stream = {
      description = "the virtual display, for Moonlight";
      user = "gamer";
      users = [ "gamer" ];              # whose sessions it may be applied in
      commands = [ [ "prepare-streaming-session" ] ];   # run in the session
      leave = [ [ "restore-monitors" ] ];               # run when another mode replaces it
    };
  };
};
```

| Tool | Does |
| --- | --- |
| `mode` (`mode`, `user`) | Applies a mode. `user` is `default` or one of the host's session users |
| `mode_status` | The current mode and session, and any mode waiting for a login |
| `screens` | Every output of the session on screen: connector, description (make, model, serial), on or off, mode, scale, position |
| `audio_outputs` | The default audio output, every output by name, and each card's stereo output profiles (an HDMI output only exists while its card's profile is active) |

```
fleet call desktop mode mode=tv user=default
fleet call desktop mode mode=desk user=gamer
fleet call desktop mode_status
mode tv            # at the host itself; `mode` alone prints the status
```

## How it works

- **Applying a mode** (`host-mode`, as root through one sudo rule for `fleet` and the session users): the mode and user are checked against the declaration; the mode being left runs its `leave` commands in the session it was applied in; the target user's session on `seat0` is brought to the front (`loginctl activate`); then `mode-session` runs as that user
- **In the session** (`mode-session`): every wanted screen is looked up first, and if one is not connected nothing changes. If a wanted screen is off, the Hyprland config is reloaded (the only way a screen gets its declared mode, HDR, VRR and scale back), which briefly turns every screen on; then the other declared screens are disabled. The workspaces with windows on the screens that go off are moved to the first wanted screen first, so the windows follow the picture (left to itself Hyprland hands them to the first output it knows, which on desktop is the invisible streaming display). Screens that are not declared (a virtual streaming output, a dummy connector) are never touched. Then the audio output becomes the default, if it exists at that moment, and the mode's `commands` run
- **A user who is not logged in**: the mode is remembered in `/run/host-mode/pending-<user>`, a free console with a login prompt is put in front, and the user unit `host-mode-pending` applies the mode when their graphical session starts. Nobody is logged in automatically
- **Reports**: the MCP server runs as `fleet`, which cannot reach a user's compositor or PipeWire. `screens` and `audio_outputs` ask logind whose session is active and run as that user through sudo; that rule allows exactly the two report programs, without arguments, as the session users
- State is in `/run/host-mode` and is gone after a reboot, when every session starts from its declared layout again
- Hyprland only; audio through `pactl` (PipeWire's pulse server, `my.audio`)

## Known gaps

- Anything else that reloads the Hyprland config turns every screen back on while the recorded mode stays. `my.modes.reapply` is the command that puts the current mode's screens back (screens only, in the session the mode was applied in); desktop runs it after Sunshine's restore (`my.game-streaming.server.afterRestore`). A manual `hyprctl reload` or a Home Manager switch still needs the mode applied again
- A mode's audio output that is absent when the mode is applied (a TV that registers its audio late) is reported and skipped, not retried
