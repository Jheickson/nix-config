{
  pkgs,
  config,
  inputs,
  ...
}:

{

  imports = [
    ../../modules/shared/stylix.nix
    ../../modules/home-manager/profiles/desktop.nix
    ../../modules/home-manager/desktop/stylix-wallpaper.nix
    ../../modules/shared/nixpkgs-config.nix
  ];

  # Explicitly enable cursor config generation. Previously this was
  # auto-enabled by setting home.pointerCursor; that implicit behavior
  # is deprecated and will be removed.
  home.pointerCursor.enable = true;

  # Preserve legacy GTK4 theme behavior (default flipped to null in HM 26.05).
  # Stylix manages config.gtk.theme; mirror it for GTK4 explicitly.
  gtk.gtk4.theme = config.gtk.theme;

  # Skip building HM option manpages. Avoids the upstream
  # "builtins.derivation ... without a proper context" warning on options.json.
  manual.manpages.enable = false;

  # Stylix release-25.11's rofi target still sets `programs.rofi.font`, which
  # HM master renamed to `programs.rofi.settings.font`. rofi is not used here
  # (see modules/_archive), so drop the target instead of theming it.
  stylix.targets.rofi.enable = false;
  # Stylix's wayprompt target sets `programs.wayprompt.*`, removed with the package.
  stylix.targets.wayprompt.enable = false;

  # Home Manager needs a bit of information about you and the paths it should
  # manage.
  home = {
    username = "felipe";
    homeDirectory = "/home/felipe";
  };
  # This value determines the Home Manager release that your configuration is
  # compatible with. This helps avoid breakage when a new Home Manager release
  # introduces backwards incompatible changes.
  #
  # You should not change this value, even if you update Home Manager. If you do
  # want to update the value, then make sure to first check the Home Manager
  # release notes.
  home.stateVersion = "23.11"; # Please read the comment before changing.

  # The home.packages option allows you to install Nix packages into your
  # environment.
  home.packages = with pkgs; [
    numlockx # Enable numlock in graphical session
    kdePackages.kate
    # # Adds the 'hello' command to your environment. It prints a friendly
    # # "Hello, world!" when run.
    # hello
    # cowsay
    # neofetch
    # zsh
    # # It is sometimes useful to fine-tune packages, for example, by applying
    # # overrides. You can do that directly here, just don't forget the
    # # parentheses. Maybe you want to install Nerd Fonts with a limited number of
    # # fonts?
    # (pkgs.nerdfonts.override { fonts = [ "FantasqueSansMono" ]; })

    # # You can also create simple shell scripts directly inside your
    # # configuration. For example, this adds a command 'my-hello' to your
    # # environment:
    # (pkgs.writeShellScriptBin "my-hello" ''
    #   echo "Hello, ${config.home.username}!"
    # '')
  ];

  # Home Manager is pretty good at managing dotfiles. The primary way to manage
  # plain files is through 'home.file'.
  home.file = {
    # # Building this configuration will create a copy of 'dotfiles/screenrc' in
    # # the Nix store. Activating the configuration will then make '~/.screenrc' a
    # # symlink to the Nix store copy.
    # ".screenrc".source = dotfiles/screenrc;

    # # You can also set the file content immediately.
    # ".gradle/gradle.properties".text = ''
    #   org.gradle.console=verbose
    #   org.gradle.daemon.idletimeout=3600000
    # '';
  };

  # Home Manager can also manage your environment variables through
  # 'home.sessionVariables'. These will be explicitly sourced when using a
  # shell provided by Home Manager. If you don't want to manage your shell
  # through Home Manager then you have to manually source 'hm-session-vars.sh'
  # located at either
  #
  #  ~/.nix-profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  ~/.local/state/nix/profiles/profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  /etc/profiles/per-user/felipe/etc/profile.d/hm-session-vars.sh
  #
  home.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
  };

  # Enable NumLock
  xsession.numlock.enable = true;

  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;
}
