{ pkgs, inputs, config, ... }:

let
  inherit (config.lib.stylix) colors;

  system = pkgs.stdenv.hostPlatform.system;
  tideIslandPackage = inputs.tide-island.packages.${system}.default;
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
}
