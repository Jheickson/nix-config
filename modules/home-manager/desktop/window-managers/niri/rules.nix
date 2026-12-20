{ config, ... }:
let
  colors = config.lib.stylix.colors;
  windowRules = [

    # ── Global ────────────────────────────────────────────────────────────────
    {
      geometry-corner-radius =
        let
          radius = 0.0;
        in
        {
          bottom-left = radius;
          bottom-right = radius;
          top-left = radius;
          top-right = radius;
        };
      clip-to-geometry = true;
      draw-border-with-background = false;
    }
    # {
    #   matches = [ { is-floating = true; } ];
    #   shadow.enable = true;
    # }
    {
      clip-to-geometry = true;
      draw-border-with-background = false;
    }

    # ── Screencast target indicator ───────────────────────────────────────────
    {
      matches = [ { is-window-cast-target = true; } ];
      focus-ring = {
        active.color = "#${colors.base08}";
        inactive.color = "#${colors.base09}";
      };
      border = {
        active.color = "#${colors.base08}";
        inactive.color = "#${colors.base09}";
      };
      shadow = {
        color = "#${colors.base08}70";
      };
      tab-indicator = {
        active.color = "#${colors.base08}";
        inactive.color = "#${colors.base09}";
      };
    }

    # ── Browsers ──────────────────────────────────────────────────────────────
    {
      matches = [
        { app-id = "zen-beta"; }
        { app-id = "firefox"; }
        { app-id = "chromium-browser"; }
        { app-id = "xdg-desktop-portal-gtk"; }
      ];
      scroll-factor = 1.0;
    }
    {
      matches = [
        { app-id = "zen-beta"; }
        { app-id = "firefox"; }
        { app-id = "edge"; }
      ];
      open-on-workspace = "2-browsing";
      open-maximized = true;
    }

    # ── Picture-in-Picture ────────────────────────────────────────────────────
    {
      # Firefox and Zen share identical PiP settings
      matches = [
        { app-id = "firefox";  title = "Picture-in-Picture"; }
        { app-id = "zen-beta"; title = "Picture-in-Picture"; }
      ];
      open-floating = true;
      default-floating-position = {
        x = 32;
        y = 32;
        relative-to = "bottom-right";
      };
      default-column-width.fixed  = 480;
      default-window-height.fixed = 270;
    }
    {
      # Generic fallback (e.g. Chromium)
      matches = [ { title = "Picture in picture"; } ];
      open-floating = true;
      default-floating-position = {
        x = 32;
        y = 32;
        relative-to = "bottom-right";
      };
    }

    # ── Floating popouts (bottom-right) ───────────────────────────────────────
    {
      matches = [ { title = "Discord Popout"; } ];
      open-floating = true;
      default-floating-position = {
        x = 32;
        y = 32;
        relative-to = "bottom-right";
      };
    }

    # ── Coding workspace ──────────────────────────────────────────────────────
    # Bruno, dedicated nvim terminal — tiled at 50% width on workspace 3.
    # VSCode is pinned to DP-2 in the output-pinning section below.
    # Bruno reports app-id "electron" (generic), so match by title to scope.
    # nvim ghostty launched via Mod+Shift+N with `--class=ghostty-nvim`; generic
    # ghostty windows keep default placement.
    {
      matches = [
        { app-id = "ghostty-nvim"; }
        { app-id = "electron"; title = "^Bruno"; }
      ];
      open-on-workspace = "3-coding";
      default-column-width.proportion = 0.5;
    }

# ── Floating utilities ────────────────────────────────────────────────────
    # Audio controls
    {
      matches = [
        { app-id = "pavucontrol"; }
        { app-id = "pavucontrol-qt"; }
        { app-id = "com.saivert.pwvucontrol"; }
      ];
      open-floating = true;
    }
    # File managers & archive tools
    {
      matches = [
        { app-id = "file-roller"; }
        { app-id = "org.gnome.FileRoller"; }
        { app-id = "dev.noctalia.luciole"; }
      ];
      open-floating = true;
    }
    # Save/Open file chooser portal: luciole primary backend, gtk fallback
    # (same 800x550 footprint as the old nemo-sized picker)
    {
      matches = [
        { app-id = "dev.noctalia.luciole-chooser"; }
        { app-id = "xdg-desktop-portal-gtk"; }
      ];
      open-floating = true;
      default-column-width.fixed = 800;
      default-window-height.fixed = 550;
    }
    # System / auth dialogs
    {
      matches = [
        { app-id = "nm-connection-editor"; }
        { app-id = "org.kde.polkit-kde-authentication-agent-1"; }
        { app-id = "gcr-prompter"; }
        { app-id = "pinentry"; }
      ];
      open-floating = true;
    }
    # Misc utilities
    {
      matches = [
        { app-id = "io.github.fsobolev.Cavalier"; }
        { app-id = "dialog"; }
        { app-id = "popup"; }
        { app-id = "task_dialog"; }
      ];
      open-floating = true;
    }

    # ── Floating dialog titles ────────────────────────────────────────────────
    # File operation progress
    {
      matches = [
        { title = "Progress"; }
        { title = "File Operations"; }
        { title = "Copying"; }
        { title = "Moving"; }
        { title = "Properties"; }
        { title = "Downloads"; }
        { title = "file progress"; }
      ];
      open-floating = true;
    }
    # Confirmation / alert dialogs
    {
      matches = [
        { title = "Confirm"; }
        { title = "Authentication Required"; }
        { title = "Notice"; }
        { title = "Warning"; }
        { title = "Error"; }
      ];
      open-floating = true;
    }

    # ── Output pinning ────────────────────────────────────────────────────────
    # Work group opens on its own "4-work" workspace (bound to the laptop
    # screen, eDP-1) as full-width columns. Nicotine+ and qBittorrent get a
    # separate "6-downloads" workspace on the same output (eDP-1, not eDP-2).
    # Social/media group opens on "5-media" (DP-2); that output's layout
    # defaults every new column to full width (see the raw KDL in blur.nix).
    # `open-on-workspace` takes precedence over `open-on-output`, so the
    # workspace declaration in settings.nix is the effective pin.
    {
      matches = [
        { app-id = "chromium-browser"; }
        { app-id = "com.obsproject.Studio"; }
      ];
      open-on-workspace = "4-work";
      default-column-width.proportion = 1.0;
    }
    # qBittorrent: generic rule applies to every window, including the
    # torrent confirmation / add dialog (whose title is the torrent name or
    # URL, not "qBittorrent ..."). It opens floating at 75% width on the same
    # downloads group.
    {
      matches = [
        { app-id = "org.qbittorrent.qBittorrent"; }
      ];
      open-on-workspace = "6-downloads";
      open-on-output = "eDP-1";
      open-floating = true;
      default-column-width.proportion = 0.75;
    }
    # qBittorrent main window ("qBittorrent v5.3.1") overrides the rule above
    # and stays tiled full-width.
    {
      matches = [
        { app-id = "org.qbittorrent.qBittorrent"; title = "^qBittorrent v"; }
      ];
      open-floating = false;
      default-column-width.proportion = 1.0;
    }
    {
      matches = [
        { app-id = "org.nicotine_plus.Nicotine"; }
      ];
      open-on-workspace = "6-downloads";
      open-on-output = "eDP-1";
      default-column-width.proportion = 1.0;
    }
    {
      matches = [
        { app-id = "ferdium"; }
        { app-id = "feishin"; }
        { app-id = "com.github.th-ch.youtube-music"; }
      ];
      open-on-workspace = "5-media";
      block-out-from = "screencast";
    }
    # VSCode is not in either group above; it stays a full-width DP-2 column.
    {
      matches = [ { app-id = "code"; } ];
      open-on-output = "DP-2";
      default-column-width.proportion = 1.0;
    }

    # ── Privacy apps (laptop screen, maximized, hidden from screencast) ───────
    {
      matches = [
        { app-id = "wasistlos"; }
        { app-id = "zapzap"; }
        { app-id = "electron-mail"; }
        { app-id = "slack"; }
        { app-id = "discord"; }
        { app-id = "telegram-desktop"; }
      ];
      open-on-output = "eDP-1";
      open-maximized = true;
      block-out-from = "screencast";
    }
    # Messaging apps without output/maximize constraints
    {
      matches = [
        { app-id = "org.telegram.desktop"; }
        { app-id = "app.drey.PaperPlane"; }
      ];
      block-out-from = "screencast";
    }

  ];
in
{
  programs.niri.settings = {
    window-rules = windowRules;
    layer-rules = [
      {
        # `niri msg layers` shows the background namespace as "awww-daemon".
        # Match that to place awww's surfaces within the backdrop.
        matches = [ { namespace = "awww-daemon"; }  { namespace = "^noctalia-wallpaper*"; } ];
        place-within-backdrop = true;
      }
    ];
    # Make the workspace background transparent so wallpapers placed within
    # the backdrop (e.g. awww) remain stationary and don't move with workspaces.
    layout = {
      background-color = "transparent";
    };
  };
}
