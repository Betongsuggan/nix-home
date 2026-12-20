# 3D Printing

3D printing toolchain: the PrusaSlicer slicer, and optionally CAD modelling tools
(OpenSCAD dev snapshot, FreeCAD).

The option namespace is `my.printing-3d`, matching the directory (Nix identifiers can't start with a digit, hence not `3d-printing`).

## Usage

```nix
my.printing-3d = {
  enable = true;
  cad.enable = true; # optional: OpenSCAD + FreeCAD
};
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Install PrusaSlicer (from nixpkgs unstable) |
| cad.enable | bool | false | Also install OpenSCAD (dev snapshot, from unstable) and FreeCAD (26.3, upstream AppImage) |

## Notes

- PrusaSlicer comes from `pkgs.unstable` (2.9.8 at the current pin) since the stable
  channel lags upstream releases. The PrusaSlicer 3.0 preview (beta 1 since 2026-12-16) is
  Linux-distributed only as a Flatpak on flathub-beta and is deliberately not used
  here; 3.0 will arrive through this module once it's released as stable and packaged
  in nixpkgs (after a `nix flake update` of the `nixpkgs-unstable` input).
- OpenSCAD uses the `openscad-unstable` dev-snapshot attribute (much newer features
  than the 2021 stable release), taken from the unstable channel where the snapshot
  is months fresher.
- FreeCAD 26.3 (2026-12-03, the first calendar-versioned release after 1.1) comes from
  upstream's AppImage (`freecad-appimage.nix`, `appimageTools.wrapType2`), because
  nixpkgs is still at 1.1.4 (update PR NixOS/nixpkgs#597281). It runs on its bundled
  Qt6, natively on Wayland; `QT_QPA_PLATFORM` is ignored, use `FREECAD_QT_QPA_PLATFORM`.
  Updates are by hand: bump `version` and `hash` (the release asset's sha256 digest).
  Once nixpkgs has 26.3 or newer, delete the file and go back to `freecad-wayland`.
