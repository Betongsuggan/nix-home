# Every overlay applied to the fleet's nixpkgs, in order.
inputs: [
  inputs.nur.overlays.default
  (import ./flake-inputs.nix inputs)
  (import ./unstable.nix inputs)
  (import ./music.nix inputs)
  (import ./framework-tool.nix)
  (import ./aws-cdk.nix)
  (import ./pam-fprint-grosshack.nix)
  (import ./gnome-keyring.nix)
  (import ./niri.nix inputs)
]
