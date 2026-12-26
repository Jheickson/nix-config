{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Raw KDL additions the pinned niri-flake settings schema doesn't model yet,
  # appended to the generated config and validated by niri itself.
  extraKdl = ''

    // niri v26.04 background-effect — regular (non-xray) blur
    // raw KDL because niri-flake schema lacks background-effect (PR sodiboo/niri-flake#1731)
    // https://docs.noctalia.dev/v5/compositor-settings/niri/?section=blur#blur
    window-rule {
        background-effect {
            blur true
            xray false
        }
    }

    // Noctalia v5 surfaces: disable xray for realistic blur.
    // blur regions are auto-published by Noctalia via ext-background-effects.
    // Disabled while Noctalia is commented out in profiles/desktop.nix.
    // layer-rule {
    //     match namespace="^noctalia-(bar-[^\"]+|notification|dock|panel|attached-panel|osd)$"
    //
    //     background-effect {
    //         xray false
    //     }
    // }

    // Tide Island layer surface: disable xray so it blurs windows behind it
    // instead of the wallpaper. Tide sets WlrLayershell.namespace to
    // "tide-island" (not the "quickshell:*" namespace used by other shells).
    layer-rule {
        match namespace="^tide-island$"

        background-effect {
            xray false
        }
    }

    // Fallback for any other Quickshell layer surfaces (e.g. lockscreen).
    layer-rule {
        match namespace="^quickshell:.*"

        background-effect {
            xray false
        }
    }

    blur {
        passes 2
        offset 3.0
        noise 0.03
        saturation 1.0
    }

    // Per-output layout override (niri 25.11+): DP-2 (the vertical Philips
    // monitor) opens every new column full width, overriding the global 0.5
    // default-column-width. raw KDL because niri-flake schema lacks
    // outputs.<name>.layout (sodiboo/niri-flake#1404).
    output "DP-2" {
        layout {
            default-column-width {
                proportion 1.0
            }
        }
    }
  '';
in
{
  xdg.configFile.niri-config.source = lib.mkForce (
    let
      # Use runCommandLocal (not writeText) so store path string context
      # in niriConfig is tracked properly via stdenv.mkDerivation, avoiding
      # the "builtins.derivation without proper context" warning.
      raw = pkgs.runCommandLocal "niri-config-with-extras.kdl" {
        niriConfig = config.programs.niri.finalConfig;
        preferLocalBuild = true;
      } ''
        printf '%s' "$niriConfig" > "$out"
        printf '%s' '${extraKdl}' >> "$out"
      '';
    in
    pkgs.runCommand "niri-config-validated" { } ''
      ${config.programs.niri.package}/bin/niri validate -c ${raw}
      cp ${raw} $out
    ''
  );
}
