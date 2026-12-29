# Prusa Connect (on-premise): Prusa's Home Assistant integration for a Prusa
# Connect Local server (github.com/prusa3d/prusa-connect-homeassistant, MIT).
# Not in nixpkgs; it carries its client library in _vendor/, so it needs
# nothing from PyPI. Updates by hand: bump `version` and `hash`.
{
  lib,
  fetchFromGitHub,
  buildHomeAssistantComponent,
}:

buildHomeAssistantComponent rec {
  owner = "prusa3d";
  domain = "prusa_connect";
  version = "0.1.1";

  src = fetchFromGitHub {
    owner = "prusa3d";
    repo = "prusa-connect-homeassistant";
    rev = "v${version}";
    hash = "sha256-M6IbqBPKSflNVPCiGMxTPLg8EBZwPDdigiKRLQqureQ=";
  };

  meta = {
    description = "Prusa Connect (on-premise) integration for Home Assistant";
    homepage = "https://github.com/prusa3d/prusa-connect-homeassistant";
    license = lib.licenses.mit;
  };
}
