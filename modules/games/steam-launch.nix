# Shell text that starts a command through its Steam shortcut (a non-Steam
# game), so Steam Input and the overlay cover it; the shortcut is added first
# if Steam doesn't have it yet. Used by wineApps and by the Moonlight client
# (modules/game-streaming). The caller's script needs procps on PATH.
#
# `run` is the command the shortcut points at. Steam matches the shortcut by
# it, so it must be a path that stays put across rebuilds (a profile path)
{ lib, pkgs }:
let
  steamShortcut = pkgs.writers.writePython3 "steam-shortcut" {
    libraries = [ pkgs.python3Packages.vdf ];
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./steam-shortcut.py);
in
{ run, displayName }:
let
  shortcut =
    mode: "${steamShortcut} ${mode} ${lib.escapeShellArg run} ${lib.escapeShellArg displayName}";
in
''
  status=0
  id=$(${shortcut "check"}) || status=$?
  # No Steam account on this machine yet: run it directly
  [ "$status" -ne 2 ] || exec ${run} "$@"
  if [ "$status" -ne 0 ]; then
    # Steam rewrites shortcuts.vdf from memory on exit, so it has to
    # be stopped while the shortcut is added (once per host)
    if pgrep -x steam >/dev/null; then
      steam -shutdown >/dev/null 2>&1 || true
      for _ in $(seq 30); do pgrep -x steam >/dev/null || break; sleep 1; done
    fi
    id=$(${shortcut "add"})
  fi
  # A launch handed to a Steam that is still starting (shortcuts not
  # loaded yet) hangs as pending until cancelled; start Steam first
  # and send the launch once its UI process is up
  if ! pgrep -x steam >/dev/null; then
    setsid steam -silent >/dev/null 2>&1 &
    for _ in $(seq 60); do pgrep -f steamwebhelper >/dev/null && break; sleep 1; done
    sleep 5
  fi
  exec steam "steam://rungameid/$id"
''
