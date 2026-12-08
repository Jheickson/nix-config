{ inputs, lib, ... }:

{
  nix = {
    settings.experimental-features = [
      "nix-command"
      "flakes"
    ];
    settings.auto-optimise-store = true;
    settings.nix-path = [ "nixpkgs = ${inputs.nixpkgs}" ];

    # Automatic garbage collection (disabled — nh wrapper handles it on demand)
    /*
      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 30d";
      };
    */
  };

  # Keep rebuilds from degrading interactive use: builds run in the
  # nix-daemon cgroup, so they yield CPU/disk to anything else and only
  # use otherwise-idle resources. mkForce overrides the upstream
  # IOSchedulingClass = "best-effort" set by nixpkgs' nix-daemon module.
  systemd.services.nix-daemon.serviceConfig = {
    CPUWeight = 10;
    Nice = 19;
    IOSchedulingClass = lib.mkForce "idle";
  };
}
