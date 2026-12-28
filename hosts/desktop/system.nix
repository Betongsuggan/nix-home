{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:

{
  # ROCm access for the AI workloads (the account comes from lib.accounts)
  users.users.betongsuggan.extraGroups = [ "render" ];

  my.profiles.gaming-station.enable = true;

  boot = {
    initrd.availableKernelModules = [
      "xhci_pci"
      "nvme"
      "usb_storage"
      "sd_mod"
    ];

    # The LTS kernel instead of the profile's zen: on zen 7.3.6 desktop hung
    # resuming from suspend (2026-12-17, -18 and -19; pings answered, user
    # space frozen) while 7.2 had resumed 8 times out of 8. 7.2 is gone from
    # nixpkgs; 6.18 is the supported line nearest to it (card 239)
    kernelPackages = pkgs.linuxPackages;

    # ryzen-smu for Ryzen CPU monitoring and control. 26.05's snapshot
    # (2025-10-22) predates newer kernels (the cpuid helpers moved
    # headers), so build unstable's source against the kernel in use
    extraModulePackages = [
      (config.boot.kernelPackages.ryzen-smu.overrideAttrs {
        inherit (pkgs.unstable.linuxPackages.ryzen-smu) src version;
      })
    ];
    kernelModules = [
      "iwlwifi"
      "amdgpu"
      "ryzen_smu"
    ];

    kernelParams = [
      "amdgpu.ppfeaturemask=0xffffffff"
      "amdgpu.dpm=1"
      "amdgpu.dcfeaturemask=0x8" # FreeSync on all displays
      "amdgpu.sg_display=0" # Disable scatter-gather for RDNA4 stability
      "usbcore.usbfs_memory_mb=256" # Increase USB memory buffer for KVM USB ethernet
      # Headless-streaming bootstrap: force the otherwise-unused DP-1
      # connector to enumerate as connected, AND supply a built-in 1920x1080
      # synthetic EDID for it. amdgpu must see *some* output to finish init
      # and let Hyprland start (gamer tty1 → exec-once → graphical-session
      # → sunshine). Targeting DP-1 (unused) leaves the real DP-2 ultrawide
      # and HDMI-A-2 4K untouched so their normal EDID negotiation is
      # preserved. The EDID is critical: forcing the connector on without
      # one crashes RDNA4 in dc_resource_is_dsc_encoding_supported.
      "video=DP-1:1920x1080@60D"
      "drm.edid_firmware=DP-1:edid/1920x1080.bin"
    ];
  };

  # The cpufreq boost knob is volatile kernel state: amd-pstate can come out
  # of S3 resume (and possibly boot — this CPU doesn't advertise the `cpb`
  # CPUID flag) with boost disabled, flat-capping all cores at base clock
  # (~3.2 GHz instead of 4.1). This host auto-suspends after 30 min idle, so
  # re-assert boost at boot and after every resume.
  # Diagnosed 2026-07-05: CPU-bound game at 20 fps with boost silently off.
  powerManagement.resumeCommands = ''
    echo 1 > /sys/devices/system/cpu/cpufreq/boost || true
  '';
  systemd.tmpfiles.rules = [
    "w- /sys/devices/system/cpu/cpufreq/boost - - - - 1"
  ];

  hardware = {
    i2c.enable = true;
    sensor.iio.enable = true;
    # Provides /lib/firmware/edid/1920x1080.bin, loaded by the
    # `drm.edid_firmware=DP-1:edid/1920x1080.bin` kernel param above.
    firmware = [ pkgs.edid-generator ];
  };

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-uuid/7bd243d3-6b04-4df9-b4d7-3c590f7ebe3d";
      fsType = "ext4";
    };
    "/boot" = {
      device = "/dev/disk/by-uuid/4CF6-EC25";
      fsType = "vfat";
    };
  };

  swapDevices = [
    { device = "/dev/disk/by-uuid/979c14c3-e740-4c1b-8b3d-cd817ac9b61b"; }
  ];

  services = {
    udev.extraRules = ''
      ACTION=="add|change", KERNEL=="nvme[0-9]*", ATTR{queue/scheduler}="none"
      # Disable USB autosuspend for VIA Labs hubs (KVM switch)
      ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="2109", ATTR{power/autosuspend}="-1", ATTR{power/control}="on"
      # Disable USB autosuspend for Realtek RTL8153 ethernet adapter
      ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="0bda", ATTR{idProduct}=="8153", ATTR{power/autosuspend}="-1", ATTR{power/control}="on"
    '';
  };

  programs.gamemode = {
    settings = {
      gpu = {
        apply_gpu_optimisations = "accept-responsibility";
        gpu_device = 0;
        amd_performance_level = "high";
      };
    };
  };
  # What the fleet may ask this host to do (modules/fleet-actions)
  my.fleet-actions.actions.sessions = {
    description = "Show who is logged in on the desktop, and which session is on screen";
    command = [
      "${pkgs.systemd}/bin/loginctl"
      "list-sessions"
    ];
  };
  # Which screen, sound and session are in use, switched by name from
  # anywhere in the fleet (modules/modes). Screens are matched by model, so
  # they may move to another port
  my.modes = {
    enable = true;
    screens = {
      monitor = "Dell Inc. AW3425DW";
      tv = "LG Electronics LG TV";
    };
    modes = {
      desk = {
        description = "the ultrawide monitor at the desk with the desk speakers, for working or playing at the desk";
        screens = [ "monitor" ];
        audio = "alsa_output.usb-Audioengine_LLC_Audioengine_2__9282FC4D2000002A1000-02.analog-stereo";
        user = "betongsuggan";
      };
      tv = {
        description = "the TV with the TV's sound, for playing from the sofa";
        screens = [ "tv" ];
        audio = "alsa_output.pci-0000_09_00.1.hdmi-stereo-extra3";
        user = "gamer";
      };
      # Back to the declared layout, in whichever session is on screen
      all = {
        description = "every screen on, the normal layout; sound and session stay as they are";
        screens = [
          "monitor"
          "tv"
        ];
      };
      # Sunshine's own preparation, without waiting for a client to connect
      stream = {
        description = "no physical screen, only the virtual display, for playing over Moonlight from another device";
        user = "gamer";
        users = [ "gamer" ];
        commands = [ [ "prepare-streaming-session" ] ];
        leave = [ [ "restore-monitors" ] ];
      };
    };
  };

  my.game-streaming.server = {
    enable = true;
    # A stream that ends leaves the screens as the current mode has them
    afterRestore = [ config.my.modes.reapply ];
    display = "SUNSHINE";
    workspace = 10;
    # Sunshine belongs to the autologin gaming session only — without this,
    # betongsuggan's graphical session spawns a second instance that
    # crash-loops on the RTSP port.
    user = "gamer";
  };

  my.sops = {
    enable = true;
    secretsFile = "${inputs.nix-vault}/secrets/desktop.yaml";
  };

  # Shared across hosts via the vault's common.yaml (encrypted to all host
  # keys), unlike the per-host secrets. Consumed by
  # switch-apply-shortcuts (gamer) to fetch Steam grid artwork. Guarded on
  # existence so the host still evaluates before common.yaml lands in the
  # vault (sops-nix asserts the sopsFile path at eval time); until then
  # switch-apply-shortcuts just warns and skips artwork.
  sops.secrets =
    lib.optionalAttrs (builtins.pathExists "${inputs.nix-vault}/secrets/common.yaml") {
      "steamgriddb-api-key" = {
        sopsFile = "${inputs.nix-vault}/secrets/common.yaml";
        key = "accounts/steamgriddb/apikey";
        owner = "gamer";
        mode = "0400";
      };
    }
    # Hue bridge registration for the gamer session's screen sync
    # (my.hue-sync in user-gamer.nix): `hue-sync-setup pair` prints both.
    // {
      "hue-app-key" = {
        key = "services/hue/app-key";
        owner = "gamer";
        mode = "0400";
      };
      "hue-client-key" = {
        key = "services/hue/client-key";
        owner = "gamer";
        mode = "0400";
      };
    };

  my.home-network = {
    enable = true;
    mode = "onboarded";
  };

  # Auto-mount controller's ROM/BIOS shares for each user that uses the
  # emulation client. Lazy mounts via x-systemd.automount, so unreachable
  # controller is harmless (just an empty dir until access).
  my.emulation-client = {
    enable = true;
    server = inputs.self.lib.tailnet.fqdn "controller";
    # gamer needs the shares too: it runs the streamed Big Picture session and
    # consumes Switch ROMs (roms/switch) plus keys/firmware (bios/switch).
    users = [
      "betongsuggan"
      "gamer"
    ];
  };

  environment.systemPackages = [ pkgs.iio-sensor-proxy ];
  my.graphics.amd = true;

  networking.interfaces.enp12s0f3u3u2.wakeOnLan.enable = true;
  networking.interfaces.enp4s0.wakeOnLan.enable = true;
  my.ai-server = {
    enable = true;
    # Sign in with Kanidm (client `open-webui`, declared on controller)
    sso.enable = true;
    models = [
      # Daily-chat candidates under evaluation (docs/ai-scorecard.md); all
      # three do native tool calls, which Open WebUI's memory needs. Prune
      # to one with `ollama rm` once the scorecard has numbers.
      "gpt-oss:20b" # 14 GB MXFP4, 128k ctx, strongest tool calling at 16 GB
      "gemma4:12b" # 8 GB, 256k ctx, vision
      "qwen3.5:9b" # 7 GB, 256k ctx, vision
      "qwen2.5-coder:14b"
      "qwen2.5-coder:1.5b"
      "nomic-embed-text" # embeddings for RAG / memory / web-search ranking
    ];
    # Titles, tags, follow-ups: off the chat model's single slot
    taskModel = "qwen2.5:3b";
    comfyui = {
      enable = true;
      workflow = ../../modules/ai-server/comfyui/workflows/sdxl-base.json;
      workflowNodes = [
        {
          type = "prompt";
          node_ids = [ "6" ];
          key = "text";
        }
        {
          type = "negative_prompt";
          node_ids = [ "7" ];
          key = "text";
        }
        {
          type = "model";
          node_ids = [ "4" ];
          key = "ckpt_name";
        }
        {
          type = "width";
          node_ids = [ "5" ];
        }
        {
          type = "height";
          node_ids = [ "5" ];
        }
        {
          type = "steps";
          node_ids = [ "3" ];
        }
        {
          type = "seed";
          node_ids = [ "3" ];
        }
      ];
    };
    voice.enable = true;
    # The voice assistant's good ears: used by controller's speech router
    # whenever this host is awake
    gpuStt.enable = true;
    # The assistant's Swedish voice, Klara: controller's text-to-speech
    # router prefers it and speaks with its own Piper voice when this host
    # sleeps
    swedishVoice.enable = true;
    swedishVoice.voice = "Viktor";
    # Swedish with the National Library's fine-tune (KB-Whisper large): on
    # the same sentences it wrote "väderprognosen" and "Ingmarsö" where
    # large-v3-turbo wrote "väderpromossan" and "Inmarsö"; 0.3 s for eight
    # seconds of speech against 0.13 s, and 1.6 GB of VRAM (2026-12-17)
    gpuStt.languages.sv = {
      port = 8011;
      model = pkgs.fetchurl {
        name = "ggml-kb-whisper-large-q5_0.bin";
        url = "https://huggingface.co/KBLab/kb-whisper-large/resolve/main/ggml-model-q5_0.bin";
        hash = "sha256-bShjgS10EDIrt9hkelxyYHYTAPqUZxTJ7WbSK7MLyxk=";
      };
    };
    search.enable = true;
    documents.enable = true;
    codeInterpreter.enable = true;
  };

  # Never asleep: this host is the voice assistant's ears, voice and
  # language model. Every hang it has had began resuming from suspend
  # (zen 7.3.6 on 2026-12-17, -18, -19, and again from about 12-22 to 12-28:
  # pings answered, nothing else, until a power cycle), and each one took
  # the assistant down with it. Not sleeping costs the nights it used to
  # sleep through, about 0.45 kWh a night (73 W idle with the screens dark
  # against 14 W asleep); the screens still go dark when idle. Suspend is
  # refused outright, so neither the idle timer nor a menu reaches it
  services.logind.settings.Login.IdleAction = "ignore";
  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };

  my.docker.enable = true;
  # Steam Remote Play ports (TCP 27036-27037, UDP 27031-27036)
  programs.steam.remotePlay.openFirewall = true;
  networking.firewall = {
    allowedTCPPorts = [
      8080
      53317 # LocalSend
    ];
    allowedUDPPorts = [
      53317 # LocalSend
    ];
  };
  my.amd-overdrive.enable = true;

  my.input-remapper.g13.enable = true;

  system.stateVersion = "25.05";
}
