{ pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    papirus-icon-theme
    colloid-gtk-theme
  ];

  environment.variables = {
    GTK_ICON_THEME = "Papirus-Dark";
    GTK_THEME = "Colloid-Dark";
  };
  # Luciole needs gvfs for trash and network mounts. dconf stays enabled
  # for gnome-control-center (Mod+U bind) and other GNOME bits.
  services.gvfs.enable = true;
  programs.dconf.enable = true;
}
