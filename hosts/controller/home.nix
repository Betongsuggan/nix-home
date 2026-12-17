# What the home does by itself: the automations of this particular home, on
# the devices declared in system.nix (my.home-automation). Written here,
# run by Home Assistant with no language model involved; see
# modules/home-automation/SPEC.md. Messages are in Swedish, the home's
# language.
{ config, ... }:
let
  inherit (config.my.home-automation) announce;
in
{
  my.home-automation.automations = {
    # The printer says so when a print is done (PrusaLink's state goes from
    # printing to finished)
    print_finished = {
      alias = "Säg till när en utskrift är klar";
      triggers = [
        {
          trigger = "state";
          entity_id = "sensor.prusa_core_one";
          from = "printing";
          to = "finished";
        }
      ];
      actions = [
        (announce "Utskriften {{ states('sensor.prusa_core_one_filename') }} är klar.")
      ];
    };
  };
}
