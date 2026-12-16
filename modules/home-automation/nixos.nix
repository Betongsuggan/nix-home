# The home's devices and what they do together, on top of the Home Assistant
# that modules/voice-assistant runs: which device families it can talk to,
# and (as this grows) rooms, scenes and automations declared here instead of
# clicked. See SPEC.md
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.my.home-automation;
in
{
  options.my.home-automation = {
    enable = mkEnableOption "the home's devices and automations in Home Assistant (needs my.voice-assistant on the same host)";

    integrations = mkOption {
      type = types.listOf types.str;
      default = [
        # Lamps, rooms and scenes of the Hue bridge (local API)
        "hue"
        # Shelly plugs: switch and power
        "shelly"
        # The 3D printer (PrusaLink) and the TV (webOS, local pairing)
        "prusalink"
        "webostv"
        # The robot vacuum over its local protocol (device token)
        "xiaomi_miio"
        # Phones: presence and notifications
        "mobile_app"
        # Weather, the hourly electricity price, the Nextcloud calendar
        "smhi"
        "nordpool"
        "caldav"
        # Zigbee sensors arrive over MQTT (Zigbee2MQTT)
        "mqtt"
        "wake_on_lan"
      ];
      description = ''
        Home Assistant integrations built in for the home's devices
        (`services.home-assistant.extraComponents`). Listing one makes it
        available; the device itself is then added in Home Assistant's
        interface, where its pairing secret is kept.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.my.voice-assistant.enable;
        message = "my.home-automation builds on the Home Assistant of my.voice-assistant, which is off on this host";
      }
    ];

    services.home-assistant = {
      # caldav needs urllib3-future, whose test suite fails in nixpkgs 26.05
      # (one gzip test); built without its tests, for Home Assistant's
      # Python packages only
      package = pkgs.home-assistant.override {
        packageOverrides = _: previous: {
          urllib3-future = previous.urllib3-future.overridePythonAttrs (_: {
            doCheck = false;
          });
        };
      };
      extraComponents = cfg.integrations;
      # Lamps that follow the day: colour temperature and brightness by the
      # sun, per room
      customComponents = [ pkgs.home-assistant-custom-components.adaptive_lighting ];
    };
  };
}
