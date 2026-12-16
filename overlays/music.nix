# `pkgs.musicPkgs.<name>`: the package set Music Assistant comes from, pinned
# on its own (flake input `nixpkgs-music`) so that it can be bumped alone.
inputs: final: prev: {
  musicPkgs = import inputs.nixpkgs-music {
    system = prev.stdenv.hostPlatform.system;
    config.allowUnfree = true;
  };
}
