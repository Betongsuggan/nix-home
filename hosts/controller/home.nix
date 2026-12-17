# What the home does by itself: the automations of this particular home, on
# the devices declared in system.nix (my.home-automation). Written here,
# run by Home Assistant with no language model involved; see
# modules/home-automation/SPEC.md. Messages are in Swedish, the home's
# language, unless the request was English.
{ config, ... }:
let
  inherit (config.my.home-automation) announce;

  weather = "weather.smhi_home";
  calendar = "calendar.personal";
  price = "sensor.nord_pool_se3";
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

    # "God morgon": today's weather, what is in the calendar and what
    # electricity costs. A sentence Home Assistant recognises itself, so the
    # answer comes at once and does not need the language model (or the
    # machine it runs on) to be awake
    morning_brief = {
      alias = "God morgon";
      triggers = [
        {
          trigger = "conversation";
          command = [
            "god morgon"
            "godmorgon"
            "good morning"
          ];
        }
      ];
      actions = [
        {
          action = "weather.get_forecasts";
          target.entity_id = weather;
          data.type = "daily";
          response_variable = "forecast";
          continue_on_error = true;
        }
        {
          action = "calendar.get_events";
          target.entity_id = calendar;
          data = {
            start_date_time = "{{ now().isoformat() }}";
            end_date_time = "{{ today_at('23:59:59').isoformat() }}";
          };
          response_variable = "agenda";
          continue_on_error = true;
        }
        {
          set_conversation_response = ''
            {%- set english = 'good' in trigger.sentence | lower -%}
            {%- set words = {
              'sunny': ['soligt', 'sunny'], 'clear-night': ['klart', 'clear'],
              'partlycloudy': ['halvklart', 'partly cloudy'], 'cloudy': ['molnigt', 'cloudy'],
              'rainy': ['regn', 'rain'], 'pouring': ['ösregn', 'heavy rain'],
              'snowy': ['snö', 'snow'], 'snowy-rainy': ['snöblandat regn', 'sleet'],
              'fog': ['dimma', 'fog'], 'windy': ['blåsigt', 'windy'],
              'lightning': ['åska', 'thunder'], 'lightning-rainy': ['åska och regn', 'thunder and rain'] } -%}
            {{ 'Good morning!' if english else 'God morgon!' }}
            {%- if forecast is defined and forecast['${weather}'].forecast %}
            {%- set day = forecast['${weather}'].forecast[0] %}
            {%- set sky = words.get(day.condition, [day.condition, day.condition])[1 if english else 0] %}
            {{ ' Today: ' ~ sky ~ ', up to ' ~ (day.temperature | round) ~ ' degrees.' if english
               else ' Idag blir det ' ~ sky ~ ' och upp till ' ~ (day.temperature | round) ~ ' grader.' }}
            {%- endif %}
            {%- if agenda is defined %}
            {%- set events = agenda['${calendar}'].events %}
            {%- if events %}
            {{ ' In the calendar: ' if english else ' I kalendern: ' }}
            {%- for event in events -%}
            {{ event.summary }}{{ (' at ' if english else ' klockan ') ~ (event.start | as_datetime | as_local).strftime('%H:%M') if 'T' in event.start else "" }}{{ ', ' if not loop.last else '.' }}
            {%- endfor %}
            {%- else %}
            {{ ' Nothing in the calendar today.' if english else ' Inget i kalendern idag.' }}
            {%- endif %}
            {%- endif %}
            {%- if has_value('${price}_current_price') %}
            {{ ' Electricity costs ' if english else ' Elen kostar ' }}{{ (states('${price}_current_price') |{{ (states('${price}_lowest_price') | float | round(2) | string) if english else (states('${price}_lowest_price') | float | round(2) | string | replace('.', ',')) }}| round(2) | string) if english else (states('${price}_current_price') | float | round(2) | string | replace('.', ',')) }}| float | round(2) }}{{ ' kronor per kilowatt hour now' if english else ' kronor per kilowattimme nu' }}
            {%- if has_value('${price}_lowest_price') %}{{ ', and ' if english else ', och som lägst ' }}{{ states('${price}_lowest_price') | float | round(2) }}{{ ' at the lowest today' if english else ' idag' }}{% endif %}.
            {%- endif %}
          '';
        }
      ];
    };
  };
}
