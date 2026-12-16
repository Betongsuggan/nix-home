{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;
let
  cfg = config.my.audio;
  speakerTuning = pkgs.callPackage ./speaker-tuning.nix {
    inherit (cfg.speakerTuning)
      driver
      xmlName
      targetSink
      extraArgs
      ;
    defaultVoicing = cfg.speakerTuning.variant;
  };

  # Picks the voicing (or off) through `speaker-tuning.voicing` in
  # WirePlumber's `filters` metadata; the package's hook applies it and keeps
  # it across restarts. Status names the voicing and whether the hook has it
  # bypassed because the sink isn't on its speaker port.
  speakerTuningToggle = pkgs.writeShellApplication {
    name = "speaker-tuning";
    runtimeInputs = with pkgs; [
      pipewire
      jq
    ];
    text = ''
      voicings="${concatStringsSep " " speakerTuning.voicings}"
      usage="usage: speaker-tuning [${concatStringsSep "|" speakerTuning.voicings}|on|off|status]"
      case "''${1:-status}" in
        on) pw-metadata -n filters 0 speaker-tuning.voicing ${cfg.speakerTuning.variant} >/dev/null ;;
        off) pw-metadata -n filters 0 speaker-tuning.voicing off >/dev/null ;;
        status) ;;
        *)
          if [[ " $voicings " == *" $1 "* ]]; then
            pw-metadata -n filters 0 speaker-tuning.voicing "$1" >/dev/null
          else
            echo "$usage" >&2
            exit 64
          fi
          ;;
      esac
      voicing=$(pw-metadata -n filters 0 speaker-tuning.voicing | sed -n "s/.*value:'\([^']*\)'.*/\1/p")
      [ -n "$voicing" ] || { echo "speaker filter not loaded" >&2; exit 1; }
      if [ "$voicing" = off ]; then
        echo off
        exit 0
      fi
      id=$(pw-dump | jq -r --arg n "effect_input.Dolby_''${voicing^}" '.[] | select(.info.props["node.name"]? == $n) | .id')
      # The hook applies a change a moment after the metadata write
      sleep 0.2
      if [ -n "$id" ] && pw-metadata -n filters "$id" filter.smart.disabled | grep -q "value:'true'"; then
        echo "$voicing (bypassed: not on the speakers)"
      else
        echo "$voicing"
      fi
    '';
  };
in
{
  # nix-gaming's low-latency PipeWire module (min quantum, the RT module,
  # pulse client request/quantum and node latency), maintained upstream
  imports = [ inputs.nix-gaming.nixosModules.pipewireLowLatency ];

  options.my.audio = {
    enable = mkEnableOption "Enable sound hardware";
    lowLatency = mkEnableOption "Low-latency mode for gaming";

    speakerTuning = {
      enable = mkEnableOption "the vendor's Windows speaker tuning as a PipeWire filter on the speakers";
      driver = {
        url = mkOption {
          type = types.str;
          description = "Vendor driver download (.exe/.msi/.zip) holding the Dolby tuning XML";
        };
        hash = mkOption {
          type = types.str;
          description = "Hash of the driver download (`nix store prefetch-file`)";
        };
      };
      xmlName = mkOption {
        type = types.str;
        example = "DEV_0285_SUBSYS_F111000F_PCI_SUBSYS_000FF111.xml";
        description = "Tuning XML in the driver, named after the codec and its subsystem id (/proc/asound/card*/codec#*)";
      };
      targetSink = mkOption {
        type = types.str;
        example = "alsa_output.pci-0000_00_1f.3.analog-stereo";
        description = "PipeWire node name of the speakers' sink (`pw-cli ls Node`); the filter attaches to it";
      };
      variant = mkOption {
        type = types.enum [
          "balanced"
          "detailed"
          "warm"
        ];
        default = "balanced";
        description = "Dolby IEQ voicing active until `speaker-tuning` picks another (all three are built); balanced is Dolby's default";
      };
      extraArgs = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [
          "--enable"
          "dialog"
        ];
        description = "Extra dolby_to_pipewire flags (`--disable`/`--enable` a stage)";
      };
    };
  };

  config = mkIf config.my.audio.enable {
    security.rtkit.enable = true;

    services.pipewire = {
      enable = true;
      alsa = {
        enable = true;
        support32Bit = true;
      };
      wireplumber = {
        enable = true;
        extraConfig.bluetoothEnhancements = {
          "monitor.bluez.properties" = {
            "bluez5.enable-sbc-xq" = true;
            "bluez5.enable-msbc" = true;
            "bluez5.enable-hw-volume" = true;
            "bluez5.codecs" = [
              "sbc"
              "sbc_xq"
              "aac"
              "ldac"
              "aptx"
              "aptx_hd"
              "aptx_ll"
              "aptx_ll_duplex"
              "aptx_adaptive"
            ];
          };
        };
      };
      pulse.enable = true;

      # Filter-chain conf for PipeWire and the speaker-port hook for
      # WirePlumber come from one package; its passthru.requiredLv2Packages
      # (LSP, Calf) reach PipeWire's LV2_PATH through configPackages
      configPackages = optional cfg.speakerTuning.enable speakerTuning;
      wireplumber.configPackages = optional cfg.speakerTuning.enable speakerTuning;

      # nix-gaming's defaults: 48 kHz, quantum 64. Its ALSA-level overrides
      # stay off: forcing S32LE and a rate breaks HDMI sinks
      lowLatency.enable = config.my.audio.lowLatency;
    };

    environment.systemPackages =
      (with pkgs; [
        pavucontrol
        libfreeaptx
      ])
      ++ optional cfg.speakerTuning.enable speakerTuningToggle;

    #hardware.pulseaudio = {
    #  enable = true;
    #  package = pkgs.pulseaudioFull;
    #  #extraModules = [ pkgs.pulseaudio-modules-bt ];
    #  support32Bit = true;
    #  daemon.config = {
    #    default-sample-format = "s24le";
    #    default-sample-rate = "44100";
    #  };
    #};
  };
}
