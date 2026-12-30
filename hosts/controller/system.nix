{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:

let
  inherit (inputs.self.lib) domain;
  self = inputs.self.lib.hosts.controller;
in
{
  imports = [ ./home.nix ];

  users.users.betongsuggan = {
    openssh.authorizedKeys.keys = [
      # Operator's YubiKey (FIDO resident, touch-only). Used during new-host
      # enrollment to SSH in, edit nix-home / nix-vault, and rebuild controller.
      # Kept inline because it's a bootstrap credential, not a tailnet peer.
      # See hosts/controller/SPEC.md for the full flow.
      inputs.self.lib.operator.yubikey.ssh
      # Tailnet peer keys come from lib (lib.sshFrom, the admin mesh).
    ];
  };

  system.stateVersion = "25.11";

  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    kernelModules = [ "kvm-intel" ];

    initrd.availableKernelModules = [
      "xhci_pci"
      "nvme"
      "usb_storage"
      "usbhid"
      "sd_mod"
    ];
  };

  hardware = {
    cpu.intel.updateMicrocode = true;
  };

  i18n.defaultLocale = "en_GB.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "sv_SE.UTF-8";
    LC_IDENTIFICATION = "sv_SE.UTF-8";
    LC_MEASUREMENT = "sv_SE.UTF-8";
    LC_MONETARY = "sv_SE.UTF-8";
    LC_NAME = "sv_SE.UTF-8";
    LC_NUMERIC = "sv_SE.UTF-8";
    LC_PAPER = "sv_SE.UTF-8";
    LC_TELEPHONE = "sv_SE.UTF-8";
    LC_TIME = "sv_SE.UTF-8";
  };

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-uuid/86287dd7-ce44-4bc2-b865-1a008605a68f";
      fsType = "ext4";
    };
    "/boot" = {
      device = "/dev/disk/by-uuid/6C50-0273";
      fsType = "vfat";
      options = [
        "fmask=0077"
        "dmask=0077"
      ];
    };
  };

  swapDevices = [
    { device = "/dev/disk/by-uuid/2aa51e50-2e51-46e9-a67c-4d75a5f3c9ad"; }
  ];

  my.sops = {
    enable = true;
    secretsFile = "${inputs.nix-vault}/secrets/controller.yaml";
  };

  sops.secrets = {
    # The Nextcloud app password of Home Assistant's calendar connection
    "home-assistant-caldav-password".key = "services/home-assistant/caldav-password";
    "vaultwarden-env" = {
      key = "services/vaultwarden-env";
      owner = "vaultwarden";
      mode = "0400";
    };

    "restic-repo-password" = {
      key = "services/restic-repo-password";
      owner = "root";
      mode = "0400";
    };

    "restic-ssh-key" = {
      key = "services/restic-ssh-key";
      owner = "root";
      mode = "0400";
    };

    # First-run admin password for Nextcloud. Read once by
    # `nextcloud-setup.service` during initial install; ignored thereafter
    # (admin password is then stored hashed in the Nextcloud DB).
    "nextcloud-admin-pass" = {
      key = "services/nextcloud-admin-pass";
      owner = "nextcloud";
      mode = "0400";
    };

    # Shared JWT signing secret. The EXACT same value must be entered in
    # Nextcloud's ONLYOFFICE app (admin UI → ONLYOFFICE → "Secret key").
    "onlyoffice-jwt" = {
      key = "services/onlyoffice-jwt";
      owner = "onlyoffice";
      mode = "0400";
    };

    # nginx `include`s this file at config-parse time to define
    # `$secure_link_secret` for OnlyOffice's /cache/files location. The
    # file content is literal nginx syntax (see modules/onlyoffice/SPEC.md).
    # nginx (running as user `nginx`) reads it, hence owner=nginx.
    "onlyoffice-nonce" = {
      key = "services/onlyoffice-nonce";
      owner = "nginx";
      mode = "0400";
    };

    # GF_SECURITY_ADMIN_PASSWORD + GF_SECURITY_SECRET_KEY, read by systemd
    # as Grafana's EnvironmentFile (see modules/monitoring/SPEC.md).
    "grafana-env" = {
      key = "services/grafana-env";
      owner = "root";
      mode = "0400";
    };
  };

  my.home-network = {
    enable = true;
    mode = "controller";

    # Every admin identity in `lib/default.nix` may SSH in as `betongsuggan`
    # (lib.sshFrom's default mesh): new hosts get access by being added to lib
    # and rebuilding controller, with no edit of this file.

    controller = {
      headscaleUser = "birger";

      headscale = {
        users = [ "birger" ];
        # Every tailnet member resolves through the dns-filter below, so the
        # phones are filtered on mobile data too. The flip side: with
        # controller down, tailnet members have no DNS at all (headscale
        # overrides local DNS and tailscale races every listed resolver, so
        # a public fallback here would also leak unfiltered answers).
        nameservers = [ self.tailnetIp ];
        extraDnsRecords =
          # Public A records point at controller's WAN IP so ACME HTTP-01 works.
          # For tailnet members these overrides resolve to controller's tailnet IP
          # instead, so requests reach nginx from a 100.x source and clear the
          # deny-all rule on each vhost.
          map
            (name: {
              name = "${name}.${domain}";
              type = "A";
              value = self.tailnetIp;
            })
            [
              "id"
              "vault"
              "chat"
              "llm"
              "images"
              "voice"
              "cloud"
              "office"
              "dns"
              "grafana"
              "search"
              "photos"
              "assistant"
              "music"
              "atuin"
              "print"
            ]
          ++ [
            # Home-LAN devices, reachable from tailnet peers via the subnet
            # route advertised below. Only DHCP-reserved/static addresses belong
            # here — records against dynamic leases rot silently.
            {
              name = "router.home.${domain}";
              type = "A";
              value = self.lan.gateway;
            }
          ];
        # Auto-approve every registry LAN (home: this host; summer place:
        # island-pi). Trailing @ is headscale policy-v2 username syntax.
        autoApprovedRoutes = lib.mapAttrs' (_: h: lib.nameValuePair h.lan.subnet [ "birger@" ]) (
          lib.filterAttrs (_: h: h ? lan.subnet) inputs.self.lib.hosts
        );
      };
    };
  };

  # Clients dial the embedded DERP relay by address: their only resolver is
  # this host's tailnet IP (nameservers above), which a roaming client reaches
  # through that relay, so looking up its hostname first can never finish.
  my.headscale.derp.ipv4 = self.wan.address;

  # Subnet router: expose the home LAN to tailnet peers. Advertised via
  # `tailscale set` on every daemon start and auto-approved by the headscale
  # policy (autoApprovedRoutes above), so a rebuild is all it takes.
  my.home-network.advertiseRoutes = [ self.lan.subnet ];

  my.emulation-server = {
    enable = true;
    user = "betongsuggan";
    tailnetOnly = true;
    syncthing = {
      devices = inputs.self.lib.allSyncthingDevices;
      # Filter the local instance out of the peer list. This host's syncthing
      # runs as `betongsuggan`, so its lib entry sits at
      # `hosts.controller.users.betongsuggan.syncthing.id`.
      selfSyncthingId = inputs.self.lib.hosts.controller.users.betongsuggan.syncthing.id;
    };
  };

  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  #xdg.portal = {
  #  enable = true;
  #  extraPortals = with pkgs; [
  #    xdg-desktop-portal-gnome
  #    xdg-desktop-portal-gtk
  #  ];
  #  configPackages = [ pkgs.niri-stable ];
  #};

  my.wayland-security.enable = true;

  my.graphics = {
    enable = true;
    intel.enable = true;
  };

  my.audio.enable = true;

  my.network-manager.enable = true;

  networking.networkmanager.ensureProfiles.profiles = {
    enp1s0-static = {
      connection = {
        id = "enp1s0-static";
        type = "ethernet";
        interface-name = self.lan.interface;
        autoconnect = true;
        autoconnect-priority = 100;
      };
      ipv4 = {
        method = "manual";
        address1 = "192.168.50.5/24,192.168.50.1";
        # Controller resolves through its own dns-filter (tailscale then
        # overrides this with MagicDNS, whose global resolver is the same).
        dns = "127.0.0.1;";
      };
      ipv6.method = "auto";
    };
  };

  my.wake-proxy = {
    enable = true;
    targetMac = builtins.head inputs.self.lib.hosts.desktop.wol.macs;
    targetHost = inputs.self.lib.hosts.desktop.tailnetIp;
    ports = [
      11434 # Ollama API
      8081 # Open WebUI
      8188 # ComfyUI
      8000 # Speaches (voice STT + TTS)
    ];
  };

  my.git-server = {
    enable = true;
    repositories = [
      "nix-vault"
      "wow-leveling" # the WoW Forever leveling guide: nix-home flake input `wow-guide`, served at /wow
    ];
    authorizedKeys = inputs.self.lib.allSshKeys ++ [
      # Operator's YubiKey (FIDO resident, touch-only). Kept inline because
      # it's the bootstrap credential used *before* a new host has its own
      # key registered in lib/default.nix. Portable admin credential.
      inputs.self.lib.operator.yubikey.ssh
    ];
  };

  # https://rydback.net/wow/ — the WoW Forever leveling guide, built from the
  # `wow-guide` flake input (overlays/flake-inputs.nix). Public on purpose.
  my.static-sites.sites.wow.package = pkgs.wow-guide;

  my.reverse-proxy =
    let
      # Tailnet-only at the nginx layer. ACME HTTP-01 challenges still work
      # because NixOS places /.well-known/acme-challenge at a
      # higher-precedence location than `/`.
      tailnetOnly = inputs.self.lib.tailnet.nginxAllowOnly [ ];
    in
    {
      enable = true;
      # `rydback.net` and `vpn.rydback.net` are contributed by `home-network` in
      # controller mode (the bootstrap blob endpoint and the headscale upstream
      # respectively); only domains not bundled there are listed here.
      domains = [
        "vault.${domain}"
        # AI lab front doors. Function-named so backend swaps (e.g. Ollama →
        # vLLM) don't force URL churn for clients. Each upstream is the local
        # wake-proxy port; wake-proxy then transparently WoLs home-desktop.
        "chat.${domain}"
        "llm.${domain}"
        "images.${domain}"
        "voice.${domain}"
        "dns.${domain}"
        "grafana.${domain}"
        config.my.search.domain
        config.my.atuin.server.domain
        config.my.printing-3d.connect.domain
      ];
      vhosts.vaultwarden = {
        domain = "vault.${domain}";
        upstream = "http://127.0.0.1:8222";
        extraConfig = tailnetOnly;
      };
      vhosts.chat = {
        domain = "chat.${domain}";
        upstream = "http://127.0.0.1:8081";
        extraConfig = tailnetOnly;
      };
      vhosts.llm = {
        domain = "llm.${domain}";
        upstream = "http://127.0.0.1:11434";
        extraConfig = tailnetOnly;
      };
      vhosts.images = {
        domain = "images.${domain}";
        upstream = "http://127.0.0.1:8188";
        extraConfig = tailnetOnly;
      };
      vhosts.voice = {
        domain = "voice.${domain}";
        upstream = "http://127.0.0.1:8000";
        extraConfig = tailnetOnly;
      };
      # blocky's HTTP API + /metrics (the Grafana dashboard's blocking
      # on/off buttons call it from the browser)
      vhosts.dns = {
        domain = "dns.${domain}";
        upstream = "http://127.0.0.1:${toString config.my.dns-filter.httpPort}";
        extraConfig = tailnetOnly;
      };
      vhosts.grafana = {
        domain = "grafana.${domain}";
        upstream = "http://127.0.0.1:${toString config.my.monitoring.port}";
        extraConfig = tailnetOnly;
      };
      vhosts.atuin = {
        inherit (config.my.atuin.server) domain;
        upstream = "http://127.0.0.1:${toString config.my.atuin.server.port}";
        extraConfig = tailnetOnly;
      };
      vhosts.search = {
        inherit (config.my.search) domain;
        upstream = "http://127.0.0.1:${toString config.my.search.port}";
        extraConfig = tailnetOnly;
      };
      # The printers' web app; uploads from PrusaSlicer and the browser
      # up to the server's own limit (core.api.max_upload_size)
      vhosts.print = {
        inherit (config.my.printing-3d.connect) domain;
        upstream = "http://127.0.0.1:${toString config.my.printing-3d.connect.port}";
        extraConfig = tailnetOnly + "client_max_body_size 200m;\n";
      };
    };

  # Metasearch for the fleet's browsers (modules/search/SPEC.md)
  my.search.enable = true;

  # The printers' server, Prusa Connect Local (modules/printing-3d/SPEC.md):
  # the web app at print.rydback.net, the printers dial this host's LAN address
  my.printing-3d.connect = {
    enable = true;
    printerListener = {
      inherit (self.lan) address interface;
    };
  };

  # Shell-history sync for the fleet (modules/atuin). Registration stays open
  # until the accounts exist, then goes back off
  my.atuin.server = {
    enable = true;
    openRegistration = true;
  };

  # Photo library at photos.rydback.net, tailnet only; the module adds its
  # own vhost. Originals and the database dump are in the restic set below
  # (modules/immich/SPEC.md).
  my.immich.enable = true;

  # The home voice assistant's hub at assistant.rydback.net, tailnet only:
  # Home Assistant with Whisper and Piper in Swedish and English
  # (modules/voice-assistant/SPEC.md)
  # The home's devices and automations (modules/home-automation/SPEC.md)
  my.home-automation = {
    enable = true;
    # Stockholm, to the precision of the city: enough for the forecast and
    # the sun, and nothing that says where the home is
    location = {
      latitude = 59.33;
      longitude = 18.07;
    };
    priceArea = "SE3";
    # The printers through Prusa Connect Local (my.printing-3d.connect below).
    # Declared once its API credential is in the vault (modules/printing-3d/SPEC.md,
    # "Home Assistant token"); until then the PrusaLink entry made earlier stays:
    #   printer.tokenFile = config.sops.secrets."home-assistant-prusa-connect-token".path;
    # What is otherwise clicked in Home Assistant, applied on every start
    provision = {
      enable = true;
      # The language model's server was first entered by its loopback
      # address; replaced by the entry with its name (voice-assistant.llmUrl)
      removedEntries = [
        {
          domain = "ollama";
          match.url = "http://127.0.0.1:11434";
        }
      ];
      # The Nextcloud calendar (and, through it, the task lists)
      entries = [
        rec {
          domain = "caldav";
          match = {
            url = "https://${config.my.nextcloud.domain}/remote.php/dav";
            username = inputs.self.lib.operator.login;
          };
          steps = [
            (
              match
              // {
                password.secret = "caldav-password";
                verify_ssl = true;
              }
            )
          ];
        }
      ];
      secrets.caldav-password = config.sops.secrets."home-assistant-caldav-password".path;
      # Deliberately small: only what the assistant is meant to use
      exposed = [
        # One line per calendar: a new one in Nextcloud stays hidden until
        # it is named here
        "calendar.personal"
        "calendar.contact_birthdays"
        "script.play_music"
        # To-do lists the assistant may read and add to: the household's
        # lists and the Deck inbox
        "todo.shopping_list"
        "todo.tasks"
        "todo.deck_inbox"
        # Read-only facts: the forecast, the electricity price, and how the
        # printer is doing. Only the printer's sensors: its buttons (pause,
        # cancel) stay out of the assistant's reach
        "weather.smhi_*"
        "sensor.nord_pool_*_current_price"
        "sensor.nord_pool_*_next_price"
        "sensor.nord_pool_*_lowest_price"
        "sensor.nord_pool_*_highest_price"
        # The printer is named "Prusa CORE One" in Prusa Connect, so its
        # entities are sensor.prusa_core_one_*
        "sensor.prusa_core_one*"
        # What the plugs measure (never their switches)
        "sensor.*_plug_power"
        "sensor.*_plug_energy"
        "media_player.web_chrome_on_linux"
        # The speakers (Music Assistant's players of them), so "nästa låt",
        # "pausa" and the volume reach what plays there: the Denon in the
        # kitchen and the soundbar. The kitchen node's own player is not: it
        # answers, music plays on the Denon
        "media_player.denon_home_150"
        "media_player.soundbar"
      ];
      # The plug this host is powered through, should it ever be added
      neverExposed = [
        "switch.*controller*"
        # The project boards came in as to-do lists (Deck over CalDAV).
        # Exposed, the assistant could also add and tick cards on them;
        # there is no read-only exposure
        "todo.deck_projects"
        "todo.deck_nix_home"
        "todo.deck_home"
        "todo.deck_de_cloud"
        "todo.deck_ai_lab"
        "todo.deck_cloud_inventory"
        "todo.deck_device_inventory"
        # The kitchen node as a player: music for the kitchen plays on the
        # Denon, and an exposed node player would be a second "kitchen"
        "media_player.home_assistant_voice_096cc1_media_player_2"
      ];
      aliases."media_player.web_chrome_on_linux" = [
        "datorn"
        "computer"
        "laptop"
      ];
      aliases."media_player.denon_home_150" = [
        "köket"
        "kitchen"
      ];
      aliases."media_player.soundbar" = [
        "soundbaren"
        "soundbar"
      ];
    };
  };

  my.voice-assistant = {
    enable = true;
    # Ollama on desktop, by its name (the proxy and the wake-proxy on this
    # host are behind it)
    llmUrl = "https://llm.${domain}";
    # Listening goes to desktop's graphics card whenever desktop answers; a
    # request that finds it asleep is heard here and wakes it for the next
    # Music Assistant at music.rydback.net: radio, podcasts, YouTube Music
    music.enable = true;
    # Its addresses and its login-free sources from the declaration
    music.provision.enable = true;
    # "Play some music" plays YouTube Music's mix of what is listened to most
    # By URI: a search for the name finds other people's playlists first
    music.defaultMix = "ytmusic://playlist/RDTMAK5uy_kset8DisdE7LSD4TNjEVvrKRTmG7a56sY";
    # The names people say → Music Assistant's players in Home Assistant.
    music.speakers."datorn" = "media_player.web_chrome_on_linux";
    # The Denon in the kitchen: music asked for at the kitchen node plays
    # there, and it is turned down while the node answers (music_duck_kitchen)
    music.speakers."köket" = "media_player.denon_home_150";
    music.speakers."soundbaren" = "media_player.soundbar";
    music.defaultSpeaker = "media_player.web_chrome_on_linux";
    # The soundbar under the TV, over Google Cast (found by its Cast UUID;
    # registry: devices.soundbar). Declaring it switches the other Cast
    # devices Music Assistant finds off as players: the TV and a Chromecast.
    music.players.soundbaren = {
      provider = "chromecast";
      id = "8297455f-4b6e-3479-56aa-bbc156d7735d";
    };
    # The Denon Home 150 in the kitchen, over HEOS (by its HEOS player id,
    # `heos://player/get_players` on port 1255; registry:
    # devices.kitchen-speaker). "köket" names it; the node keeps its own
    # speaker for replies
    music.players.koket = {
      provider = "heos";
      id = "1397115356";
    };
    # The HEOS provider is not found by mDNS here (it loaded and saw no
    # speaker, 2026-12-18), so it connects to the Denon by its reserved
    # address
    music.provision.providerSettings.heos.ip_address =
      inputs.self.lib.devices.kitchen-speaker.address;
    music.radioStations = [
      "P1"
      "P2"
      "P3"
      "P4 Stockholm"
      "Bandit Rock"
    ];
    # Told by a card when YouTube has broken playback again
    music.playCheck = {
      enable = true;
      # This host's admin account, which has `deck` (user-betongsuggan.nix)
      user = config.my.fleet-actions.gateway.user;
    };
    # Swedish is spoken by Klara on desktop when it is awake, by this
    # host's Piper voice otherwise
    ttsRouter.remotes.sv = "${inputs.self.lib.tailnet.fqdn "desktop"}:10210";
    speechRouter = {
      enable = true;
      remote = "http://${inputs.self.lib.tailnet.fqdn "desktop"}:8010/inference";
      # Swedish has its own model there (KB-Whisper large)
      remotes.sv = "http://${inputs.self.lib.tailnet.fqdn "desktop"}:8011/inference";
      wake = [ "/run/current-system/sw/bin/wake-desktop" ];
      # Who is speaking, from enrolled voiceprints (`sudo speakers enrol <name>`)
      speakers.enable = true;
      # From the first evening of real use (2026-12-17, one person
      # enrolled, 90 requests): recognised requests scored 0.61-0.88, the
      # same person's short commands ("sätt en timer") 0.40-0.59, and
      # everything that was certainly someone or something else (the
      # assistant's own voice, a synthetic voice, silence) 0.25 or less.
      # In the synthetic test before, a stranger reached 0.49: to be looked
      # at again when a second person is enrolled
      speakers.threshold = 0.45;
    };
  };
  # The fleet's tools (desktop modes and the rest) as one MCP server on
  # loopback, which Home Assistant's MCP integration connects to
  my.fleet-actions.gateway.enable = true;

  # Filtering resolver for the LAN (router hands it out via DHCP, and
  # DNSFilter forces hardcoded-DNS devices through it) and for the tailnet
  # (headscale nameservers above). Lists, client groups and the query log
  # are described in modules/dns-filter/SPEC.md.
  my.dns-filter = {
    enable = true;
    apiUrl = "https://dns.${domain}";
  };

  # Prometheus + Grafana at grafana.rydback.net; dns-filter feeds it its
  # metrics, query log and dashboards.
  my.monitoring = {
    enable = true;
    domain = "grafana.${domain}";
    environmentFile = config.sops.secrets."grafana-env".path;
    # Log in with Kanidm (my.sso client `grafana`); birger gets Admin
    sso.enable = true;
  };

  my.vaultwarden = {
    enable = true;
    domain = "vault.${domain}";
    environmentFile = config.sops.secrets."vaultwarden-env".path;
    # First-run bootstrap: flip to true, rebuild, register operator account at
    # https://vault.rydback.net from a tailnet-connected device, then flip back
    # to false and rebuild. Alternatively, leave false and use /admin (with
    # ADMIN_TOKEN) to invite the first user — the invitation link will land in
    # `journalctl -u vaultwarden` since SMTP isn't configured yet.
    signupsAllowed = false;
  };

  # Browser office suite — file storage shell + collaborative editing
  # backend. See modules/nextcloud/SPEC.md and modules/onlyoffice/SPEC.md.
  my.nextcloud = {
    enable = true;
    domain = "cloud.${domain}";
    adminUser = "betongsuggan";
    adminPassFile = config.sops.secrets."nextcloud-admin-pass".path;
    maxUploadSize = "10G";
    tailnetOnly = true;
    # Log in with Kanidm (my.sso client `nextcloud`); password form stays
    sso.enable = true;
  };

  my.onlyoffice = {
    enable = true;
    domain = "office.${domain}";
    jwtSecretFile = config.sops.secrets."onlyoffice-jwt".path;
    nonceFile = config.sops.secrets."onlyoffice-nonce".path;
    tailnetOnly = true;
  };

  # Identity provider: Kanidm at id.rydback.net, one login for the services
  # on the tailnet. Consumers on this host register their own client
  # (my.nextcloud.sso, my.monitoring.sso); clients for services on other
  # hosts are declared here. See modules/sso/SPEC.md.
  my.sso = {
    enable = true;
    groups = [ "openwebui_admins" ];
    persons.${inputs.self.lib.operator.login}.groups = [ "openwebui_admins" ];
    clients = {
      open-webui = {
        displayName = "Open WebUI";
        redirectUrls = [ "https://chat.${domain}/oauth/oidc/callback" ];
        landing = "https://chat.${domain}/";
        scopes = [
          "openid"
          "profile"
          "email"
          "groups"
        ];
        # Open WebUI reads its role from this claim: everyone who may log
        # in is a user, the admin group also admin (checked last, wins)
        settings.claimMaps.openwebui_role = {
          joinType = "array";
          valuesByGroup = {
            sso_users = [ "user" ];
            openwebui_admins = [ "admin" ];
          };
        };
      };
      vaultwarden = {
        displayName = "Vaultwarden";
        redirectUrls = [ "https://vault.${domain}/identity/connect/oidc-signin" ];
        landing = "https://vault.${domain}/";
      };
    };
  };

  # OnlyOffice docservice defaults to 127.0.0.1:8000, which collides with
  # wake-proxy's 0.0.0.0:8000 (voice tunnel to desktop's Speaches). Move
  # the docservice off 8000 — nginx already proxies to it via the upstream
  # alias, so the change is internal.
  services.onlyoffice.port = 8765;

  # Daily pg_dump for both Nextcloud and OnlyOffice DBs, landing in
  # /var/backups/postgresql. The restic timer below picks this up. Runs at
  # 01:15 by upstream default — leaving the schedule alone so the
  # `services.postgresqlBackup` defaults stay self-documenting.
  services.postgresqlBackup = {
    enable = true;
    databases = [
      "nextcloud"
      "onlyoffice"
      config.services.immich.database.name
      "atuin"
    ];
    location = "/var/backups/postgresql";
  };

  # Interim backup topology until dedicated NAS hardware lands: push restic
  # snapshots over SFTP-on-tailnet to desktop (on-site copy) and
  # island-stationary (off-site, summer house). Each target is an independent
  # repo. See modules/restic-backup/SPEC.md for the secrets model and DR plan.
  my.restic-backup = {
    enable = true;
    paths = [
      "/var/lib/vaultwarden"
      "/var/lib/headscale"
      "/var/lib/git/nix-vault.git"
      "/var/lib/git/wow-leveling.git"
      "/var/lib/emulation"
      "/var/lib/nextcloud"
      "/var/backups/postgresql"
      "/var/backups/kanidm"
    ]
    ++ config.my.immich.backupPaths
    ++ config.my.voice-assistant.backupPaths
    ++ config.my.printing-3d.connect.backupPaths;
    excludes = [
      "**/.cache/**"
      "**/.thumbnails/**"
    ]
    ++ config.my.immich.backupExcludes;
    # Shift off the default `daily` (= 00:00) so this runs *after*
    # postgresqlBackup's default 01:15 dump — picking up today's dump
    # rather than yesterday's. 30-minute headroom for pg_dump to finish.
    timerOnCalendar = "*-*-* 01:45:00";
    passwordFile = config.sops.secrets."restic-repo-password".path;
    sshKeyFile = config.sops.secrets."restic-ssh-key".path;
    targets = {
      desktop = {
        sftpUser = "restic-controller";
      };
      island-stationary = {
        sftpUser = "restic-controller";
      };
    };
  };

  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };

  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
    HandleSuspendKey = "ignore";
    HandleHibernateKey = "ignore";
    IdleAction = "ignore";
  };
}
