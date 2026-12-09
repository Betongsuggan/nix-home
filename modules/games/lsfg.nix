# lsfg-vk: Lossless Scaling's frame generation on Linux, as an implicit
# Vulkan layer. Installed per user like MangoHud, so Steam's runtime finds
# the layer through the profile's share/vulkan; it only acts in the games a
# profile names. The shaders come from the user's own copy of the Windows
# app (Lossless.dll), found in the Steam library.
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;

let
  cfg = config.my.games;
  toml = pkgs.formats.toml { };
in
{
  config = mkIf (cfg.enable && cfg.lsfg.enable) {
    home.packages = [ cfg.lsfg.package ];

    xdg.configFile."lsfg-vk/conf.toml".source = toml.generate "lsfg-vk.toml" {
      version = 2;
      global = optionalAttrs (cfg.lsfg.dll != null) { inherit (cfg.lsfg) dll; };
      # At least one profile is required; with none configured, one that
      # matches no game keeps the file valid (and Nix's, not the layer's)
      profile =
        if cfg.lsfg.profiles == { } then
          [
            {
              name = "none";
              active_in = [ ];
            }
          ]
        else
          mapAttrsToList (name: p: {
            inherit name;
            active_in = p.activeIn;
            inherit (p) multiplier;
            flow_scale = p.flowScale;
            performance_mode = p.performanceMode;
          }) cfg.lsfg.profiles;
    };
  };
}
