# Firefox

Configures Firefox with privacy-focused settings, hardware video acceleration, pre-installed extensions, and custom search engines. Automatically sets the VA-API driver based on system GPU configuration.

## Usage

```nix
my.firefox.enable = true;
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable Firefox browser for user |
| fleetSearch | bool | false | Default search engine is the fleet's SearXNG (`lib.search`, see `modules/search`) instead of DuckDuckGo. Tailnet only: off the tailnet nothing answers, use `@ddg` |

## Notes

- Sets `MOZ_ENABLE_WAYLAND=1` for native Wayland support.
- Automatically selects the correct VA-API driver (`radeonsi` for AMD, `iHD`/`i965` for Intel) based on `osConfig.graphics`.
- Pre-installed extensions: Vimium, uBlock Origin, Bitwarden, Privacy Badger, Decentraleyes, ClearURLs, SponsorBlock.
- Default search engine is DuckDuckGo (the fleet's SearXNG with `fleetSearch`), with custom engines for SearXNG (`@sx`, with suggestions), Nix Packages (`@np`), NixOS Wiki (`@nw`), and GitHub (`@gh`).
- Privacy settings include: tracking protection, do-not-track header, restricted cross-origin referrers, first-party-only cookies.
- Performance settings include: disk cache disabled (memory-only, 512 MB), WebRender enabled, session store interval set to 30 seconds.
- Enables `toolkit.legacyUserProfileCustomizations.stylesheets` for Stylix theming support.
- Enables the stylix firefox target for the `default` profile (`profileNames = [ "default" ]`), theming the browser chrome with the base16 palette. Dark mode for page content additionally follows the system `color-scheme=prefer-dark` preference set by the stylix gnome target.
- Downloads: asks where to save, starting in the XDG Downloads folder (`browser.download.dir`/`lastDir` = `xdg.userDirs.download`), so saves don't drift into a second downloads folder.
