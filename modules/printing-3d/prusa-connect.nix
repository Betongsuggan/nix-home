# Prusa Connect Local: Prusa Connect run on our own machine (a public beta,
# github.com/prusa3d/prusa-connect). One static Go binary with the web app
# built in; the state is SQLite.
#
# Upstream's release binary, because the source needs Go 1.27.5 and the
# nixpkgs pin has 1.27.4, and its web app needs a pnpm build on top. Once
# nixpkgs has the Go version, build it with buildGoModule from the release's
# source tarball instead. Updates are by hand: bump `version` and `hash` (the
# line for prusa_connect_amd64 in the release's SHA256SUMS), and read the
# release notes first: 0.x releases may change the configuration and the API.
{
  lib,
  stdenvNoCC,
  fetchurl,
}:

stdenvNoCC.mkDerivation rec {
  pname = "prusa-connect";
  version = "0.1.0-beta.4";

  src = fetchurl {
    url = "https://github.com/prusa3d/prusa-connect/releases/download/v${version}/prusa_connect_amd64";
    hash = "sha256-+YBjIlbAeaj5GVUzi8CCzfEikDC//F141yFng/hmaoE=";
  };

  dontUnpack = true;

  # Statically linked (pure-Go SQLite), so nothing to patch
  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/prusa-connect
    runHook postInstall
  '';

  meta = {
    description = "Local server for Prusa 3D printers (Prusa Connect, self-hosted)";
    homepage = "https://github.com/prusa3d/prusa-connect";
    # OCL v1.1 with the Micro, NoSaaS and SWAtt add-ons: free for home use
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "prusa-connect";
  };
}
