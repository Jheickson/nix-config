# Luciole — main graphical file manager (yazi stays for terminal work).
# Installed from the luciole flake input (see modules/nixos/programs/packages.nix);
# also serves as the xdg-desktop-portal FileChooser backend for browser
# Save/Open dialogs (see modules/nixos/desktop/xdg.nix).
{
  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "inode/directory" = "dev.noctalia.luciole.desktop";
    };
  };
}
