{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  anyUserEnabled = inputs.self.lib.anyHomeUser config (u: u.my.chromium.enable);
  anyUserSearxng = inputs.self.lib.anyHomeUser config (
    u: u.my.chromium.enable && u.my.chromium.fleetSearch
  );
  inherit (inputs.self.lib) search;
in
{
  config = mkIf anyUserEnabled {
    # Chromium takes its default engine from a managed policy only
    # (/etc/chromium/policies); this installs no browser.
    programs.chromium = mkIf anyUserSearxng {
      enable = true;
      defaultSearchProviderEnabled = true;
      defaultSearchProviderSearchURL = "${search.url}/search?q={searchTerms}";
      defaultSearchProviderSuggestURL = "${search.url}/autocompleter?q={searchTerms}";
      extraOpts.DefaultSearchProviderName = "SearXNG";
    };

    # Chromium's Save As dialog goes through xdg-desktop-portal's FileChooser
    # interface. When XDG_CURRENT_DESKTOP=gnome (e.g. niri sets this for screen
    # sharing), the gnome portal handles FileChooser by delegating to Nautilus
    # — which is not installed in this config, so every download is silently
    # cancelled. Force FileChooser to the gtk backend, which has no Nautilus
    # dependency.
    xdg.portal = {
      enable = true;
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      config.common."org.freedesktop.impl.portal.FileChooser" = [ "gtk" ];
    };
  };
}
