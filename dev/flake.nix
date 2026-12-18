{
  description = "Development, formatting, CI check, and publication inputs for canix-toolbelt";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    harbor-rs = {
      url = "github:caniko/harbor-rs/0d53ee174d64cdebf22666691a7e8a99b2eb8cc6";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Source-only compatibility qualification; never select this as a V2 runtime.
    opencode-environment-legacy = {
      url = "github:caniko/opencode/b79c099b61ed0e67b5020844367cb6c1ba61c1eb";
      flake = false;
    };
  };

  outputs = _: {};
}
