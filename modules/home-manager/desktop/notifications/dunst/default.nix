{
  ...
}:

{
  # Tide Island does not claim `org.freedesktop.Notifications` itself: it
  # watches Notify calls on D-Bus and renders the notification in the island,
  # while relying on a real daemon for the bus name, history, actions, and
  # closing (it calls `dunstctl` when available). Dunst fills that role here;
  # Stylix themes its font and urgency colors automatically.
  #
  # Popups are pushed off-screen so only Tide Island's capsule is visible;
  # dunst still owns the bus name and keeps notifications actionable.
  services.dunst = {
    enable = true;

    settings = {
      global = {
        follow = "none";
        width = 1;
        height = 1;
        origin = "top-right";
        offset = "(10000, 10000)";
        frame_width = 0;
        padding = 0;
        horizontal_padding = 0;
        separator_height = 0;
        transparency = 100;
        icon_position = "off";
        format = "<b>%s</b>\\n%b";
      };

      urgency_low.timeout = 8;
      urgency_normal.timeout = 12;
      urgency_critical.timeout = 0;
    };
  };
}
