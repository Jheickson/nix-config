{ pkgs, inputs, ... }:

{
  imports = [
    inputs.tide-island.nixosModules.default
  ];

  programs.tide-island = {
    enable = true;
    package = inputs.tide-island.packages.${pkgs.stdenv.hostPlatform.system}.default;

    # Allows the battery panel to toggle charge thresholds / conservation mode.
    batteryPermissions.enable = true;
  };

  # System-level deps Tide Island uses for Bluetooth, power profiles, and
  # calendar events (previously enabled via modules/nixos/programs/noctalia.nix).
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  services.power-profiles-daemon.enable = true;
  services.gnome.evolution-data-server.enable = true;
}
