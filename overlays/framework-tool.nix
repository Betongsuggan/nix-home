(final: prev: {
  # Framework's `framework_tool` (EC access: charge limit, LEDs, firmware
  # versions). The release channel stays several versions behind and new
  # machines are only known to newer ones (bits: 13 Pro, Panther Lake).
  # nixos-hardware's Framework modules install `pkgs.framework-tool`.
  framework-tool = prev.unstable.framework-tool;
})
