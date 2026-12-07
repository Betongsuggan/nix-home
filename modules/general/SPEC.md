# General

The everyday CLI toolset for every user, headless machines included: system monitoring, archives, hardware diagnostics, YubiKey management. Enabled for everyone by the base Home Manager profile.

## Usage

```nix
my.general.enable = true;
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable the everyday CLI toolset |

## Notes

- Enables dconf and sets `XDG_DATA_HOME`.
- Packages: jq, lf, lm_sensors, lshw, pciutils, usbutils, powertop, p7zip, unzip, zip, exfat, gnumake, openssl, silver-searcher, ls-lint, yubikey-manager, dconf.
- `btm` (bottom, `programs.bottom`) is the GPU-aware process monitor, with per-process GPU attribution: on AMD and Intel it reads each process's DRM `fdinfo` (`gpu%` from the engine times, `gmem%` from VRAM), NVIDIA goes through NVML; the memory widget lists every GPU's VRAM and the temperature widget the GPU sensors. Sort with `C` (GPU usage) and `M` (GPU memory), search with `gpu% > 0`. No GPU-utilization graph of its own.
- `btop` (`programs.btop`, themed through `stylix.targets.btop`) sits next to it for the overview; it has no per-process GPU attribution. htop is not installed (dropped 2026-10-31).
- GUI apps (imv, zathura) come with the Home Manager `desktop` profile (`modules/profiles/home.nix`); `ryzenadj` is a system package on AMD machines (power-management with `cpuVendor = "amd"`, gaming-station).
