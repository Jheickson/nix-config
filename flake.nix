{
  description = "My nixos config flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
    nixpkgs-stable.url = "github:nixos/nixpkgs/nixos-24.05";

    # When updating the flake, zen-browser will create a new user profile.
    # To go back to the previous profile, you can need to go go "about:profiles"
    # and select the previous profile.
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      # IMPORTANT: we're using "libgbm" and is only available in unstable so ensure
      # to have it up-to-date or simply don't specify the nixpkgs input
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # Track HM master to match nixpkgs nixos-unstable. The latest cut
    # release branch (release-26.05) trails unstable (now 26.11pre-git) and
    # triggers HM's nixpkgs-release mismatch warning.
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Stylix release-26.05 branch does not exist yet; release-25.11 is the
    # closest available. Bump to release-26.05 once upstream cuts it.
    stylix.url = "github:danth/stylix/release-25.11";

    niri = {
      url = "github:sodiboo/niri-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    umbriel = {
      # cachix branch always points to the latest commit CI has cached,
      # guaranteeing binary cache hits. Do NOT add inputs.nixpkgs.follows
      # here — overriding the input changes derivations and misses the cache.
      url = "github:noctalia-dev/umbriel/cachix";
    };

    # nix4nvchad = {
    #   url = "github:nix-community/nix4nvchad";
    #   inputs.nixpkgs.follows = "nixpkgs";
    # };

    nixCats = {
      url = "github:BirdeeHub/nixCats-nvim";
    };

    toofan = {
      url = "github:vyrx-dev/toofan";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixvim = {
      url = "github:nix-community/nixvim";
      # If using a stable channel you can use `url = "github:nix-community/nixvim/nixos-<version>"`
    };

    noctalia = {
      # cachix branch always points to the latest commit CI has cached,
      # guaranteeing binary cache hits. Do NOT add inputs.nixpkgs.follows
      # here — overriding the input changes derivations and misses the cache.
      url = "github:noctalia-dev/noctalia-shell/cachix";
    };

    # Kept declared while Tide Island is commented out so flake.lock retains
    # the pinned revision for an easy switch back.
    tide-island = {
      url = "github:Bimbok/Tide-island-extended";
      inputs.nixpkgs.follows = "nixpkgs";
      # Upstream pins an outdated Quickshell git URL; use the official GitHub
      # mirror instead and keep its nixpkgs aligned with the system.
      inputs.quickshell.url = "github:quickshell-mirror/quickshell";
      inputs.quickshell.inputs.nixpkgs.follows = "nixpkgs";
    };

    # Luciole file manager — replaces Nemo (not in nixpkgs). Doubles as
    # the xdg-desktop-portal FileChooser backend for browser Save/Open
    # dialogs. Cachix branch: same guaranteed-cache-hit convention as
    # noctalia above; no nixpkgs.follows.
    luciole = {
      url = "github:noctalia-dev/luciole/cachix";
    };

    omp = {
      url = "github:can1357/oh-my-pi";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/*";

    iris = {
      url = "github:Harman1307/iris";
      flake = false;
    };
    hellwal = {
      url = "github:danihek/hellwal/v1.0.9";
      flake = false;
    };
    base16-schemes = {
      url = "github:tinted-theming/schemes";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-stable,
      home-manager,
      determinate,
      ...
    }@inputs:

    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      stylixConfig = import ./modules/shared/stylix-settings.nix {
        inherit pkgs;
        base16Schemes = inputs."base16-schemes";
      };
    in
    {

      packages.x86_64-linux.hello = nixpkgs.legacyPackages.x86_64-linux.hello;

      packages.x86_64-linux.default = self.packages.x86_64-linux.hello;

      # Project dev shells. Use with `nix develop ~/nix-config#<name>`.
      devShells.x86_64-linux.typer = pkgs.mkShell {
        packages = with pkgs; [
          go
          gopls
          gotools
        ];
      };

      # nixos - system hostname
      nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
        specialArgs = {
          pkgs-stable = import nixpkgs-stable {
            inherit inputs system;
            config.allowUnfree = true;
          };
          inherit inputs system stylixConfig;
        };
        modules = [
          ./hosts/nixos/default.nix
          inputs.stylix.nixosModules.stylix
          determinate.nixosModules.default
        ];
      };

      homeConfigurations.felipe = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.${system};
        modules = [
          ./hosts/nixos/home.nix
          inputs.stylix.homeModules.stylix
        ];
        extraSpecialArgs = { inherit inputs stylixConfig; };
      };

    };
}
