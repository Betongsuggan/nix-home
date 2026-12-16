# Speaker tuning from the vendor's Windows driver (Dolby DAX3 XML), converted
# into a PipeWire filter-chain by speaker-tuning-to-easyeffects. Three steps,
# so the 1.7 GB driver bundle is only needed to produce the small XML output:
#   converter  the tool itself (Python)
#   xml        the tuning XMLs unpacked from the driver download
#   conf       PipeWire conf + .irs for every voicing and the WirePlumber
#              speaker-port hook, laid out for
#              services.pipewire{,.wireplumber}.configPackages
#
# All voicings load as smart filters on the same sink; the hook keeps one
# active, the one named by `speaker-tuning.voicing` in WirePlumber's `filters`
# metadata (saved in its state, so it survives a restart).
{
  lib,
  python3Packages,
  fetchFromGitHub,
  fetchurl,
  runCommand,
  _7zz,
  innoextract,
  lsp-plugins,
  calf,
  # Driver download: { url, hash }
  driver,
  # XML file name inside the driver (the codec's DEV_*_SUBSYS_* file)
  xmlName,
  # PipeWire node name of the speakers' hardware sink
  targetSink,
  # Dolby IEQ voicings to build, and the one active until another is picked
  voicings ? [
    "balanced"
    "detailed"
    "warm"
  ],
  defaultVoicing ? "balanced",
  extraArgs ? [ ],
}:
let
  converter = python3Packages.buildPythonApplication {
    pname = "speaker-tuning-to-easyeffects";
    version = "2026.11.1-unstable-2026-12-03";
    pyproject = true;
    src = fetchFromGitHub {
      owner = "antoinecellerier";
      repo = "speaker-tuning-to-easyeffects";
      rev = "82d121cb9ab301c752bf1644c5054ad5f69da190";
      hash = "sha256-6glexZklTkmjFYGj7vDOtkIcuWpin80LUc8SuyhnKzM=";
    };
    build-system = [ python3Packages.setuptools ];
    dependencies = with python3Packages; [
      numpy
      scipy
      rich
      rich-argparse
      argcomplete
    ];
    makeWrapperArgs = [
      "--prefix PATH : ${
        lib.makeBinPath [
          _7zz
          innoextract
        ]
      }"
    ];
  };

  bundle = fetchurl { inherit (driver) url hash; };

  # The converter unpacks a download's tuning files into the XDG cache; keep
  # only the XMLs
  xml = runCommand "speaker-tuning-xml" { nativeBuildInputs = [ converter ]; } ''
    export HOME=$TMPDIR XDG_CACHE_HOME=$TMPDIR/cache
    dolby_to_pipewire --no-color --list ${bundle} || true
    mkdir -p $out
    find $XDG_CACHE_HOME -name '*.xml' -exec cp {} $out/ \;
    test -e $out/${xmlName} || { echo "${xmlName} not in the driver; found:"; ls $out; exit 1; }
  '';

  lv2 = [
    lsp-plugins
    calf
  ];
in
runCommand "speaker-tuning"
  {
    nativeBuildInputs = [ converter ];
    passthru = {
      inherit converter xml voicings;
      requiredLv2Packages = lv2;
    };
  }
  ''
    export HOME=$TMPDIR
    for voicing in ${lib.escapeShellArgs voicings}; do
      dolby_to_pipewire --no-color --no-activate --no-validate \
        --target-sink ${lib.escapeShellArg targetSink} \
        --speaker-port-hook on \
        --variant "$voicing" \
        --pipewire-confd-dir $out/share/pipewire/pipewire.conf.d \
        --wireplumber-scripts-dir $out/share/wireplumber/scripts \
        --wireplumber-confd-dir $out/share/wireplumber/wireplumber.conf.d \
        ${lib.escapeShellArgs extraArgs} \
        ${xml}/${xmlName}
    done

    # The upstream hook only bypasses for headphones and turns every marked
    # filter back on at the speaker port, which would chain all voicings.
    # Teach it the selected one; any other filter stays bypassed.
    substituteInPlace $out/share/wireplumber/scripts/speaker-tuning-port.lua \
      --replace-fail 'local KEY = "filter.smart.disabled"' \
        'local KEY = "filter.smart.disabled"
    local VOICING = "speaker-tuning.voicing"
    local state = State ("speaker-tuning")
    local state_table = state:load ()

    local function chosen (filter, voicing)
      local name = filter.properties ["filter.smart.name"] or ""
      return name:lower () == "dolby_" .. voicing
    end' \
      --replace-fail 'local selected = selectedSink (metadata_om)' \
        'local selected = selectedSink (metadata_om)
      local voicing = metadata:find (0, VOICING)
      if voicing == nil then
        voicing = state_table [VOICING] or ${builtins.toJSON defaultVoicing}
        metadata:set (0, VOICING, "Spa:String", voicing)
      elseif state_table [VOICING] ~= voicing then
        state_table [VOICING] = voicing
        state:save_after_timeout (state_table)
      end' \
      --replace-fail 'local disable = port ~= nil and port ~= "speaker"' \
        'local disable = (not chosen (filter, voicing) or port ~= nil and port ~= "speaker")'

    cat >> $out/share/wireplumber/scripts/speaker-tuning-port.lua <<'EOF'

    -- `speaker-tuning <voicing>` sets the selection.
    SimpleEventHook {
      name = "speaker-tuning/voicing-changed",
      interests = {
        EventInterest {
          Constraint { "event.type", "=", "metadata-changed" },
          Constraint { "metadata.name", "=", "filters" },
          Constraint { "event.subject.key", "=", "speaker-tuning.voicing" },
        },
      },
      execute = function (event)
        evaluate (event:get_source ())
      end
    }:register ()
    EOF
  ''
