# Speaker tuning from the vendor's Windows driver (Dolby DAX3 XML), converted
# into a PipeWire filter-chain by speaker-tuning-to-easyeffects. Three steps,
# so the 1.7 GB driver bundle is only needed to produce the small XML output:
#   converter  the tool itself (Python)
#   xml        the tuning XMLs unpacked from the driver download
#   conf       PipeWire conf + .irs and the WirePlumber speaker-port hook,
#              laid out for services.pipewire{,.wireplumber}.configPackages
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
  variant ? "balanced",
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
runCommand "speaker-tuning-${variant}"
  {
    nativeBuildInputs = [ converter ];
    passthru = {
      inherit converter xml;
      requiredLv2Packages = lv2;
    };
  }
  ''
    export HOME=$TMPDIR
    dolby_to_pipewire --no-color --no-activate --no-validate \
      --target-sink ${lib.escapeShellArg targetSink} \
      --speaker-port-hook on \
      --variant ${variant} \
      --pipewire-confd-dir $out/share/pipewire/pipewire.conf.d \
      --wireplumber-scripts-dir $out/share/wireplumber/scripts \
      --wireplumber-confd-dir $out/share/wireplumber/wireplumber.conf.d \
      ${lib.escapeShellArgs extraArgs} \
      ${xml}/${xmlName}
  ''
