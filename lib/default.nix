{ lib }:

let
  domain = "rydback.net";
  baseDomain = "ts.${domain}";

  # The household: the people who use the home's services besides the
  # operator, and what they share. Kept as data (household.json) because the
  # `household` command writes it (modules/household); everything else about
  # a person follows from it: their login at the identity provider, their
  # Nextcloud account, the shared calendar and lists.
  household = builtins.fromJSON (builtins.readFile ./household.json);

  # The person operating the fleet
  operator = {
    # Login name and display name at the identity provider (modules/sso) and
    # the Nextcloud account; the Linux accounts below are separate
    login = "birger";
    displayName = "Birger Rydback";
    email = "rydback@gmail.com";
    yubikey = {
      # FIDO resident SSH key (touch-only): the bootstrap credential used to
      # reach controller before a new host has keys of its own
      ssh = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAII8ur6g8BqxDaC2/PQngQa/eEBHT7RrDtukpiacTByKaAAAADXNzaDpuaXgtdmF1bHQ= yubikey-bootstrap";
      # age recipient of the same YubiKey, the admin recipient in nix-vault
      ageRecipient = "age1yubikey1qtzynkrvd7yxa8zvnx2jd036uvklyvzmsfmq8zhpqppr3g6phfvlwc6lyd3";
      # age-plugin-yubikey identity stub (`age-plugin-yubikey --identity`):
      # names the YubiKey slot, holds no key material. Written to the sops
      # keys.txt of every vault editor (modules/sops/home.nix).
      ageIdentity = "AGE-PLUGIN-YUBIKEY-1AGVAZQYZ7KZ95KSQWM48G";
    };
  };

  # One entry per directory under hosts/; flake.nix builds a
  # nixosConfiguration for each (lib/mk-host.nix). Optional fields default to:
  #   system = "x86_64-linux";
  #   hostName = <attribute name>;  (also the host's tailnet name)
  # A host that can be woken has `wol = { macs = [ ... ]; relay = <host>; }`:
  # the relay sits on its LAN and sends a magic packet to every MAC listed.
  hostEntries = {
    bits = {
      hostName = "bits-nixos";
      tailnetIp = "100.64.0.1";
      addresses = [ "bits" ];
      ssh.host = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILcnHOXC9oIhImCClI4g+TpRtEUTf3l2V7U3JQOtId/i root@bits-nixos";
      users.birgerrydback = {
        # Fleet logins use the `bits` key; `id_rsa` is the GitHub identity
        sshIdentities = [ "bits" ];
        syncthing.id = "O6CQT6T-QUDEZ3C-LPG6NY5-E6VLNWN-SBAQISQ-GPE4HXK-PHJQL33-RMOQZQ6";
        ssh = {
          bits = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQC67mvs+2WPmMHch87LUxKBhJkc71RK5ErZYmB536OeMoiu1zi+p+XkoVrynW8BwZeGP5plbc0opgh10NqAWXGNaKWQOddDJ2e1DwkX1McbexkRqs3Q7ycUbR1VDbiXn9o9Qd8ve/YbT6gG+9eAL92BBPRPkFpeXd9J5Rf6DxJxrMFtx9g6rXK0ehF+Rte+xOwWuT7dcazZwEZ563LJuNvAVoodd8kzPnikTNNw6z9iUfULC+WN5TjuxTsME+HrAuClqvWtSLkzhF1lmzgZbHEyPwL16nhZ/dkPAUbxON0YvFLjF5VTDfzrpk8hjAIWX0CiIw4gwo9M5LJInQlabmM+yecs8dDjjzEGuJAH9l5znoz026nPdxPgS0jp6QNtY4e5Mr8d64B72vDHotBRsyMDnQpIb36KIE52LroHnt7tjgRUo/YDoDmpUB8KuVLSibAoBfGW3CqP5Vv35VXnb/275xirAkjyzWTpUxc6pGkltZ+zv5vFFXno2L0HNTDxy08= birgerrydback@bits-nixos";
          id_rsa = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCrFmjA+/q8wFK4Y/LqAH3y5Zl5uEr8jpgZqV5nTwhkc9qPVQPyTAHyFRdgmhe5IFPu2phuDoAJiHBAGiWfMJrDtDF5/g7Fa7Y6bvx69OmB8Hs+GpCiPXvjl+T8QoHmLuUzW2chIsefRqQc5K3B0YrBqlbA/uB2fkqFHqi8Fnj9Lg809IpaqwngXSWGHZczPF3JMGIIa2sjkHCVk3jvECtURdcj+omFeh9Skm/zqTIYyM160YmFwkpxS8cDfgu2A1WMrVzFmP0jRZ6eidWGduDmsVl6er7Rrx0sI0HrzAV6xOIphRQkeNwkHsrVsPSyYRdByTyjmiRWS7n1KRf4tl5xiJaidqwoQjGBbYW4Nxek9CUhE+UyQv6Za6yS0Tlw4vnanPcyEtusMPfjxEIBZN8Xg6FuXJpkfD4Tbb8ioQ/JLVnbrkYf6pcs//ZbCDR7wD6NX70I6DVMAsSd2IqaLDnkCSqPNpcSxFbzqQxgfE8ZbwgFYU3lLoIdMzpu5kp1sP0= birgerrydback@nixos";
        };
      };
    };

    controller = {
      tailnetIp = "100.64.0.2";
      # The home connection's public address (static with the ISP); what the
      # public A records of `domain` point at
      wan.address = "84.216.118.3";
      lan = {
        interface = "enp1s0";
        subnet = "192.168.50.0/24";
        gateway = "192.168.50.1";
        address = "192.168.50.5"; # DHCP reservation; NTP for the plugs (shelly-plug)
      };
      addresses = [
        "192.168.50.5"
        "rydback.net"
        "controller"
      ];
      ssh.host = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBGf64nW+ZcG2TfzvS4Ql2yJD2/gNpNsRcUQrK0jNKb9 root@controller";
      # The smart plug between the wall and this host (devices.<name>)
      plug = "controller";
      users = {
        betongsuggan = {
          syncthing.id = "4AUKVSW-5SDSOZS-WLDB5LE-YJAVG3C-YMABN52-HEQTHJP-PCBEVCC-EEWM6AH";
          ssh.id_ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAR/t68PUZdYs0cECO0yPuywEBvFJQAGVMp4t6IkZIRz rydback@gmail.com";
        };
        restic = {
          ssh.id_ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEpk7NPFSW1LjC9gB89bQuS3QwpoKYotzb3RJGd3cvgE restic@controller";
        };
      };
    };

    island-stationary = {
      tailnetIp = "100.64.0.4";
      addresses = [ "island-stationary" ];
      # Woken from island-pi: `ssh island-pi wake-island-stationary`. Both
      # NICs get the packet: the host runs on Wi-Fi (wake-on-WLAN from
      # suspend, my.network-manager.wakeOnWlan); eth0 wakes it when cabled
      wol = {
        macs = [
          "bc:a8:a6:7a:3d:52" # wlan0, Intel Wireless 3165
          "e0:d5:5e:2b:06:d6" # eth0
        ];
        relay = "island-pi";
      };
      ssh.host = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFadvK7ZRpD4sA+aHutNTz9c6AP8KWWjcSfbKRDmI+Ow root@island-stationary";
      users.betongsuggan = {
        # The FIDO resident key works before /run/secrets exists (onboarding)
        sshIdentities = [
          "id_rsa"
          "id_ed25519_sk_rk_nix-vault"
        ];
        ssh.id_rsa = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDCOlpUl/qIipCBKP3Opoo+FxrsfX0zoh/5LrkVso1qlH2AWj3IDEHnoWpibqxtDYhU5J7CTJzvhh6AuIZLTb2plB/bu6hrh7y2/Sm3nkvOt1qZgXU4PERVjEOCu4hZQpHXpPtnNL0xYwr/bQ8eaz6f5oio2jn8xNo5YVv8jLjZSNHbPX/rcfuQz9xsAGNafOfpmM0+0ZjFlgpj/J791VhuM7w4XrJ6zzUYYqXvpo3mA49vpr/R2v1hktQmo0gCoIwQISLH8henuGCgaL51eCjze6mMygb37SjI/3nORoYNy2mxt25Twktpj20oc95HUB9aiUEn/pOoJVCaEVLugvu1IBbpwgfeP2Ymy6N2MyZ5daGlhUujOYg0LGHXFyvIC5db9P04MoaUPZMg9/4E+PagHKy11bKheWvNNkizFjo2FXil4tYf/0/wxWiSXzlPpRdROgGItTXrTtFcuDfooEtbjignxtB4EdIo32KC2VZ2a217PLdfbDhabSu2/Ogh503ZnKDQl8TV1kpFoyg7QkE3TBblrGWozrHUD66UypS8fU5UcpULXQyhKkZusgZ41td+97sbsQESqnSy8jOl+yFSg0gdiaLSfUaCOX+ybDNdSJJsFhPDJsQfV8f5/ZpyCFw9nwt2wZ8kf5eB2RQ6x8bg8tfOQZ3o32RaqzD5pJLTzw== rydback@gmail.com";
      };
    };

    island-pi = {
      system = "aarch64-linux";
      tailnetIp = "100.64.0.8";
      users.betongsuggan = { };
      addresses = [ "island-pi" ];
      # Summer-place LAN (checked on site 2026-10-22, interface and gateway
      # read on the host 2026-10-28). Not advertised into the tailnet
      # (hosts/island-pi): nothing there needs reaching from the tailnet; the
      # subnet router is a one-line flip when something does. Must differ
      # from controller's lan.subnet. The summer DNS filter (dns-filter)
      # listens on `interface` and asks `gateway` for reverse lookups.
      lan = {
        interface = "enu1u1";
        subnet = "192.168.51.0/24";
        gateway = "192.168.51.1";
        address = "192.168.51.5";
      };
      ssh.host = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAVLZdSvoCGrRaHnh5jjXVnQ2lA9ppARq+jm38z/ct5A root@island-pi";
    };

    desktop = {
      tailnetIp = "100.64.0.5";
      addresses = [ "desktop" ];
      # USB-Ethernet adapter; reaches the host through the current KVM setup.
      # Woken from controller: `ssh controller wake-desktop` (also by
      # controller's wake-proxy for the AI services)
      wol = {
        macs = [ "34:1b:22:84:72:67" ];
        relay = "controller";
      };
      # The smart plug between the wall and this host (devices.<name>):
      # `plug-desktop on|off` from any tailnet host, modules/shelly-plug
      plug = "desktop";
      ssh.host = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPgyXzp0dQ+uwIHBV6RGsNASeKgMMQb9NFX5Dv/xPrvE root@desktop";
      users.betongsuggan = {
        ssh.id_rsa = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCvvJ1JmeY0gc1NgbsTgELa7on4xjtW3ZJfJ5MRMgrmQhg+yMWJyMpS6M0Z9b1aLRp1Fnvq7TDX40PiFlQZ+0rRHOty8JbwPoTchTSyg3ihxvtUP6slZsgJlsZuvEwDFZ42nB/U4oWD2i2o7smzB6T5fBIYmNgM2bzWLqAS+xHo+k8SsxOaimDmmxSuA+qhHkK9fdgfuu0phZAKfo/5dBXcHNyRWsT6o81KNUXhlNYMSagt9IZEx204dt7m9SKZG6SzHslrEPqf+RETP4sQyh+u5YfgpVgww8AHvJcveKsNkegjbwVSyekbANwJlU54lxnKR9Td6G7kYFf/z+QQt3whGKJJ89KvvqxPccCQfd/Es8IYSXJEMu1OFEL7yOFggSicnoYCUq6ZZAzTnabjB7uRflfTAjmJrT78jbWMIiyY/U30zgJ8ak6Ijho9i+3dqDk2zOWwatJ7CfV6/izDzcPI4tqne7L0MKy2Z7vExJ9rWCdP58dBR0LewuCQAb9E5MVTKcPRxmRjcrKuzkgrvGxtbDG4tbxsQ1KNtRmYAlTiiIFDVVmM1vckuAqV/aaPFaGN9qUppUajl/Dz0BLqEK0WJcQ3ZX6ChQeNOXZQrOQaofMwcQlGu+YSz+Xvus1a3Ygb1zoJvUukxYUU3KSomtx6Vvs1f3+sm4kJgFXOgL5Qmw== betongsuggan@desktop";
        syncthing.id = "EWXRMC7-KQBWYJQ-ARRMUO5-WIB3ABU-62ZI35X-RPYASGJ-WYPGZTI-OZLN5AD";
      };
      # The gamer session runs its own Syncthing (emulation-client save sync);
      # controller picks this up via allSyncthingDevices as "desktop-gamer".
      users.gamer = {
        syncthing.id = "RCIVKBJ-RJW3JSL-YHAJQP3-UAF3O32-VMNCGVC-DUI5KTB-X3JFY6M-ML2BAQV";
      };
    };

    # Onboarding in progress (hosts/private-laptop/SPEC.md); no tailnetIp yet.
    private-laptop = {
      addresses = [ "private-laptop" ];
      ssh.host = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDSozWvQAQEu4w2+BbElLwyWCRN/0YgBE73iTkT40XBr root@private-laptop";
      users.betongsuggan = {
        # The FIDO resident key works before /run/secrets exists (onboarding)
        sshIdentities = [
          "id_rsa"
          "id_ed25519_sk_rk_nix-vault"
        ];
        ssh.id_rsa = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDbDSO1aMonfOqDJ4MJg5E53OXjdpeU3gSmlHBArGOJJX0nNr5iyFgyiMKLEFuPVufBnYezHcoE1vXbewUBbHDAUtqKMOmgPyGyoOV70/m3BXeyBQs1YSv4drQmHNQwPsI6LJ4CrOKlXh3QmV7D62esh7fbDUC75BQv4G9fMVoHhoy5XPxID4FmM+s7Ew2csFPk01D58eplAurGnhpWZJWWK0dJ6SSFIquHN6uQjP3+0IMqpDAcTYU96nl4UbS5FmASdT1LDQBYZ8AZ+nKQ9b9aN23NJscPcv9Fl1qd+im5zCq5JoBes6ZgLocy4/EGSEQsBA8g3uTDj/L6DWyh2H0+T1YyiIVX+bbZ96/eCPqAd/WwDUsY9JWZC6+NbkXlIpr7OHTWXHImxUelC0m8XvFNt2hP/p37zvvCm97zsdBkNGx5q4aRWbhCfNKGB2B1KssU5fc6DXm3hbLJf9DquAmbd/v1Z4sa+M9/undDI6FCD1mFqAjJqSsnHpieM//676M= betongsuggan@nixos";
      };
    };
    mail.users.betongsuggan = { };
  };

  # People's login accounts, independent of host. A host gets an account when
  # its registry entry lists the user under `users` or it has a
  # hosts/<host>/user-<name>.nix Home Manager file.
  accounts = {
    betongsuggan = {
      description = "Birger Rydback";
      admin = true;
      git = {
        name = "Betongsuggan";
        email = "rydback@gmail.com";
      };
    };
    birgerrydback = {
      description = "Birger Rydback";
      admin = true;
      git = {
        name = "BirgerRydback";
        email = "birger.rydback@bits.bi";
      };
    };
    gamer = {
      description = "Gaming User";
      admin = false;
      git = accounts.betongsuggan.git;
    };
  };

  hosts = lib.mapAttrs (
    name: h:
    {
      system = "x86_64-linux";
      hostName = name;
    }
    // h
  ) hostEntries;

  devices = {
    ayn-thor = {
      type = "android";
      description = "Ayn Odin 2 Thor -- Android gaming handheld";
      tailnetName = "ayn-thor";
      tailnetIp = "100.64.0.6";
      syncthing.id = "2VW22JQ-ARR4C4E-6DMSO7O-TW64TDQ-DYBJNXX-7HICKTH-EMEI2R5-QTAUTAH";
    };
    fairphone = {
      type = "android";
      description = "Fairphone -- daily driver";
      syncthing.id = "NR2V5JP-3M7XOZ7-KRDE5KF-FHI7AT7-P4NJBYH-VAEDY63-5QEDLN5-UA7SIQ4";
      tailnetName = "fairphone";
      tailnetIp = "100.64.0.7";
    };

    # Reserved addresses on the home LAN (DHCP reservations on the router,
    # by `mac`), by kind, so a device's address says what it is:
    #   .5          controller
    #   .200-.209   smart plugs
    #   .210-.219   printers and appliances
    #   .220-.229   voice nodes (kitchen .220, living room .221)
    #   .230-.239   media (the TV is still at .204)

    # The 3D printer, registered to Prusa Connect Local on controller
    # (modules/printing-3d); powered through the `printer` plug below
    prusa-core-one = {
      type = "printer";
      description = "Prusa CORE One";
      address = "192.168.50.210";
      mac = "f8:b3:b7:91:f2:bb";
    };

    # Sony soundbar under the TV: Google Cast (it reports model "C4A", Cast
    # build 1.36), a speaker of Music Assistant (my.voice-assistant.music.players
    # on controller, by its Cast UUID). Found by mDNS, so nothing depends on
    # the address
    soundbar = {
      type = "media";
      description = "Sony soundbar";
      address = "192.168.50.230";
      mac = "cc:98:8b:43:e0:08";
    };

    # Denon Home 150 in the kitchen: the kitchen's speaker for music, over
    # HEOS (my.voice-assistant.music.players on controller, by its HEOS
    # player id); the node next to it keeps its own speaker for replies.
    # On the Wi-Fi by WPS, no HEOS account. Found by mDNS, so nothing
    # depends on the address
    kitchen-speaker = {
      type = "media";
      description = "Denon Home 150 (kitchen)";
      address = "192.168.50.231";
      mac = "8c:a9:6f:1d:84:c8";
    };

    # Home Assistant Voice Preview Edition (modules/voice-assistant, "Adding
    # a room node")
    kitchen = {
      type = "voice-node";
      description = "Kitchen voice node";
      address = "192.168.50.220";
      mac = "20:f8:3b:09:6c:c1";
      # The name in my.voice-assistant.music.speakers its own requests play on
      speaker = "köket";
    };

    # Shelly Plug S Gen3 smart plugs on the home LAN (modules/shelly-plug).
    # Addresses are DHCP reservations on the router, keyed by `mac`; the
    # plugs have no device password. `description` is written to the plug
    # as its device name. A host names its plug in `hosts.<host>.plug`.
    printer = {
      type = "shelly-plug";
      description = "Prusa printer plug";
      address = "192.168.50.200";
      mac = "90:70:69:4a:1f:e0";
    };
    desktop = {
      type = "shelly-plug";
      description = "Desktop host plug";
      address = "192.168.50.201";
      mac = "48:f6:ee:b6:39:50";
    };
    controller = {
      type = "shelly-plug";
      description = "Controller host plug";
      address = "192.168.50.202";
      mac = "d8:85:ac:1e:6c:c8";
    };
  };

  # The smart plugs, each with `owner`: the host it powers (hosts.<host>.plug), or null
  plugs = lib.mapAttrs (
    name: d:
    d
    // {
      owner = lib.findFirst (h: (hosts.${h}.plug or null) == name) null (lib.attrNames hosts);
    }
  ) (lib.filterAttrs (_: d: (d.type or null) == "shelly-plug") devices);

  # The voice assistant's room nodes (modules/voice-assistant): devices of
  # type `voice-node` with a DHCP-reserved `address` and their `mac`, from
  # which the module derives the node's entities in Home Assistant. Optional:
  # `language` (which assistant it uses; default the preferred one),
  # `speaker` (its name as a speaker for music) and
  # `wakeWord` (as the device offers it, e.g. "Okay Nabu"; default: its
  # language's, my.voice-assistant.languages.<code>.wakeWord). E.g.
  #   kitchen = { type = "voice-node"; description = "..."; address = "192.168.50.x"; mac = "..."; };
  voiceNodes = lib.filterAttrs (_: d: (d.type or null) == "voice-node") devices;
in
rec {
  inherit
    accounts
    devices
    domain
    hosts
    household
    operator
    plugs
    voiceNodes
    ;

  # For the NixOS half of a module whose switch lives in Home Manager: true
  # if `pred` holds for any Home Manager user's config on this host. Hosts
  # without Home Manager (no user-*.nix) have no users, so it is false there.
  anyHomeUser = config: pred: lib.any pred (lib.attrValues (config.home-manager.users or { }));

  # The identity provider (modules/sso): Kanidm issues one OIDC issuer per
  # client. Consumers on any host derive their discovery URL from this.
  sso = {
    domain = "id.${domain}";
    issuerFor = client: "https://id.${domain}/oauth2/openid/${client}";
  };

  # The fleet's metasearch instance (modules/search, on controller, tailnet
  # only); the browsers' default engine points here.
  search = {
    domain = "search.${domain}";
    url = "https://search.${domain}";
  };

  # The 3D printers' server, Prusa Connect Local (modules/printing-3d, on
  # controller, tailnet only); PrusaSlicer sends prints there
  printing = {
    domain = "print.${domain}";
    url = "https://print.${domain}";
  };

  # The shell-history sync server (modules/atuin, on controller, tailnet
  # only); every atuin client syncs here.
  atuin = {
    domain = "atuin.${domain}";
    url = "https://atuin.${domain}";
  };

  tailnet = {
    inherit baseDomain;
    # headscale, served by controller
    controlDomain = "vpn.${domain}";
    loginServer = "https://vpn.${domain}";
    # Headscale's default address prefixes
    sources = [
      "100.64.0.0/10"
      "fd7a:115c:a1e0::/48"
    ];
    # nginx `allow` rules for the tailnet (plus `extra` sources), then deny
    nginxAllowOnly =
      extra: lib.concatMapStrings (s: "allow ${s};\n") (extra ++ tailnet.sources) + "deny all;\n";
    fqdn = host: "${hosts.${host}.hostName}.${baseDomain}";
    # Each host's status JSON (modules/fleet-status), tailnet only
    statusPort = 9099;
  };

  allSshKeys =
    let
      hostSshKeys = h: lib.collect lib.isString (h.ssh or { });
      userSshKeys =
        h:
        lib.concatLists (
          lib.mapAttrsToList (_: u: lib.collect lib.isString (u.ssh or { })) (h.users or { })
        );
    in
    lib.concatLists (map (h: hostSshKeys h ++ userSshKeys h) (lib.attrValues hosts));

  # Every { host, user } of an admin account with registry keys there: the
  # operator's own identities, never service users (restic) or non-admins.
  fleetPeers = lib.concatLists (
    lib.mapAttrsToList (
      host: h:
      map (user: { inherit host user; }) (
        lib.attrNames (
          lib.filterAttrs (user: u: u ? ssh && (accounts.${user}.admin or false)) (h.users or { })
        )
      )
    ) hosts
  );

  # Fleet identities allowed to SSH into `user` on `host`: the account's
  # explicit sshFrom if set (`[ ]` opts out), else, for an admin account on a
  # host running fleet sshd (registry ssh.host), every other host's fleetPeers.
  sshFrom =
    host: user:
    let
      u = hosts.${host}.users.${user} or { };
    in
    u.sshFrom
      or (lib.optionals ((accounts.${user}.admin or false) && (hosts.${host}.ssh.host or null) != null) (
        lib.filter (p: p.host != host) fleetPeers
      ));

  # The public keys of a list of { host, user } peers, for authorized_keys
  sshPeerKeys = lib.concatMap (
    p: lib.collect lib.isString (hosts.${p.host}.users.${p.user}.ssh or { })
  );

  # The reverse view: every { host, user } that `user`@`host` may SSH into.
  sshTargetsOf =
    host: user:
    lib.concatLists (
      lib.mapAttrsToList (
        targetHost: h:
        lib.concatMap (
          targetUser:
          lib.optional (targetHost != host && lib.elem { inherit host user; } (sshFrom targetHost targetUser))
            {
              host = targetHost;
              user = targetUser;
            }
        ) (lib.attrNames (h.users or { }))
      ) hosts
    );

  # The registry as the launcher flake's fleet (services.fleet-status.hosts
  # and programs.launcher.fleet.hosts) as seen from `self` by `user` (null:
  # no per-user actions): SSH where sshFrom allows it, wake where the host's
  # relay is reachable, power where `plugCommand plug` gives a plug-<name>
  # command (modules/shelly-plug), the relay it announces to.
  fleetHosts =
    {
      self,
      user ? null,
      plugCommand ? (_: null),
    }:
    let
      targets = if user == null then [ ] else sshTargetsOf self user;
      target = h: lib.findFirst (t: t.host == h) null targets;
    in
    lib.mapAttrs (
      name: h:
      let
        relay = h.wol.relay or null;
        plug = plugCommand (h.plug or null);
        canWake = relay != null && (h.wol.macs or [ ]) != [ ] && (relay == self || target relay != null);
      in
      {
        address = tailnet.fqdn name;
        tailnetName = h.hostName;
        tailnetIp = h.tailnetIp or null;
        # The ssh module's Host alias (modules/ssh)
        ssh =
          if target name == null then
            null
          else
            {
              user = (target name).user;
              command = "ssh ${name}";
            };
        wake =
          if !canWake then
            null
          else if relay == self then
            "wake-${name}"
          else
            "ssh ${relay} wake-${name}";
        power =
          if plug == null then
            null
          else
            {
              on = "${plug} on";
              off = "${plug} off";
              status = "${plug} status | jq -r '(if .output then \"on\" else \"off\" end), (.apower | round)'";
            };
        inherit relay;
      }
    ) hosts;

  # Key files (under ~/.ssh) that `user`@`host` authenticates to the fleet with
  sshIdentities =
    host: user:
    let
      u = hosts.${host}.users.${user} or { };
    in
    u.sshIdentities or (lib.attrNames (u.ssh or { }));

  allSyncthingDevices =
    let
      collectIds =
        src:
        lib.mapAttrs (_: x: {
          id = x.syncthing.id;
          tailnetFqdn =
            if x ? tailnetName then
              "${x.tailnetName}.${baseDomain}"
            else if x ? hostName then
              "${x.hostName}.${baseDomain}"
            else
              null;
        }) (lib.filterAttrs (_: x: x ? syncthing && x.syncthing ? id) src);
      hostUserIds = lib.listToAttrs (
        lib.concatMap (
          hostName:
          let
            h = hosts.${hostName};
          in
          lib.mapAttrsToList (
            userName: u:
            lib.nameValuePair "${hostName}-${userName}" {
              id = u.syncthing.id;
              tailnetFqdn = "${h.hostName}.${baseDomain}";
            }
          ) (lib.filterAttrs (_: u: u ? syncthing && u.syncthing ? id) (h.users or { }))
        ) (lib.attrNames hosts)
      );
    in
    collectIds devices // collectIds hosts // hostUserIds;

  # A command something else may ask for by name: an action of the AI box
  # (my.ai.actions, modules/ai) or of the fleet (my.fleet-actions): a tool of
  # an MCP server (modules/fleet-actions), which checks the arguments and
  # runs the command without a shell
  actionType = lib.types.submodule {
    options = {
      description = lib.mkOption {
        type = lib.types.str;
        description = "What the action does, for a model to match a request against and for the notification";
      };
      command = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = "The program and its arguments; `{name}` in an argument is replaced by that parameter's value. Run directly, without a shell";
      };
      parameters = lib.mkOption {
        default = { };
        description = "Values the caller has to supply, all required";
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              description = lib.mkOption {
                type = lib.types.str;
                default = "";
                description = "What the value means";
              };
              enum = lib.mkOption {
                type = lib.types.nullOr (lib.types.listOf lib.types.str);
                default = null;
                description = "The allowed values; null accepts any text";
              };
            };
          }
        );
      };
      confirm = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Ask before running";
      };
    };
  };
}
