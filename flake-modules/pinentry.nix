_: {
  perSystem = {pkgs, ...}: let
    packages = (import ../lib/pinentry.nix {inherit (pkgs) lib;}).mkPackages {inherit pkgs;};
  in {
    packages.canix-toolbelt-pinentry = packages.router;
    packages.rage-pinentry = packages.rage;
    packages.canix-toolbelt-zellij = packages.zellij;
  };
}
