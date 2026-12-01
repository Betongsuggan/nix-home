# Search

[SearXNG](https://docs.searxng.org/), a metasearch engine, for the fleet's browsers. It sends each query to the public engines (DuckDuckGo, Brave, Startpage, Google, ...) on the client's behalf and merges the answers, so those engines see this host's address and no cookies or account. Wraps `services.searx` (native, no container) on a loopback port; the host puts a `my.reverse-proxy` vhost in front.

## Usage

```nix
my.search.enable = true;

my.reverse-proxy = {
  domains = [ config.my.search.domain ];
  vhosts.search = {
    inherit (config.my.search) domain;
    upstream = "http://127.0.0.1:${toString config.my.search.port}";
    extraConfig = inputs.self.lib.tailnet.nginxAllowOnly [ ];
  };
};

# tailnet members resolve the name to this host's tailnet address
my.home-network.controller.headscale.extraDnsRecords = [
  { name = config.my.search.domain; type = "A"; value = "<this host's tailnet IP>"; }
];
```

Browsers opt in per user with `my.firefox.fleetSearch` / `my.chromium.fleetSearch`.

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Run SearXNG |
| domain | string | `lib.search.domain` (`search.<domain>`) | Public name; becomes `server.base_url` |
| port | port | 8890 | Loopback port |
| settings | attrs | { } | Extra SearXNG settings, merged over this module's and upstream's defaults |

## Setup

1. A public A record for `domain` pointing at the host: the reverse proxy issues the certificate over HTTP-01. The vhost itself answers the tailnet only.
2. Deploy, then open `https://<domain>` from a tailnet member and search once.

## Notes

- **No personal data.** Nothing is stored but the generated secret key (`/var/lib/searx-secret/env`, created on first start by `searx-secret.service`; it signs image-proxy URLs and preference links). Nothing here needs to be in the restic set.
- **Settings.** `use_default_settings` plus: bound to loopback, `base_url` from `domain`, `method = GET` (queries in the URL, so history and the back button work), `image_proxy` on (thumbnails are fetched by the host, not the browser), autocomplete through DuckDuckGo, safe search off. The limiter is off: only the tailnet reaches the instance, and the limiter would need valkey.
- **The package comes from nixos-unstable** (`pkgs.unstable.searxng`). The engines are scrapers and rot within months: with the release channel's snapshot (2026-05-16) every general engine failed on the first day (Startpage `get_sc_code` CAPTCHA, DuckDuckGo CAPTCHA, Brave 429, Google answering with no results). When general search goes empty again, bump `nixpkgs-unstable` first.
- **Engines as of the 2026-10-25 package, from the home address:** Google (`google cse`) carries general search. Brave is switched off here: 20 of its 26 results linked to `http:///go/v1/...` (redirect links with the host missing); switch it back on after a bump and check the links. DuckDuckGo answers CAPTCHA and Wikidata "access denied"; they stay enabled and are simply skipped while they refuse. Bing, Mojeek and Qwant were tried and added nothing (no results, or access denied). So general results are in effect Google's, fetched without your cookies or address.
- **Upstream engines block.** Engines rate-limit or CAPTCHA addresses they see too many queries from; the results page lists the engines that did not answer under "Error!". A busy shared address is hit quickly (from an office NAT, DuckDuckGo, Brave and Startpage all refused within two queries during the first test); a home address with a handful of users is normally fine. SearXNG suspends a refusing engine for a while and keeps using the others.
- **Not the AI lab's instance.** `my.ai-server.search` runs its own SearXNG container on desktop, loopback only and with JSON output, for Open WebUI's web search. The two are independent.
- Startup logs `loading engine ahmia failed`, `torch failed` and a `radio browser` init error: engines that need Tor or a missing cache table, harmless.
