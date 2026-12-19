{
  config,
  pkgs,
  lib,
  stylixConfig,
  ...
}: let
  pointer = config.home.pointerCursor;
  makeCommand = command: {
    command = [command];
  };
  selectedAnimation = config.programs.niri.animationPreset;
  animationPresetNames = import ./animations/preset-names.nix;

  # Use the generated output only when wallpaper processing is enabled;
  # otherwise wallpaperSource is the applied wallpaper directly.
  wallpaperPath =
    if stylixConfig.processedWallpaper
    then stylixConfig.wallpaperOutputPath
    else
      toString (
        builtins.path {
          path = stylixConfig.wallpaperSource;
          name = "wallpaper";
        }
      );

  # Self-contained awww-init script with build-time injected store paths,
  # eliminating runtime PATH / environment dependencies that fail on cold boot.
  # Uses runCommandLocal (not writeShellScript) so store path string context
  # is tracked properly via stdenv.mkDerivation, avoiding the
  # "builtins.derivation without proper context" warning.
  awwwInit =
    pkgs.runCommandLocal "awww-init"
    {
      inherit wallpaperPath;
      awwwResize = stylixConfig.wallpaperResize;
      awwwInitSh = builtins.path {
        path = ./awww-init.sh;
        name = "awww-init-sh";
      };
      preferLocalBuild = true;
    }
    ''
      cp "$awwwInitSh" "$out"
      chmod +x "$out"
      substituteInPlace "$out" \
        --replace-fail "@awwwBin@" "${pkgs.awww}/bin/awww" \
        --replace-fail "@awwwDaemonBin@" "${pkgs.awww}/bin/awww-daemon" \
        --replace-fail "@wallpaper@" "$wallpaperPath" \
        --replace-fail "@resize@" "$awwwResize"
    '';
in {
  options.programs.niri.animationPreset = lib.mkOption {
    type = lib.types.enum animationPresetNames;
    default = "tv_crt";
    description = "Select which generated Niri animation preset to use.";
  };

  config = {
    programs.niri = {
      enable = true;
      package = pkgs.niri;
      settings = {
        environment = {
          CLUTTER_BACKEND = "wayland";
          DISPLAY = ":0";
          GDK_BACKEND = "wayland,x11";
          GTK_USE_PORTAL = "1";
          MOZ_ENABLE_WAYLAND = "1";
          NIXOS_OZONE_WL = "1";
          QT_QPA_PLATFORM = "wayland;xcb";
          QT_WAYLAND_DISABLE_WINDOWDECORATION = "1";
          SDL_VIDEODRIVER = "wayland";
          STYLIX_WALLPAPER = wallpaperPath;
          XDG_CURRENT_DESKTOP = "niri";
          XDG_SESSION_TYPE = "wayland";
        };
        spawn-at-startup = [
          (makeCommand "hyprlock")
          {
            command = ["${awwwInit}"];
          }
          (makeCommand "waybar")
          {
            command = [
              "wl-paste"
              "--watch"
              "cliphist"
              "store"
            ];
          }
          {
            command = [
              "wl-paste"
              "--type text"
              "--watch"
              "cliphist"
              "store"
            ];
          }
          {command = ["ferdium"];}
          # { command = [ "electron-mail" ]; }
          # kdeconnect-app intentionally not auto-spawned (kdeconnectd daemon still runs)
          {command = ["xwayland-satellite"];}
          {
            command = [
              "${pkgs.jellyfin}/bin/jellyfin"
              "--service"
            ];
          }

          {
            command = [
              "udiskie"
              "-a"
              "-s"
            ];
          }
        ];
        input = {
          keyboard = {
            numlock = true;
            xkb = {
              layout = "us,us";
              variant = "colemak_dh_wide,";
              options = "grp:alt_shift_toggle,caps:backspace,backspace:caps";
            };
          };

          touchpad = {
            click-method = "button-areas";
            dwt = true;
            dwtp = true;
            natural-scroll = true;
            scroll-method = "two-finger";
            tap = true;
            tap-button-map = "left-right-middle";
            middle-emulation = true;
            accel-profile = "flat";
            accel-speed = 0.75;
            disabled-on-external-mouse = false;
          };

          # mouse configuration will be handled via libinput

          focus-follows-mouse = {
            enable = true;
            max-scroll-amount = "1%";
          };

          warp-mouse-to-focus.enable = true;
          workspace-auto-back-and-forth = true;
        };
        screenshot-path = "~/Pictures/Screenshots/Screenshot-from-%Y-%m-%d-%H-%M-%S.png";

        # Named workspaces. Order = key order. Browsing pinned to external monitor;
        # niri auto-places it on the focused output if HDMI-A-1 is absent.
        # 4-work and 5-media hold the output-pinned app groups (see rules.nix).
        workspaces = {
          "1-social" = {};
          "2-browsing" = {
            open-on-output = "HDMI-A-1";
          };
          "3-coding" = {};
          "4-work" = {
            open-on-output = "eDP-1";
          };
          "5-media" = {
            open-on-output = "DP-2";
          };
          "6-downloads" = {
            open-on-output = "eDP-1";
          };
        };

        outputs = {
          "DP-2" = {
            mode = {
              width = 1920;
              height = 1080;
              refresh = 60.000;
            };
            scale = 1.0;
            transform = { rotation = 90; };
            position = {
              x = 0;
              y = 0;
            };
            # Open every new column full width on DP-2. Appended as raw KDL in
            # blur.nix because the niri-flake schema lacks
            # outputs.<name>.layout (sodiboo/niri-flake#1404).
          };
          "HDMI-A-1" = {
            mode = {
              width = 1920;
              height = 1080;
              refresh = 144.00;
            };
            scale = 1.0;
            position = {
              x = 3000;
              y = -116;
            };
          };
          "eDP-1" = {
            mode = {
              width = 1920;
              height = 1080;
              refresh = 60.049;
            };
            scale = 1.0;
            position = {
              x = 1080;
              y = 840;
            };
          };
        };

        overview = {
          workspace-shadow.enable = false;
          backdrop-color = "transparent";
        };
        gestures = {
          hot-corners.enable = true;
        };
        cursor = {
          size = 12;
          theme = "${pointer.name}";
          hide-when-typing = true;
        };
        layout = {
          focus-ring = {
            enable = true;
            width = 2;
            # Gradient across stylix base0D (blue) → base0E (magenta) for the
            # focused column; high contrast against most base16 backgrounds.
            active.gradient = {
              from = "#${config.lib.stylix.colors.base0D}";
              to = "#${config.lib.stylix.colors.base0E}";
              angle = 45;
              relative-to = "workspace-view";
            };
            inactive.color = "#${config.lib.stylix.colors.base03}30";
            urgent.color = "#${config.lib.stylix.colors.base08}";
          };
          border = {
            enable = false;
            width = 2;
            active.color = "#${config.lib.stylix.colors.base0E}";
            inactive.color = "#${config.lib.stylix.colors.base03}30";
            urgent.color = "#${config.lib.stylix.colors.base08}";
          };
          shadow = {
            enable = true;
            # Hard, old-PC-style drop shadow: crisp edges (no blur), almost opaque.
            softness = 0.0;
            spread = 0.0;
            offset = {
              x = 12.0;
              y = 12.0;
            };
            color = "#000000e6";
          };
          preset-column-widths = [
            {proportion = 0.25;}
            {proportion = 0.5;}
            {proportion = 0.75;}
            {proportion = 1.0;}
          ];
          default-column-width = {
            proportion = 0.5;
          };
          default-column-display = "tabbed";

          gaps = 30;
          struts = {
            left = 2;
            right = 2;
            top = 2;
            bottom = 2;
          };

          tab-indicator = {
            hide-when-single-tab = true;
            place-within-column = true;
            position = "left";
            corner-radius = 0.0;
            gap = -12.0;
            gaps-between-tabs = 10.0;
            width = 5.0;
            length.total-proportion = 0.1;
            # color = "#${config.lib.stylix.colors.base0D}";
          };

          # "never": no special centering, focusing an off-screen column will scroll it to the left or right edge of the screen. This is the default.
          # "always", the focused column will always be centered.
          # "on-overflow", focusing a column will center it if it doesn't fit on screen together with the previously focused column.
          center-focused-column = "never";

          empty-workspace-above-first = true;
          always-center-single-column = true;
        };

        # Taken from "https://github.com/jgarza9788/niri-animation-collection"
        # Select a preset via `programs.niri.animationPreset`; the available
        # values are generated automatically and should appear in IDE completion.
        #
        # The preset is merged with a global workspace-switch override so the
        # transition is snappy with a slight overshoot, regardless of preset.
        # Spring with damping-ratio < 1 produces the overshoot; stiffness tunes speed.
        animations =
          (import ./animations/presets/${selectedAnimation}.nix)
          // {
            workspace-switch = {
              kind.spring = {
                damping-ratio = 0.80;
                stiffness = 500;
                epsilon = 0.0001;
              };
            };
            horizontal-view-movement = {
              kind.spring = {
                damping-ratio = 0.80;
                stiffness = 500;
                epsilon = 0.0001;
              };
            };
          };

        prefer-no-csd = true;
        hotkey-overlay.skip-at-startup = true;
      };
    };
  };
}
