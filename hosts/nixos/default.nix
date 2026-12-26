# NixOS System Configuration
# Composition only — system-wide config split across focused modules
# under modules/nixos/. Host-unique settings (hostName, stateVersion)
# stay inline below.

{
  pkgs,
  inputs,
  stylixConfig,
  ...
}:

{
  imports = [
    # Hardware (host-local, not committed-clean — adapt before reusing)
    ./hardware-configuration.nix

    # Shared
    ../../modules/shared/stylix.nix
    ../../modules/shared/nixpkgs-config.nix

    # Home Manager
    inputs.home-manager.nixosModules.home-manager

    # Core
    ../../modules/nixos/core/boot.nix
    ../../modules/nixos/core/networking.nix
    ../../modules/nixos/core/locale.nix
    ../../modules/nixos/core/audio.nix
    ../../modules/nixos/core/users.nix
    ../../modules/nixos/core/nix.nix
    ../../modules/nixos/core/nh.nix
    ../../modules/nixos/core/substituters.nix
    ../../modules/nixos/core/documentation.nix
    # ../../modules/nixos/core/networkmanager.nix

    # Desktop
    ../../modules/nixos/desktop/gtk.nix
    ../../modules/nixos/desktop/stylix-wallpaper.nix
    # ../../modules/nixos/desktop/umbriel.nix
    ../../modules/nixos/desktop/niri.nix
    # ../../modules/nixos/desktop/xautolock.nix
    ../../modules/nixos/desktop/xdg.nix

    # Hardware
    ../../modules/nixos/hardware/upower.nix
    ../../modules/nixos/hardware/vial.nix

    # Services
    ../../modules/nixos/services/docker.nix
    ../../modules/nixos/services/jellyfin.nix
    ../../modules/nixos/services/navidrome/navidrome.nix
    ../../modules/nixos/services/printing.nix
    ../../modules/nixos/services/flatpak.nix
    ../../modules/nixos/services/udisks2.nix
    ../../modules/nixos/services/mpd.nix
    ../../modules/nixos/services/waydroid.nix
    ../../modules/nixos/services/suwayomi-server.nix

    # Programs
    ../../modules/nixos/programs/nix-ld.nix
    ../../modules/nixos/programs/packages.nix
    ../../modules/nixos/programs/noctalia.nix
    # Tide Island (commented while Noctalia is active; uncomment to switch back).
    # ../../modules/nixos/programs/tide-island.nix
    ../../modules/nixos/programs/nicotine-plus.nix
    ../../modules/nixos/programs/base.nix
    ../../modules/nixos/programs/direnv.nix
  ];

  home-manager = {
    extraSpecialArgs = { inherit inputs stylixConfig; };
    # Preserve conflicting user files with unique names instead of failing when
    # a previous backup already exists.
    backupCommand = pkgs.writeShellScript "home-manager-backup" ''
      set -eu
      target="$1"
      timestamp="$(${pkgs.coreutils}/bin/date -u +%Y%m%dT%H%M%SZ)"
      backup="$target.hm-backup.$timestamp"
      suffix=0
      while [ -e "$backup" ]; do
        suffix=$((suffix + 1))
        backup="$target.hm-backup.$timestamp.$suffix"
      done
      ${pkgs.coreutils}/bin/mv -- "$target" "$backup"
    '';
    users.felipe = import ./home.nix;
  };

  # Host-unique
  # hardware-configuration.nix lists luks-4ce3bfdd... as swap but never opens
  # it, so the system boots with no swap and a full rebuild gets OOM-killed.
  # Unlock it via a keyfile stored on the encrypted root at boot.
  boot.initrd.luks.devices."luks-4ce3bfdd-f6e6-49a1-9e90-1070b0bbe847" = {
    device = "/dev/disk/by-uuid/4ce3bfdd-f6e6-49a1-9e90-1070b0bbe847";
    keyFile = "/crypto_keyfile.bin";
  };

  networking.hostName = "nixos";
  system.stateVersion = "24.05";

  # Stylix release-25.11's kmscon target still sets the removed
  # `services.kmscon.extraConfig` / `services.kmscon.fonts` options on
  # nixos-unstable. Disable until stylix tracks `services.kmscon.config`.
  stylix.targets.kmscon.enable = false;

  # Stylix release-25.11's regreet target still sets `programs.regreet.*`,
  # which nixos-unstable renamed to `services.displayManager.regreet.*`.
  # Login goes through greetd + niri-session, not regreet.
  stylix.targets.regreet.enable = false;
}
