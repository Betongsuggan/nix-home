{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

{
  options.my.firefox = {
    enable = mkEnableOption "Enable Firefox browser for user";

    fleetSearch = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Make the fleet's SearXNG (`lib.search`, tailnet only) the default
        search engine instead of DuckDuckGo. Without the tailnet nothing
        answers; DuckDuckGo stays available as `@ddg`.
      '';
    };
  };

  config = mkIf config.my.firefox.enable {

    home.sessionVariables = {
      MOZ_ENABLE_WAYLAND = "1";
    };

    stylix.targets.firefox = {
      enable = true;
      profileNames = [ "default" ];
      # Theme the browser chrome with the base16 palette (via the Firefox
      # Color extension); without this the target only sets fonts and
      # reader-mode colors
      colorTheme.enable = true;
    };

    # Stylix's colorTheme manages the Firefox Color extension's settings
    # declaratively; home-manager requires acknowledging that they are
    # overwritten on activation
    programs.firefox.profiles.default.extensions.settings."FirefoxColor@mozilla.com".force = true;
    programs.firefox = {
      enable = true;
      # Keep the pre-26.05 profile location — existing profiles live in
      # ~/.mozilla/firefox and migrating to the XDG path would require moving
      # the directory by hand on every host.
      configPath = ".mozilla/firefox";
      profiles.default = {
        extensions.packages = with pkgs.nur.repos.rycee.firefox-addons; [
          vimium
          ublock-origin
          bitwarden
          privacy-badger
          decentraleyes
          clearurls
          sponsorblock
        ];

        settings = {
          # Enable custom stylesheets for Stylix theming
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;

          # Hardware acceleration
          "media.ffmpeg.vaapi.enabled" = true;
          "media.ffvpx.enabled" = true;
          "media.av1.enabled" = true;
          "gfx.webrender.all" = true;

          # Privacy & Security
          "privacy.trackingprotection.enabled" = true;
          "privacy.trackingprotection.socialtracking.enabled" = true;
          "privacy.donottrackheader.enabled" = true;
          "browser.send_pings" = false;
          "browser.urlbar.speculativeConnect.enabled" = false;
          "dom.event.clipboardevents.enabled" = true;
          "dom.allow_cut_copy" = true;
          "media.navigator.enabled" = true;
          "media.peerconnection.enabled" = true;
          "network.cookie.cookieBehavior" = 1;
          "network.http.referer.XOriginPolicy" = 2;
          "network.http.referer.XOriginTrimmingPolicy" = 2;

          # Performance
          "browser.cache.disk.enable" = false;
          "browser.cache.memory.enable" = true;
          "browser.cache.memory.capacity" = 524288;
          "browser.sessionstore.interval" = 30000;

          # UI/UX improvements
          # Ask where to save, starting in the XDG Downloads folder
          "browser.download.useDownloadDir" = false;
          "browser.download.folderList" = 2;
          "browser.download.dir" = config.xdg.userDirs.download;
          "browser.download.lastDir" = config.xdg.userDirs.download;
          "browser.urlbar.suggest.quicksuggest.sponsored" = false;
          "browser.urlbar.suggest.quicksuggest.nonsponsored" = false;
          "browser.newtabpage.activity-stream.showSponsored" = false;
          "browser.newtabpage.activity-stream.showSponsoredTopSites" = false;
          "extensions.pocket.enabled" = false;
          "browser.toolbars.bookmarks.visibility" = "always";

          # Smooth scrolling
          "general.smoothScroll" = true;
          "mousewheel.default.delta_multiplier_y" = 80;
        };

        search = {
          force = true;
          default = if config.my.firefox.fleetSearch then "SearXNG" else "ddg";
          engines = {
            "SearXNG" = {
              urls = [
                { template = "${inputs.self.lib.search.url}/search?q={searchTerms}"; }
                {
                  template = "${inputs.self.lib.search.url}/autocompleter?q={searchTerms}";
                  type = "application/x-suggestions+json";
                }
              ];
              icon = "${inputs.self.lib.search.url}/favicon.ico";
              definedAliases = [ "@sx" ];
            };
            "Nix Packages" = {
              urls = [
                {
                  template = "https://search.nixos.org/packages";
                  params = [
                    {
                      name = "type";
                      value = "packages";
                    }
                    {
                      name = "query";
                      value = "{searchTerms}";
                    }
                  ];
                }
              ];
              icon = "''${pkgs.nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake.svg";
              definedAliases = [ "@np" ];
            };
            "NixOS Wiki" = {
              urls = [
                {
                  template = "https://wiki.nixos.org/w/index.php?search={searchTerms}";
                }
              ];
              icon = "https://wiki.nixos.org/favicon.ico";
              definedAliases = [ "@nw" ];
            };
            "GitHub" = {
              urls = [ { template = "https://github.com/search?q={searchTerms}"; } ];
              icon = "https://github.com/favicon.ico";
              definedAliases = [ "@gh" ];
            };
          };
        };
      };
    };
  };
}
