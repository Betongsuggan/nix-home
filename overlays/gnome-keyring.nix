# gnome-keyring 50.0 aborts when a program asks for an encrypted session
# (OpenSession, dh-ietf) and leaves the bus before the call is handled: the
# negotiation then fails without an error, and the daemon answers with an
# empty value, which GLib aborts on. A daemon started again by D-Bus comes up
# locked, and every app's next use asks for the password (bits, 2026-12-20:
# 02:54 and 15:56). The patch answers that call with a D-Bus error instead.
# Used by modules/password-manager (the session's Secret Service)
(final: prev: {
  gnome-keyring = prev.gnome-keyring.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./gnome-keyring-open-session.patch ];
  });

  # bitwarden-desktop runs its tests against gnome-keyring (nativeCheckInputs);
  # the patched one would change its hash and force an Electron + Rust build
  # from source. The tests don't need the fix, so they get the stock keyring
  # and the package stays the one in cache.nixos.org.
  bitwarden-desktop = prev.bitwarden-desktop.override { inherit (prev) gnome-keyring; };
})
