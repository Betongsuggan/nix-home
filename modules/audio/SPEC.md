# Audio

Configures PipeWire-based audio with ALSA, PulseAudio compatibility, and WirePlumber. Includes enhanced Bluetooth audio codec support and an optional low-latency mode for gaming.

## Usage

```nix
my.audio = {
  enable = true;
  lowLatency = true;
};
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable sound hardware via PipeWire |
| lowLatency | bool | false | Low-latency mode for gaming (48 kHz, min quantum 64) via nix-gaming's `services.pipewire.lowLatency` |

## Notes

- Enables `rtkit` for real-time scheduling priority.
- Installs `pavucontrol` (volume control GUI) and `libfreeaptx` (aptX codec library).
- WirePlumber is configured with enhanced Bluetooth codecs: SBC, SBC-XQ, AAC, LDAC, aptX, aptX HD, aptX LL, aptX LL Duplex, and aptX Adaptive.
- Low-latency mode delegates to nix-gaming's `pipewireLowLatency` NixOS module (imported by this module): `default.clock.min-quantum = 64` at 48 kHz, `libpipewire-module-rt` (nice -15, rt.prio 88), PulseAudio clients forced to 64/48000 (`pulse.min.req/quantum/frag`) and client `node.latency`. The ALSA-level overrides (`services.pipewire.lowLatency.alsa.*`) stay off: forcing S32LE/rate breaks HDMI sinks. This replaced a hand-written `99-low-latency` block; only the quantum floor is enforced now, the default quantum is PipeWire's.

## Speaker tuning

`my.audio.speakerTuning` turns a laptop vendor's Windows speaker tuning (Dolby DAX3 XML in the audio driver) into a PipeWire filter-chain on the speakers, with [speaker-tuning-to-easyeffects](https://github.com/antoinecellerier/speaker-tuning-to-easyeffects) (`speaker-tuning.nix`, pinned commit). Confirmed devices are listed in its README.

```nix
my.audio.speakerTuning = {
  enable = true;
  driver = {
    url = "https://downloads.frame.work/driver/...driver_bundle....exe";
    hash = "sha256-...";   # nix store prefetch-file <url>
  };
  xmlName = "DEV_0285_SUBSYS_F111000F_PCI_SUBSYS_000FF111.xml";
  targetSink = "alsa_output.pci-0000_00_1f.3.analog-stereo";
  # variant = "balanced";  # or "detailed", "warm"
  # extraArgs = [ "--enable" "dialog" ];
};
```

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| speakerTuning.enable | bool | false | Install the filter |
| speakerTuning.driver.url / .hash | str | (required) | Vendor driver download (.exe/.msi/.zip) and its hash |
| speakerTuning.xmlName | str | (required) | Tuning XML in the driver, named after the codec and subsystem id (`/proc/asound/card*/codec#*`) |
| speakerTuning.targetSink | str | (required) | PipeWire node name of the speakers' sink (`pw-cli ls Node`) |
| speakerTuning.variant | enum | "balanced" | Dolby IEQ voicing: balanced, detailed, warm |
| speakerTuning.extraArgs | list of str | [] | Extra `dolby_to_pipewire` flags, e.g. `--disable mbc`, `--enable virtual-bass` |

- Three derivations: the converter; `xml`, the tuning XMLs unpacked from the driver download (the download is only a build input of this small output, so the multi-GB bundle can be garbage-collected and a converter update doesn't fetch it again); and the conf. Nothing from the driver is committed to the repo.
- The output holds `share/pipewire/pipewire.conf.d/Dolby_<Variant>.{conf,irs}` and the speaker-port hook (`share/wireplumber/{scripts,wireplumber.conf.d}`); it goes into both `services.pipewire.configPackages` and `services.pipewire.wireplumber.configPackages`, and its `passthru.requiredLv2Packages` (LSP, Calf) put the plugins on PipeWire's `LV2_PATH`.
- The filter is a WirePlumber smart filter on `targetSink`: no extra output device, streams to the speakers pass through it. The hook (`--speaker-port-hook on`, since the build can't see the hardware) bypasses it while the sink's active port isn't the speaker, for a headphone jack on the same sink. The conf is `ifexists nofail`: if it can't load, audio stays unprocessed.
- The build runs with `--no-validate` (the plugin check needs a running PipeWire); after a switch, check the chain with `dolby_to_pipewire --doctor` from `passthru.converter`.
- `speaker-tuning on|off|status` sets or clears `filter.smart.disabled` in WirePlumber's `filters` metadata, the switch the hook uses, for comparing by ear. WirePlumber's hook re-evaluates on port changes, so a headphone plug can turn it back on.
