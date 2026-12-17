{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.ai-server;

  # whisper.cpp's own HTTP server on the Vulkan backend (CTranslate2, which
  # Speaches and faster-whisper use, has no AMD GPU path). The general
  # instance takes the language with each request; a language's own
  # instance has it fixed
  whisperServer = language: model: port: {
    description = "Speech-to-text on the graphics card (whisper.cpp${
      optionalString (language != null) ", ${language}"
    })";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.whisper-cpp-vulkan}/bin/whisper-server --model ${model} --host 0.0.0.0 --port ${toString port} --language ${
        if language == null then "auto" else language
      }";
      DynamicUser = true;
      SupplementaryGroups = [
        "render"
        "video"
      ];
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Sidecar containers that run only while someone uses them (option
  # onDemand.idleTimeout): a socket on the port the consumers know starts
  # `<name>-proxy` (systemd-socket-proxyd), which starts the container on a
  # loopback port of its own; when the proxy has seen no connection for the
  # idle time it exits and the container, StopWhenUnneeded, stops with it.
  # Only ComfyUI by default: resident, its ROCm context keeps the graphics
  # card out of its deep idle, 9 W on the desktop plug (2026-12-17); the
  # other four measured nothing, so they are not worth a cold start.
  onDemand =
    filterAttrs
      (name: s: s.enable && cfg.onDemand.idleTimeout != null && elem name cfg.onDemand.containers)
      {
        comfyui = {
          inherit (cfg.comfyui) enable port;
          listen = "0.0.0.0";
        };
        speaches = {
          inherit (cfg.voice) enable port;
          listen = "0.0.0.0";
        };
        searxng = {
          inherit (cfg.search) enable port;
          listen = "127.0.0.1";
        };
        tika = {
          inherit (cfg.documents) enable port;
          listen = "127.0.0.1";
        };
        jupyter = {
          inherit (cfg.codeInterpreter) enable port;
          listen = "127.0.0.1";
        };
      };
  # Where a container itself listens: behind the proxy when on demand
  inner = name: port: if onDemand ? ${name} then port + 10000 else port;
  innerHost = name: if onDemand ? ${name} then "127.0.0.1" else "0.0.0.0";
  # `docker run` returns before the application listens; the container's
  # ExecStartPost holds the start job (and with it the proxy's first
  # connection) until the port answers
  waitForPort = pkgs.writeShellScript "wait-for-port" ''
    for _ in $(seq 1 600); do
      if ${pkgs.bash}/bin/bash -c "exec 3<>/dev/tcp/127.0.0.1/$1" 2>/dev/null; then
        exit 0
      fi
      sleep 1
    done
    echo "nothing listens on 127.0.0.1:$1 after 10 min" >&2
    exit 1
  '';

  # The Swedish voice (kokoro-sv): Kokoro-82M fine-tuned for Swedish, with a
  # neural pronunciation model. Everything it reads is fetched here, by
  # hash; the package itself would download from Hugging Face at first use
  kokoroSv =
    let
      voices = "https://huggingface.co/Joakim/kokoro-sv-voices/resolve/97200c43d189c2aabafc1432b97cb28db18033bf";
      g2p = "https://huggingface.co/Joakim/kokoro-sv-g2p/resolve/a5aac876ccb2bf7480a129774c7e89cf3bbeac01/g2p";
      file =
        url: hash:
        pkgs.fetchurl {
          inherit url hash;
        };
      # A voice with a model of its own: the model and its voice pack
      own = {
        Klara = {
          model = file "${voices}/models/Klara.pth" "sha256-N2NaxF3aqG/5dOaqhzVwDZ/ZW28Muw7lNCIWdfmWb8U=";
          voicepack = file "${voices}/voices/Klara.pt" "sha256-6LcZXxeBY6/KXU2HqAIRPypsPf2AfSe0qmUd90nhaVE=";
        };
        Viktor = {
          model = file "${voices}/models/Viktor.pth" "sha256-S2HZ0u9nTTsgzjcFTirKpNCyNKiY0LI2uU1ab3T5fnI=";
          voicepack = file "${voices}/voices/Viktor.pt" "sha256-C3l0bZEvNDiWhFzhRqTxqNpqzr3b5YAfukp9blFiLUM=";
        };
      };
      wheel = pkgs.fetchurl {
        url = "https://files.pythonhosted.org/packages/0b/af/6c39ef593a133e37f046479d5d066353e8a8ae36a1be0830d1463be1f0a7/kokoro_sv-0.1.3-py3-none-any.whl";
        hash = "sha256-e2XwdzQuCvAzsuB8jWDWuv1NOpyiaFuRCUfHUR61Gj0=";
      };
    in
    {
      inherit own;
      config = file "${voices}/config.json" "sha256-WrsB4kA7ByvwPQT94WBEPiCdeg2tSaQjvhUZa5tDwX8=";
      # The pronunciation code out of the package (Apache-2.0), with the
      # model and the lexicon it otherwise downloads next to it
      g2p =
        pkgs.runCommand "kokoro-sv-g2p-0.1.3"
          {
            nativeBuildInputs = [ pkgs.unzip ];
            model = file "${g2p}/g2p_model.pt" "sha256-pnaXXEuKYYgVsQ22VX0Tu6tpK1uyRsiZ0cvlkuVzdzE=";
            lexicon = file "${g2p}/lexicon.tsv" "sha256-Zes6rpxzf20EwipEsquDbR7AH2grHN7ge7IgmFI1UpY=";
          }
          ''
            unzip -q ${wheel} 'kokoro_sv/_vendor/*' -d wheel
            cp -r wheel/kokoro_sv/_vendor $out
            chmod -R u+w $out
            ln -s $model $out/g2p/g2p_model.pt
            ln -s $lexicon $out/g2p/lexicon.tsv
          '';
      server = pkgs.writers.writePython3Bin "kokoro-sv-server" {
        libraries = with pkgs.python3Packages; [
          kokoro
          num2words
          numpy
          scipy
          sentence-stream
          torch
          wyoming
        ];
        flakeIgnore = [
          "E203"
          "E501"
          "W503"
        ];
      } (builtins.readFile ./kokoro-sv-server.py);
    };
in
{
  # The languages' own instances have names that follow from configuration,
  # which the unit definitions below (attribute paths) cannot hold
  imports = [
    {
      systemd.services = mkIf (cfg.enable && cfg.gpuStt.enable) (
        mapAttrs' (
          language: l: nameValuePair "whisper-gpu-${language}" (whisperServer language l.model l.port)
        ) cfg.gpuStt.languages
      );
    }
    {
      config = mkIf (cfg.enable && onDemand != { }) {
        systemd.sockets = mapAttrs' (
          name: s:
          nameValuePair "${name}-proxy" {
            description = "${name} on demand";
            wantedBy = [ "sockets.target" ];
            socketConfig.ListenStream = "${s.listen}:${toString s.port}";
          }
        ) onDemand;
        systemd.services = mkMerge [
          (mapAttrs' (
            name: s:
            nameValuePair "${name}-proxy" {
              description = "${name}: starts the container with the first connection, stops it when idle";
              requires = [ "${name}.service" ];
              after = [ "${name}.service" ];
              serviceConfig = {
                ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=${cfg.onDemand.idleTimeout} 127.0.0.1:${toString (inner name s.port)}";
                DynamicUser = true;
              };
            }
          ) onDemand)
          (mapAttrs (name: s: {
            unitConfig.StopWhenUnneeded = true;
            serviceConfig.ExecStartPost = "${waitForPort} ${toString (inner name s.port)}";
          }) onDemand)
        ];
        virtualisation.oci-containers.containers = mapAttrs (_: _: { autoStart = false; }) onDemand;
      };
    }
  ];

  options.my.ai-server = {
    enable = mkEnableOption "Local AI inference server (Ollama on AMD ROCm)";

    ollamaPort = mkOption {
      type = types.port;
      default = 11434;
      description = "Ollama HTTP API port; opened on the tailnet only.";
    };

    webuiPort = mkOption {
      type = types.port;
      default = 8081;
      description = "Open WebUI port; opened on the tailnet only.";
    };

    contextLength = mkOption {
      type = types.int;
      default = 16384;
      description = ''
        Context window (tokens) Ollama gives every model, for every client.
        Ollama's own default is 4096, which a system prompt plus injected
        memories, RAG chunks and web-search results exhaust in a few turns;
        after that the oldest tokens are dropped silently. 16k fits a 20B
        MXFP4 model in 16 GB VRAM with the q8_0 KV cache set below; 32k is
        fine for 8-12B models. Open WebUI's context compaction threshold is
        derived from this value.
      '';
    };

    taskModel = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "qwen2.5:3b";
      description = ''
        A small, non-thinking model for Open WebUI's side jobs: chat titles,
        tags, follow-up suggestions, retrieval/search query generation. Each
        chat turn fires several of these; with the chat model doing them
        they queue behind each other on its single slot and, for a thinking
        model, each one thinks first. Users then wait minutes before their
        own reply starts. Pulled with `models` and kept loaded next to the
        chat model and the embedder.
      '';
    };

    models = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "qwen3:8b"
        "qwen2.5-coder:14b"
      ];
      description = ''
        Models to keep present on the host. Pulled in the background after
        Ollama starts; existing models are left in place. Not destructive —
        removing a model from this list does not delete it.
      '';
    };

    onDemand = {
      containers = mkOption {
        type = types.listOf (
          types.enum [
            "comfyui"
            "speaches"
            "searxng"
            "tika"
            "jupyter"
          ]
        );
        default = [ "comfyui" ];
        description = ''
          Sidecar containers that run only while someone uses them: a socket
          on the container's port starts it at the first connection, and it
          stops again after `idleTimeout` without one. ComfyUI by default:
          resident, it keeps the graphics card out of its deep idle (9 W on
          the desktop, 2026-12-17); the other four cost nothing measurable
          while idle. The first request after a stop waits for the start
          (ComfyUI up to a minute, the others seconds).
        '';
      };

      idleTimeout = mkOption {
        type = types.nullOr types.str;
        default = "15min";
        example = "1h";
        description = "How long (a systemd time span) an on-demand container stays up after its last connection. null keeps every container running all the time.";
      };
    };

    comfyui = {
      enable = mkEnableOption "ComfyUI image generation (rocm/pytorch container)";

      port = mkOption {
        type = types.port;
        default = 8188;
        description = "ComfyUI HTTP port; opened on the tailnet only.";
      };

      dataDir = mkOption {
        type = types.path;
        default = "/var/lib/comfyui";
        description = ''
          Persistent state directory. Models, generated outputs, uploaded
          inputs, and the ComfyUI user DB live here and survive container
          restarts and image rebuilds.
        '';
      };

      workflow = mkOption {
        type = types.nullOr types.path;
        default = null;
        example = literalExpression "./comfyui/workflows/sdxl-base.json";
        description = ''
          ComfyUI workflow in **API format** that Open WebUI will use for
          image generation. Export from ComfyUI via the menu → "Save (API
          Format)" and commit the JSON alongside this module. When null,
          Open WebUI's built-in default txt2img workflow is used.
        '';
      };

      workflowNodes = mkOption {
        type = types.nullOr (types.listOf types.attrs);
        default = null;
        example = literalExpression ''
          [
            { type = "prompt";          node_ids = [ "6" ]; key = "text"; }
            { type = "negative_prompt"; node_ids = [ "7" ]; key = "text"; }
            { type = "model";           node_ids = [ "4" ]; key = "ckpt_name"; }
            { type = "width";           node_ids = [ "5" ]; }
            { type = "height";          node_ids = [ "5" ]; }
            { type = "steps";           node_ids = [ "3" ]; }
            { type = "seed";            node_ids = [ "3" ]; }
          ]
        '';
        description = ''
          Tells Open WebUI which nodes in the workflow correspond to which
          generation parameters. Each entry is an attrset with `type`,
          `node_ids` (list of strings — node IDs in the workflow JSON),
          and optionally `key` (the input-field name to inject into).
          Only relevant when `workflow` is set.
        '';
      };
    };

    voice = {
      enable = mkEnableOption "Speaches voice server (STT + TTS, OpenAI-API compatible)";

      port = mkOption {
        type = types.port;
        default = 8000;
        description = "Speaches HTTP API port; opened on the tailnet only.";
      };

      dataDir = mkOption {
        type = types.path;
        default = "/var/lib/speaches";
        description = "Persistent model cache (Hugging Face downloads).";
      };

      image = mkOption {
        type = types.str;
        default = "ghcr.io/speaches-ai/speaches:latest-cpu";
        description = ''
          Container image. The default is CPU-only — Whisper-large-v3-turbo
          and Piper/Kokoro voices run comfortably on CPU and avoid fighting
          Ollama/ComfyUI for VRAM.
        '';
      };

      sttModel = mkOption {
        type = types.str;
        default = "deepdml/faster-whisper-large-v3-turbo-ct2";
        description = ''
          Speech-to-text model id (must be present in Speaches' registry at
          `/v1/registry`). Pulled on activation if not already cached.
        '';
      };

      ttsModel = mkOption {
        type = types.str;
        default = "speaches-ai/Kokoro-82M-v1.0-ONNX-fp16";
        description = "Text-to-speech model id from Speaches' registry.";
      };

      ttsVoice = mkOption {
        type = types.str;
        default = "af_heart";
        description = ''
          Default TTS voice id. See `GET /v1/audio/speech/voices` for the
          full list of voices the TTS model exposes.
        '';
      };
    };

    gpuStt = {
      enable = mkEnableOption ''
        speech-to-text on the graphics card (whisper.cpp over Vulkan), next
        to Speaches: one large multilingual model that answers in about two
        seconds, for the voice assistant's speech router'';

      port = mkOption {
        type = types.port;
        default = 8010;
        description = "HTTP port of `whisper-server` (`POST /inference`); opened on the tailnet only.";
      };

      model = mkOption {
        type = types.package;
        default = pkgs.fetchurl {
          url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin";
          hash = "sha256-OUIhcJzVrR9AxG5gMcphvOiJMebgiMGIKUxtWlX/p+I=";
        };
        defaultText = literalExpression "ggml-large-v3-turbo-q5_0.bin from the whisper.cpp model repository";
        description = "The model in whisper.cpp's ggml format. About 0.6 GB on disk and 1 GB of VRAM.";
      };

      languages = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = {
              port = mkOption {
                type = types.port;
                description = "HTTP port of this language's `whisper-server`; opened on the tailnet only.";
              };
              model = mkOption {
                type = types.package;
                description = "The language's own model in ggml format.";
              };
            };
          }
        );
        default = { };
        description = ''
          Languages with a model of their own, each a further
          `whisper-server` (`whisper-gpu-<language>`) next to the general
          one: a fine-tune that hears the language better than the
          multilingual model does.
        '';
      };
    };

    swedishVoice = {
      enable = mkEnableOption ''
        a Swedish voice (kokoro-sv: Kokoro-82M fine-tuned for Swedish, with a
        neural pronunciation model) as a Wyoming text-to-speech service, for
        the voice assistant's text-to-speech router'';

      voice = mkOption {
        type = types.enum (attrNames kokoroSv.own);
        default = "Klara";
        description = "The voice. Klara and Viktor are synthetic voices (no real person's), each with a model of its own.";
      };

      port = mkOption {
        type = types.port;
        default = 10210;
        description = "Port of the service (Wyoming over TCP); opened on the tailnet only.";
      };

      threads = mkOption {
        type = types.ints.unsigned;
        default = 0;
        description = "CPU threads the model may use; 0 for all cores. It runs on the CPU: about four times faster than real time on this class of machine.";
      };

      speed = mkOption {
        type = types.float;
        default = 1.0;
        description = "Speaking rate.";
      };
    };

    search = {
      enable = mkEnableOption "SearXNG metasearch backend for Open WebUI web search";

      port = mkOption {
        type = types.port;
        default = 8082;
        description = "SearXNG HTTP port; loopback-only.";
      };

      dataDir = mkOption {
        type = types.path;
        default = "/var/lib/searxng";
        description = "Persistent state directory (caches, generated config).";
      };

      image = mkOption {
        type = types.str;
        default = "searxng/searxng:latest";
        description = "SearXNG container image.";
      };
    };

    documents = {
      enable = mkEnableOption "Apache Tika sidecar for parsing uploads in Open WebUI Knowledge";

      port = mkOption {
        type = types.port;
        default = 9998;
        description = "Tika HTTP port; loopback-only.";
      };

      image = mkOption {
        type = types.str;
        default = "apache/tika:latest";
        description = "Tika container image. The default ships a usable JVM and OCR baseline.";
      };
    };

    codeInterpreter = {
      enable = mkEnableOption "Jupyter container for the Open WebUI code-interpreter tool";

      port = mkOption {
        type = types.port;
        default = 8888;
        description = "Jupyter HTTP port; loopback-only.";
      };

      dataDir = mkOption {
        type = types.path;
        default = "/var/lib/jupyter";
        description = "Persistent state directory (notebook cache, kernel state).";
      };

      image = mkOption {
        type = types.str;
        default = "quay.io/jupyter/minimal-notebook:latest";
        description = "Jupyter container image.";
      };
    };

    sso = {
      enable = mkEnableOption "signing in to Open WebUI through the identity provider (`my.sso`, Kanidm)";

      clientId = mkOption {
        type = types.str;
        default = "open-webui";
        description = "Kanidm OAuth2 client id (declared on the host running `my.sso`); also the vault key `sso/clients/<id>` in `common.yaml`.";
      };

      publicUrl = mkOption {
        type = types.str;
        default = "https://chat.${inputs.self.lib.domain}";
        defaultText = literalExpression ''"https://chat.''${lib.domain}"'';
        description = "The URL users open Open WebUI at; the OIDC callback is `<publicUrl>/oauth/oidc/callback` and must be in the client's redirect URLs.";
      };

      discoveryUrl = mkOption {
        type = types.str;
        default = "${inputs.self.lib.sso.issuerFor cfg.sso.clientId}/.well-known/openid-configuration";
        defaultText = literalExpression ''"''${lib.sso.issuerFor cfg.sso.clientId}/.well-known/openid-configuration"'';
        description = "OpenID discovery document of the provider.";
      };

      rolesClaim = mkOption {
        type = types.str;
        default = "openwebui_role";
        description = "Claim (a Kanidm claim map on the client) carrying `user` or `admin`.";
      };
    };

    features = {
      memory = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Open WebUI's long-term per-user memory feature.";
      };

      directConnections = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Allow users to attach OpenAPI / MCP tool servers in Open WebUI's
          Connections settings. Enabling this only exposes the UI — actual
          tool servers are added by users at runtime.
        '';
      };

      evaluationArena = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Enable message rating (thumbs up/down) and the model-comparison
          arena. Useful for the scorecard at `docs/ai-scorecard.md`.
        '';
      };
    };
  };

  config = mkIf cfg.enable {
    services.ollama = {
      enable = true;
      # Vulkan rather than ROCm: on RDNA4 (gfx1201) llama.cpp's Vulkan
      # backend generates tokens 10-20 % faster than HIP in community
      # benchmarks, and it has no ROCm version coupling. `pkgs.ollama-rocm`
      # is the one-line fallback if the Vulkan build misbehaves.
      package = pkgs.ollama-vulkan;
      host = "0.0.0.0";
      port = cfg.ollamaPort;
      loadModels = cfg.models ++ optional (cfg.taskModel != null) cfg.taskModel;
      environmentVariables = {
        # 5 minutes — short enough that idle Ollama gives RAM back to the OS
        # so ComfyUI/Speaches can use it; long enough that consecutive chat
        # turns don't re-load the model. The wake-proxy already handles the
        # initial cold-start latency.
        OLLAMA_KEEP_ALIVE = "5m";
        # Two: the chat model plus the embedding model. Open WebUI calls
        # `nomic-embed-text` for memory recall, RAG and web-search reranking
        # on most turns; with a limit of one each of those calls evicted the
        # chat model and the reply reloaded it (two cold loads per turn).
        # The embedder is ~300 MB, so this is still safe at 16 GB RAM. Three
        # with a task model, so Open WebUI's side jobs don't evict either.
        OLLAMA_MAX_LOADED_MODELS = if cfg.taskModel != null then "3" else "2";
        OLLAMA_CONTEXT_LENGTH = toString cfg.contextLength;
        # Flash attention + 8-bit KV cache roughly halve the memory the
        # larger context costs, with no measurable quality loss.
        OLLAMA_FLASH_ATTENTION = "1";
        OLLAMA_KV_CACHE_TYPE = "q8_0";
      };
    };

    services.open-webui = {
      enable = true;
      host = "0.0.0.0";
      port = cfg.webuiPort;
      environment = {
        OLLAMA_BASE_URL = "http://127.0.0.1:${toString cfg.ollamaPort}";
        WEBUI_AUTH = "True";
        # Without this, Open WebUI seeds env-var values into its DB on
        # first start and then the DB wins on every subsequent start —
        # which means UI edits override anything we declare here. Setting
        # this to False makes env vars authoritative every boot, so this
        # module is the single source of truth. Per-user preferences
        # (like a user's chosen STT engine in their personal Settings)
        # still persist; only admin/system config is overridden.
        ENABLE_PERSISTENT_CONFIG = "False";
      }
      // lib.optionalAttrs cfg.sso.enable {
        # Sign in with Kanidm. The client secret arrives through the
        # EnvironmentFile below (sops template), never through the store.
        # Roles come from a claim the identity provider builds from groups:
        # every person is `user`, members of the admin group also `admin`.
        WEBUI_URL = cfg.sso.publicUrl;
        ENABLE_OAUTH_SIGNUP = "True";
        OAUTH_MERGE_ACCOUNTS_BY_EMAIL = "True";
        OAUTH_PROVIDER_NAME = "Kanidm";
        OAUTH_CLIENT_ID = cfg.sso.clientId;
        OPENID_PROVIDER_URL = cfg.sso.discoveryUrl;
        OPENID_REDIRECT_URI = "${cfg.sso.publicUrl}/oauth/oidc/callback";
        OAUTH_SCOPES = "openid email profile groups";
        OAUTH_CODE_CHALLENGE_METHOD = "S256";
        OAUTH_USERNAME_CLAIM = "name";
        OAUTH_EMAIL_CLAIM = "email";
        ENABLE_OAUTH_ROLE_MANAGEMENT = "True";
        OAUTH_ROLES_CLAIM = cfg.sso.rolesClaim;
        OAUTH_ALLOWED_ROLES = "user,admin";
        OAUTH_ADMIN_ROLES = "admin";
      }
      // lib.optionalAttrs cfg.comfyui.enable {
        # Image generation via the local ComfyUI container. Server-to-server
        # over loopback, so no HTTPS hop. Switching the default model is a
        # one-line edit here; per-user overrides still work in the UI.
        ENABLE_IMAGE_GENERATION = "True";
        IMAGE_GENERATION_ENGINE = "comfyui";
        COMFYUI_BASE_URL = "http://127.0.0.1:${toString cfg.comfyui.port}";
        IMAGE_GENERATION_MODEL = "sd_xl_base_1.0.safetensors";
        IMAGE_SIZE = "1024x1024";
        IMAGE_STEPS = "25";
      }
      // lib.optionalAttrs (cfg.comfyui.enable && cfg.comfyui.workflow != null) {
        COMFYUI_WORKFLOW = builtins.readFile cfg.comfyui.workflow;
      }
      // lib.optionalAttrs (cfg.comfyui.enable && cfg.comfyui.workflowNodes != null) {
        COMFYUI_WORKFLOW_NODES = builtins.toJSON cfg.comfyui.workflowNodes;
      }
      // lib.optionalAttrs cfg.voice.enable {
        # STT + TTS via the local Speaches container (server-to-server over
        # loopback). These env vars set the defaults that new Open WebUI
        # users inherit; per-user overrides in Settings → Audio still win.
        AUDIO_STT_ENGINE = "openai";
        AUDIO_STT_OPENAI_API_BASE_URL = "http://127.0.0.1:${toString cfg.voice.port}/v1";
        AUDIO_STT_OPENAI_API_KEY = "dummy";
        AUDIO_STT_MODEL = cfg.voice.sttModel;
        AUDIO_TTS_ENGINE = "openai";
        AUDIO_TTS_OPENAI_API_BASE_URL = "http://127.0.0.1:${toString cfg.voice.port}/v1";
        AUDIO_TTS_OPENAI_API_KEY = "dummy";
        AUDIO_TTS_MODEL = cfg.voice.ttsModel;
        AUDIO_TTS_VOICE = cfg.voice.ttsVoice;
      }
      // {
        # RAG / embeddings via local Ollama. `nomic-embed-text` must be in
        # `ai-server.models` for this to work; it's pulled on activation.
        RAG_EMBEDDING_ENGINE = "ollama";
        RAG_EMBEDDING_MODEL = "nomic-embed-text";
        RAG_OLLAMA_BASE_URL = "http://127.0.0.1:${toString cfg.ollamaPort}";
        ENABLE_RAG_HYBRID_SEARCH = "True";
        # Title/tag/follow-up generation use the chat LLM and are on by
        # default; pinning them here makes the intent explicit.
        ENABLE_TITLE_GENERATION = "True";
        ENABLE_TAGS_GENERATION = "True";
        ENABLE_FOLLOW_UP_GENERATION = "True";
        # Off (upstream default): it fires an LLM call while you type, which
        # competes with the real request on a single GPU.
        ENABLE_AUTOCOMPLETE_GENERATION = "False";
        # Long chats: once the estimated context passes the threshold, the
        # chat model summarises the older turns and keeps the most recent
        # 40 % verbatim, instead of Ollama silently dropping the oldest
        # tokens. Threshold is ~70 % of the Ollama window so the summary
        # itself plus memories/RAG still fit.
        ENABLE_CONTEXT_COMPACTION = "True";
        CONTEXT_COMPACTION_TOKEN_THRESHOLD = toString (cfg.contextLength * 7 / 10);
        CONTEXT_COMPACTION_RETENTION_PERCENTAGE = "40";
        # UI niceties
        ENABLE_FOLDERS = "True";
        ENABLE_NOTES = "True";
      }
      // lib.optionalAttrs (cfg.taskModel != null) {
        TASK_MODEL = cfg.taskModel;
      }
      // lib.optionalAttrs cfg.features.memory {
        # Three mechanisms (Open WebUI >= 0.10), all on:
        #  - the memory bank itself (ENABLE_MEMORIES; was ENABLE_MEMORY < 0.10),
        #  - injection of stored memories into the system context each turn,
        #  - background review: every N turns the chat model re-reads the
        #    recent conversation and adds/updates memories on its own, so
        #    nothing has to be said twice. Without it memories are only
        #    written when the model calls the memory tools (on by default
        #    in 0.12: function calling is native unless a model is set to
        #    legacy).
        ENABLE_MEMORIES = "True";
        ENABLE_MEMORY_SYSTEM_CONTEXT = "True";
        ENABLE_MEMORY_BACKGROUND_REVIEW = "True";
        MEMORIES_REVIEW_INTERVAL_TURNS = "10";
      }
      // lib.optionalAttrs cfg.features.directConnections {
        # Lets users attach OpenAPI/MCP tool servers under Settings → Tools.
        ENABLE_DIRECT_CONNECTIONS = "True";
        MCP_INITIALIZE_TIMEOUT = "30";
      }
      // lib.optionalAttrs cfg.features.evaluationArena {
        ENABLE_MESSAGE_RATING = "True";
        ENABLE_EVALUATION_ARENA_MODELS = "True";
      }
      // lib.optionalAttrs cfg.search.enable {
        # Web search via local SearXNG container, JSON output enabled by the
        # bundled settings.yml. The `<query>` placeholder is filled by Open
        # WebUI per request.
        ENABLE_WEB_SEARCH = "True";
        WEB_SEARCH_ENGINE = "searxng";
        WEB_SEARCH_RESULT_COUNT = "3";
        WEB_SEARCH_CONCURRENT_REQUESTS = "10";
        SEARXNG_QUERY_URL = "http://127.0.0.1:${toString cfg.search.port}/search?q=<query>&format=json";
      }
      // lib.optionalAttrs cfg.documents.enable {
        # Apache Tika takes uploaded files and returns clean extracted text,
        # which Open WebUI then embeds for RAG. Massively better than the
        # built-in extractor for PDFs and Office docs.
        CONTENT_EXTRACTION_ENGINE = "tika";
        TIKA_SERVER_URL = "http://127.0.0.1:${toString cfg.documents.port}";
      }
      // lib.optionalAttrs cfg.codeInterpreter.enable {
        # The auth token comes from /var/lib/ai-server/secrets/env via
        # EnvironmentFile below (we don't inline the secret here so it
        # doesn't leak into the Nix store).
        ENABLE_CODE_INTERPRETER = "True";
        CODE_INTERPRETER_ENGINE = "jupyter";
        CODE_INTERPRETER_JUPYTER_URL = "http://127.0.0.1:${toString cfg.codeInterpreter.port}";
        CODE_INTERPRETER_JUPYTER_AUTH = "token";
      };
    };

    # Open WebUI reads the Jupyter token from this file; the same file is
    # consumed by jupyter.service so both ends share the value. The leading
    # `-` makes the file optional — if ai-server-secrets hasn't run yet, the
    # code-interpreter feature is silently degraded instead of preventing
    # the rest of Open WebUI from starting.
    systemd.services.open-webui.serviceConfig.EnvironmentFile =
      lib.optional cfg.codeInterpreter.enable "-/var/lib/ai-server/secrets/env"
      ++ lib.optional cfg.sso.enable config.sops.templates."open-webui-oauth".path;

    # The OIDC client secret as an env file: systemd reads it as root before
    # the service drops to its dynamic user, so root:0400 is right
    sops.secrets."open-webui-oidc-secret" = lib.mkIf cfg.sso.enable {
      sopsFile = "${inputs.nix-vault}/secrets/common.yaml";
      key = "sso/clients/${cfg.sso.clientId}";
    };
    sops.templates."open-webui-oauth" = lib.mkIf cfg.sso.enable {
      content = "OAUTH_CLIENT_SECRET=${config.sops.placeholder."open-webui-oidc-secret"}";
      mode = "0400";
    };

    # Open WebUI 0.9.x (nixpkgs 26.05) calls Python's Path.expanduser(), which
    # throws "Could not determine home directory" under DynamicUser when $HOME
    # is unset. Point HOME at its writable StateDirectory.
    systemd.services.open-webui.environment.HOME = "/var/lib/open-webui";

    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [
      cfg.ollamaPort
      cfg.webuiPort
    ]
    ++ lib.optional cfg.comfyui.enable cfg.comfyui.port
    ++ lib.optional cfg.voice.enable cfg.voice.port
    ++ lib.optional cfg.swedishVoice.enable cfg.swedishVoice.port
    ++ lib.optionals cfg.gpuStt.enable (
      [ cfg.gpuStt.port ] ++ lib.mapAttrsToList (_: l: l.port) cfg.gpuStt.languages
    );
    # NOTE: search/documents/codeInterpreter ports are deliberately not
    # exposed on tailscale0 — they're loopback-only, called server-to-server
    # by Open WebUI.

    # GPU compute runtime (ROCm OpenCL ICD) from the graphics module
    my.graphics.compute = mkDefault true;

    environment.systemPackages = [ pkgs.rocmPackages.rocminfo ];

    # Some ROCm-aware tools expect a usable /opt/rocm/hip path.
    systemd.tmpfiles.rules = [
      "L+ /opt/rocm/hip - - - - ${pkgs.rocmPackages.clr}"
    ]
    ++ lib.optionals cfg.comfyui.enable [
      # 0775 root:wheel so admins can drop models in without sudo. The
      # container runs as root inside, so write access is unaffected.
      "d ${cfg.comfyui.dataDir} 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/models 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/models/checkpoints 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/models/vae 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/models/loras 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/models/clip 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/models/controlnet 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/models/upscale_models 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/models/embeddings 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/output 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/input 0775 root wheel -"
      "d ${cfg.comfyui.dataDir}/user 0775 root wheel -"
    ]
    ++ lib.optionals cfg.voice.enable [
      # 1000:1000 matches the container's `ubuntu` user so Speaches can write
      # the model cache. On home-desktop UID 1000 is also the admin user, so
      # files can still be dropped here manually without sudo.
      "d ${cfg.voice.dataDir} 0775 1000 1000 -"
      "d ${cfg.voice.dataDir}/hub 0775 1000 1000 -"
    ]
    ++ lib.optionals cfg.search.enable [
      "d ${cfg.search.dataDir} 0775 root wheel -"
    ]
    ++ lib.optionals cfg.codeInterpreter.enable [
      # jovyan (1000:100) is the container default user for jupyter images.
      "d ${cfg.codeInterpreter.dataDir} 0775 1000 100 -"
    ]
    ++ lib.optionals (cfg.codeInterpreter.enable || cfg.search.enable) [
      # Shared secrets dir, populated once by ai-server-secrets.service.
      "d /var/lib/ai-server 0750 root root -"
      "d /var/lib/ai-server/secrets 0750 root root -"
    ];

    # One-shot that generates random Jupyter and SearXNG secrets on first
    # boot. Both files live on disk under root:root 0600; consumers read
    # them via systemd EnvironmentFile. Re-runs are no-ops once the file
    # exists, so the values are stable across reboots until the file is
    # deleted manually.
    systemd.services.ai-server-secrets = lib.mkIf (cfg.codeInterpreter.enable || cfg.search.enable) {
      description = "Bootstrap shared secrets for ai-server sidecars";
      wantedBy = [ "multi-user.target" ];
      before = [
        "open-webui.service"
      ]
      ++ lib.optional cfg.codeInterpreter.enable "jupyter.service"
      ++ lib.optional cfg.search.enable "searxng.service";

      path = [ pkgs.openssl ];

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };

      script = ''
        set -eu
        install -d -m 0750 /var/lib/ai-server/secrets
        if [ ! -f /var/lib/ai-server/secrets/env ]; then
          umask 077
          JT=$(openssl rand -hex 32)
          SS=$(openssl rand -hex 32)
          cat > /var/lib/ai-server/secrets/env <<EOF
        JUPYTER_TOKEN=$JT
        CODE_INTERPRETER_JUPYTER_AUTH_TOKEN=$JT
        SEARXNG_SECRET=$SS
        EOF
          chmod 0600 /var/lib/ai-server/secrets/env
        fi
      '';
    };

    # Sidecar containers. Each keeps a plain unit name (comfyui.service, ...)
    # via serviceName, so the units ordering against them are unaffected. All
    # listeners are loopback-only or host-networked (so the NixOS firewall,
    # which opens only tailscale0, applies); Docker's published ports would
    # bypass it.
    virtualisation.oci-containers = {
      backend = "docker";
      containers = {
        comfyui = mkIf cfg.comfyui.enable {
          serviceName = "comfyui";
          # Built locally from ./comfyui (see the unit's preStart below)
          image = "comfyui-rocm:local";
          pull = "never";
          devices = [
            "/dev/kfd"
            "/dev/dri"
          ];
          environment = {
            # Tell PyTorch's HIP allocator to release VRAM more aggressively
            # back to the OS / driver when tensors are freed. Helps when
            # switching between models or running many workflows in a row.
            PYTORCH_HIP_ALLOC_CONF = "garbage_collection_threshold:0.8,max_split_size_mb:512";
          };
          volumes = [
            "${cfg.comfyui.dataDir}/models:/opt/ComfyUI/models"
            "${cfg.comfyui.dataDir}/output:/opt/ComfyUI/output"
            "${cfg.comfyui.dataDir}/input:/opt/ComfyUI/input"
            "${cfg.comfyui.dataDir}/user:/opt/ComfyUI/user"
          ];
          extraOptions = [
            "--security-opt=seccomp=unconfined"
            # Hard memory cap so a runaway ComfyUI gets OOM-killed by the kernel
            # rather than dragging the whole host into swap thrashing. 12 GB is
            # generous for SDXL on this 16 GB host; bump if you start running
            # heavier image models (Flux dev) and have RAM headroom.
            "--memory=12g"
            "--memory-swap=12g"
            "--network=host"
            # ComfyUI's python is PID 1 in the container and ignores
            # docker's SIGTERM (no handler); the stop ended in a SIGKILL
            # after 10 s and the unit in "failed" (exit 137) at every idle
            # stop. SIGINT is a KeyboardInterrupt to python, which ComfyUI
            # takes as "stop the server" and exits cleanly
            "--stop-signal=SIGINT"
          ];
          # --lowvram: keep the UNet split across CPU+GPU and minimise the
          # CPU-side mirror of model weights. Slightly slower per generation,
          # dramatically less system RAM. Right fit for "VRAM > free RAM"
          # hosts like this one.
          cmd = [
            "python"
            "main.py"
            "--listen"
            (innerHost "comfyui")
            "--port"
            (toString (inner "comfyui" cfg.comfyui.port))
            "--lowvram"
          ];
        };

        speaches = mkIf cfg.voice.enable {
          serviceName = "speaches";
          image = cfg.voice.image;
          pull = "always";
          environment = {
            UVICORN_HOST = innerHost "speaches";
            UVICORN_PORT = toString (inner "speaches" cfg.voice.port);
          };
          volumes = [ "${cfg.voice.dataDir}:/home/ubuntu/.cache/huggingface" ];
          extraOptions = [ "--network=host" ];
        };

        searxng = mkIf cfg.search.enable {
          serviceName = "searxng";
          image = cfg.search.image;
          pull = "always";
          ports = [ "127.0.0.1:${toString (inner "searxng" cfg.search.port)}:8080" ];
          environment.SEARXNG_BASE_URL = "http://localhost:${toString cfg.search.port}/";
          volumes = [
            "${./searxng}/settings.yml:/etc/searxng/settings.yml:ro"
            "${cfg.search.dataDir}:/var/cache/searxng"
          ];
          # Forward only SEARXNG_SECRET from the unit's EnvironmentFile
          extraOptions = [
            "-e"
            "SEARXNG_SECRET"
          ];
        };

        tika = mkIf cfg.documents.enable {
          serviceName = "tika";
          image = cfg.documents.image;
          pull = "always";
          ports = [ "127.0.0.1:${toString (inner "tika" cfg.documents.port)}:9998" ];
        };

        jupyter = mkIf cfg.codeInterpreter.enable {
          serviceName = "jupyter";
          image = cfg.codeInterpreter.image;
          pull = "always";
          ports = [ "127.0.0.1:${toString (inner "jupyter" cfg.codeInterpreter.port)}:8888" ];
          volumes = [ "${cfg.codeInterpreter.dataDir}:/home/jovyan/work" ];
          environment = {
            JUPYTER_ENABLE_LAB = "yes";
            GRANT_SUDO = "no";
            RESTARTABLE = "yes";
          };
          # Forward only JUPYTER_TOKEN from the unit's EnvironmentFile
          extraOptions = [
            "-e"
            "JUPYTER_TOKEN"
          ];
          cmd = [
            "start-notebook.py"
            "--ServerApp.ip=0.0.0.0"
            "--ServerApp.allow_origin=*"
            "--ServerApp.disable_check_xsrf=True"
          ];
        };
      };
    };

    # What the generated units need on top of oci-containers' defaults
    systemd.services = {
      comfyui = mkIf cfg.comfyui.enable {
        # Layer-cached; the first run pulls the ~15 GB rocm/pytorch base image.
        # A Dockerfile edit changes the context path, so a rebuild picks it up.
        preStart = mkBefore "${pkgs.docker_29}/bin/docker build --pull=false -t comfyui-rocm:local ${./comfyui}";
        serviceConfig.TimeoutStartSec = mkForce "2h";
      };
      speaches.serviceConfig.TimeoutStartSec = mkIf cfg.voice.enable (mkForce "30min");
      searxng = mkIf cfg.search.enable {
        after = [ "ai-server-secrets.service" ];
        requires = [ "ai-server-secrets.service" ];
        serviceConfig.EnvironmentFile = "/var/lib/ai-server/secrets/env";
      };
      jupyter = mkIf cfg.codeInterpreter.enable {
        after = [ "ai-server-secrets.service" ];
        requires = [ "ai-server-secrets.service" ];
        serviceConfig.EnvironmentFile = "/var/lib/ai-server/secrets/env";
      };
    };

    systemd.services.kokoro-sv = mkIf cfg.swedishVoice.enable {
      description = "Swedish voice (kokoro-sv, ${cfg.swedishVoice.voice})";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      serviceConfig = {
        ExecStart = escapeShellArgs [
          (getExe kokoroSv.server)
          "--uri"
          "tcp://0.0.0.0:${toString cfg.swedishVoice.port}"
          "--name"
          cfg.swedishVoice.voice
          "--model"
          kokoroSv.own.${cfg.swedishVoice.voice}.model
          "--voicepack"
          kokoroSv.own.${cfg.swedishVoice.voice}.voicepack
          "--config"
          kokoroSv.config
          "--g2p"
          kokoroSv.g2p
          "--threads"
          (toString cfg.swedishVoice.threads)
          "--speed"
          (toString cfg.swedishVoice.speed)
        ];
        DynamicUser = true;
        # Libraries it imports look for a home and a cache
        Environment = [
          "HOME=/var/cache/kokoro-sv"
          "HF_HUB_OFFLINE=1"
        ];
        CacheDirectory = "kokoro-sv";
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    systemd.services.whisper-gpu = mkIf cfg.gpuStt.enable (
      whisperServer null cfg.gpuStt.model cfg.gpuStt.port
    );

    systemd.services.speaches-pull-models = mkIf cfg.voice.enable {
      description = "Pre-pull STT/TTS models into Speaches";
      # Through the socket when on demand: a Requires on the container would
      # keep it running for as long as this oneshot stays active
      after = [ (if onDemand ? speaches then "speaches-proxy.socket" else "speaches.service") ];
      requires = [ (if onDemand ? speaches then "speaches-proxy.socket" else "speaches.service") ];
      wantedBy = [ "multi-user.target" ];

      path = [ pkgs.curl ];

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        # First pull downloads from Hugging Face; can be slow.
        TimeoutStartSec = "30min";
      };

      script = ''
        set -u
        BASE="http://127.0.0.1:${toString cfg.voice.port}"

        # Wait for Speaches to be ready (it takes a few seconds after the
        # container is up before /v1/models responds).
        for _ in $(seq 1 60); do
          if curl -sf "$BASE/v1/models" >/dev/null; then
            break
          fi
          sleep 2
        done

        # Pull is idempotent — POST again on an already-cached model is fast.
        for model in '${cfg.voice.sttModel}' '${cfg.voice.ttsModel}'; do
          echo "speaches: pulling $model"
          curl -sf -X POST "$BASE/v1/models/$model" || \
            echo "speaches: pull failed for $model (will retry on next boot)"
        done
      '';
    };

  };
}
