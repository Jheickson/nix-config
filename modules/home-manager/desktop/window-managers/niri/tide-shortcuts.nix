# Single source of truth for Tide Island shortcuts.
#
# `niri` entries become actual binds in niri/binds.nix and feed the Tide Island
# settings app via `shortcutBindings` in ~/.config/tide-island/userconfig.json.
# `configApp` also lists Tide's supported actions that are intentionally
# unbound so the settings app doesn't fall back to its own default chords.
let
  ipc = chord: mods: key: target: method: {
    inherit chord target method;
    app = {
      inherit mods key target method;
    };
  };

  unbound = target: method: {
    mods = "";
    key = "";
    inherit target method;
  };

  niri = [
    (ipc "Mod+Space" "SUPER" "space" "spotlight" "toggle")
    (ipc "Mod+0" "SUPER" "0" "tide" "swipeRight")
    (ipc "Mod+Y" "SUPER" "Y" "tide" "swipeLeft")
    (ipc "Mod+U" "SUPER" "U" "privacy" "toggle")
    (ipc "Mod+D" "SUPER" "D" "tide" "toggleApplicationLauncher")
    (ipc "Mod+B" "SUPER" "B" "tide" "toggleClipboard")
    (ipc "Mod+G" "SUPER" "G" "glance" "toggle")
    (ipc "Mod+K" "SUPER" "K" "tide" "toggleWeather")
    (ipc "Mod+M" "SUPER" "M" "tide" "togglePlayer")
    (ipc "Mod+N" "SUPER" "N" "tide" "toggleNotificationCenter")
    (ipc "Mod+C" "SUPER" "C" "tide" "toggleControlCenter")
    (ipc "Mod+Escape" "SUPER" "Escape" "tide" "togglePowerMenu")
    (ipc "Mod+Alt+N" "SUPER ALT" "N" "island" "toggleStyle")
    (ipc "Mod+Alt+R" "SUPER ALT" "R" "recorder" "toggle")
    {
      chord = "Mod+L";
      script = "tide-island-lock";
      app = {
        mods = "SUPER";
        key = "L";
        target = "lock";
        method = "lock";
      };
    }
  ];
in
{
  inherit niri;

  configApp =
    map (shortcut: shortcut.app) niri
    ++ [
      (unbound "tide" "showClock")
      (unbound "tide" "showTimer")
      (unbound "tide" "toggleWallpaperPicker")
      (unbound "tide" "toggleFileShelf")
      (unbound "tide" "toggleCalendar")
      (unbound "island" "toggle")
      (unbound "recorder" "toggleMic")
      (unbound "recorder" "saveReplay")
    ];
}
