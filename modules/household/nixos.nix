# The household's people (lib/household.json, written by the `household`
# command) turned into what they need on this host: a login at the identity
# provider and an account in Nextcloud. See SPEC.md
{
  config,
  lib,
  inputs,
  ...
}:
with lib;

let
  inherit (inputs.self.lib.household) people;
in
{
  config = mkMerge [
    # A login for each person, where the identity provider runs. They get
    # their credential (a passkey) from a reset link, not from here
    (mkIf config.my.sso.enable {
      my.sso.persons = mapAttrs (_: person: {
        displayName = person.name;
        mail = person.email;
      }) people;
    })

    # A Nextcloud account of the same name. It exists before the person has
    # ever logged in, so that things can be shared with them; a login through
    # the identity provider then lands on it (same user id). The password is
    # random and never used
    (mkIf (config.my.nextcloud.enable && people != { }) {
      systemd.services.nextcloud-household = {
        description = "Nextcloud accounts of the household";
        after = [ "nextcloud-setup.service" ];
        requires = [ "nextcloud-setup.service" ];
        wantedBy = [ "multi-user.target" ];
        path = [ config.services.nextcloud.occ ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = concatStrings (
          mapAttrsToList (login: person: ''
            if ! nextcloud-occ user:info ${escapeShellArg login} >/dev/null 2>&1; then
              OC_PASS=$(head -c 32 /dev/urandom | base64) nextcloud-occ user:add \
                --password-from-env \
                --display-name ${escapeShellArg person.name} \
                --email ${escapeShellArg person.email} \
                ${escapeShellArg login}
            fi
          '') people
        );
      };
    })
  ];
}
