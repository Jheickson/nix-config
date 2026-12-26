{
  inputs,
  config,
  pkgs,
  ...
}:

{

  imports = [
    # Window manager (Niri active; Umbriel config kept unimported in ../desktop/window-managers/umbriel)
    ../desktop/window-managers/niri
    # ../desktop/window-managers/umbriel

    # Notifications
    # Tide Island only (Noctalia handles notifications itself).
    # ../desktop/notifications/dunst
    # ../desktop/notifications/battery/battery-notify.nix

    # Programs
    ../programs/terminals/ghostty.nix
    # ../programs/terminals/tmux.nix
    ../programs/editors/nvim/vanilla/vanilla.nix
    ../programs/editors/vscode.nix
    # ../programs/editors/zed.nix
    ../programs/shells/zsh.nix
    ../programs/browsers/zen-browser.nix
    # ../programs/browsers/qutebrowser.nix
    ../programs/browsers/chromium.nix
    ../programs/utilities/yazi.nix
    ../programs/utilities/luciole.nix
    ../programs/utilities/fastfetch.nix
    ../programs/utilities/gowall.nix
    ../programs/utilities/neoclear.nix
    ../programs/utilities/noctalia
    # Tide Island (commented while Noctalia is active; uncomment to switch back).
    # ../programs/utilities/tide-island
    ../programs/utilities/omp
    # ../programs/utilities/codex.nix
  ];

  home.packages = with pkgs; [
    # screenshot
    grim
    slurp

    # typing tutor
    # inputs.toofan.packages.${pkgs.stdenv.hostPlatform.system}.default

    # utils
    wl-clipboard

    # icon theme
    papirus-icon-theme

    # wallpaper daemon
    awww
  ];

  home.sessionVariables = {
    QT_QPA_PLATFORM = "wayland";
    SDL_VIDEODRIVER = "wayland";
    XDG_SESSION_TYPE = "wayland";
  };
}
