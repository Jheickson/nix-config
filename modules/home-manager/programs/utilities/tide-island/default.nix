{ pkgs, inputs, config, stylixConfig, ... }:

let
  inherit (config.lib.stylix) colors;

  fontFamily = stylixConfig.font.name;
  tideShortcuts = import ../../../desktop/window-managers/niri/tide-shortcuts.nix;
  system = pkgs.stdenv.hostPlatform.system;

  # Tide Island settings merged into userconfig.json on every activation.
  # Mirrors the current settings app state so a fresh userconfig keeps them.
  managedUserConfig = {
    iconFontFamily = fontFamily;
    textFontFamily = fontFamily;
    heroFontFamily = fontFamily;
    timeFontFamily = fontFamily;
    shortcutBindings = tideShortcuts.configApp;
    dynamicIslandRestingState = "custom";
    dynamicIslandLeftSwipeItems = [
      "time"
      "date"
      "workspace"
      "battery"
      "cpu"
      "ram"
      "volume"
      "cava"
      "albumcover"
      "trackname"
    ];
    clockFormat = "24";
    islandStyle = "notch";
    islandAutoHideEnabled = false;
    islandAboveFullscreen = false;
    hoverExpandAction = 0;
    lyricsCavaEnabled = true;
    weatherLocation = "Santarem, Pará";
  };
  # Upstream v1.5.0 reads `dynamicIslandRestingState` in QML but never exposes
  # it from UserConfigBackend, so the key in userconfig.json is ignored and the
  # island always boots on the clock capsule. Patch the backend to load it and
  # the shell to apply it on startup.
  tideIslandPackage = inputs.tide-island.packages.${system}.default.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ./dynamic-island-resting-state.patch
      ./settings-app-fonts.patch
    ];

    # Upstream CMake creates tide-island-lock with
    # $ENV{DESTDIR}${CMAKE_INSTALL_PREFIX}; under Nix both are $out, so the
    # symlink fails to create and `tide-island-lock` is missing from bin/.
    # Recreate it after install/fixup and point the desktop entries at the
    # Nix store instead of /usr/bin.
    postFixup = (old.postFixup or "") + ''
      ln -sf tide-island "$out/bin/tide-island-lock"
      for desktopFile in "$out/share/applications"/tide-island*.desktop; do
        substituteInPlace "$desktopFile" --replace "/usr/bin/" "$out/bin/"
      done
    '';
  });
  quickshellPackage = inputs.tide-island.inputs.quickshell.packages.${system}.default;

  # Stylix-derived palette for Tide Island. Tide reads this file on startup and
  # hot-reloads it when it changes. Keys mirror templates/tide-island-colors.json.
  palette = {
    primary = "#${colors.base0D}";
    on_primary = "#${colors.base00}";
    primary_container = "#${colors.base02}";
    on_primary_container = "#${colors.base05}";
    secondary = "#${colors.base0E}";
    on_secondary = "#${colors.base00}";
    secondary_container = "#${colors.base01}";
    on_secondary_container = "#${colors.base05}";
    tertiary = "#${colors.base09}";
    on_tertiary = "#${colors.base00}";
    tertiary_container = "#${colors.base01}";
    on_tertiary_container = "#${colors.base05}";
    error = "#${colors.base08}";
    on_error = "#${colors.base00}";
    surface = "#${colors.base00}";
    on_surface = "#${colors.base05}";
    surface_variant = "#${colors.base01}";
    on_surface_variant = "#${colors.base04}";
    outline = "#${colors.base03}";
    outline_variant = "#${colors.base02}";
    inverse_primary = "#${colors.base0A}";
    surface_container_lowest = "#${colors.base00}";
    surface_container_low = "#${colors.base01}";
    surface_container = "#${colors.base01}";
    surface_container_high = "#${colors.base02}";
    surface_container_highest = "#${colors.base03}";
    battery_charging = "#${colors.base0D}";
    battery_high = "#${colors.base0D}";
    battery_medium = "#${colors.base0E}";
    battery_low = "#${colors.base09}";
    battery_critical = "#${colors.base08}";
  };
in
{
  imports = [
    inputs.tide-island.homeManagerModules.default
  ];

  programs.tide-island = {
    enable = true;
    package = tideIslandPackage;

    # systemd user service: starts with graphical-session.target and restarts
    # automatically on failure (same startup pattern previously used by Noctalia).
    systemd.enable = true;
  };

  # Tide Island's keybindings invoke `quickshell ipc call`; install the same
  # Quickshell build that tide-island itself is wrapped with.
  home.packages = [ quickshellPackage ];

  home.file.".config/tide-island/colors.json".text = builtins.toJSON {
    colors = palette;
  };

  # Tide Island stores user tweaks (island style, sizes, etc.) in
  # userconfig.json and its settings app writes that file directly, so keeping
  # it as a read-only HM symlink would break the app. Instead merge the managed
  # settings (Stylix fonts, Niri shortcut bindings, island settings) into the
  # existing JSON on every activation; Tide hot-reloads the file.
  home.activation.tideIslandConfig = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    set -eu
    configDir="$HOME/.config/tide-island"
    configFile="$configDir/userconfig.json"
    ${pkgs.coreutils}/bin/mkdir -p "$configDir"
    if [ ! -e "$configFile" ]; then
      printf '{}\n' > "$configFile"
    fi
    ${pkgs.jq}/bin/jq --indent 4 \
      --argjson managed '${builtins.toJSON managedUserConfig}' \
      '. + $managed' "$configFile" > "$configFile.tmp"
    ${pkgs.coreutils}/bin/mv "$configFile.tmp" "$configFile"
  '';
}
