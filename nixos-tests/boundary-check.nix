{
  inputs,
  pkgs,
}: let
  mkCheck = overrides:
    (inputs.flake-parts.lib.mkFlake {
        inputs.self.inputs = {};
      } {
        systems = [pkgs.stdenv.hostPlatform.system];
        imports = [../flake-modules/boundary-check.nix];
        perSystem._module.args.pkgs = pkgs;
        perSystem.canix-toolbelt.boundary-check =
          {
            enable = true;
            src = ./fixtures/boundary-check;
            name = "fixture-boundary";
            scanRoots = ["lib" "root" "flake"];
            fencedLibFiles = ["domains"];
            fencedLibAllowlist = ["lib/default.nix"];
            generatedImports = {
              enable = true;
              allowlist = ["lib/default.nix"];
            };
            directIdentifiers = [
              {
                name = "hosts-data";
                identifier = "hostsData";
                allowlist = [];
                message = "Direct hostsData reads are restricted.";
              }
            ];
            forbidWithPkgsPackageLists.enable = true;
            forbidDeepRelativePaths = {
              enable = true;
              allowlist = [];
              ignoredSubstrings = ["node_modules"];
            };
          }
          // overrides;
      })
    .checks
    .${
      pkgs.stdenv.hostPlatform.system
    }
    .fixture-boundary;

  passing = mkCheck {
    fencedLibAllowlist = ["lib/default.nix" "root/fenced_violation.nix"];
    generatedImports = {
      enable = true;
      allowlist = ["lib/default.nix" "root/generated_violation.nix"];
    };
    directIdentifiers = [
      {
        name = "hosts-data";
        identifier = "hostsData";
        allowlist = ["flake/hosts_data_violation.nix" "flake/hosts_data_attr_violation.nix"];
        message = "Direct hostsData reads are restricted.";
      }
    ];
    forbidWithPkgsPackageLists = {
      enable = true;
      allowlist = ["root/with_pkgs_violation.nix"];
    };
    forbidDeepRelativePaths = {
      enable = true;
      allowlist = ["root/deep_path_violation.nix"];
      ignoredSubstrings = ["node_modules"];
    };
  };

  failing = pkgs.testers.testBuildFailure (mkCheck {});
in
  pkgs.runCommand "boundary-check" {inherit passing;} ''
    grep -F 'root/fenced_violation.nix:1:' ${failing}/testBuildFailure.log
    grep -F 'root/generated_violation.nix:1:' ${failing}/testBuildFailure.log
    grep -F 'flake/hosts_data_violation.nix:1:' ${failing}/testBuildFailure.log
    grep -F 'flake/hosts_data_attr_violation.nix:2:' ${failing}/testBuildFailure.log
    grep -F 'root/with_pkgs_violation.nix:2:' ${failing}/testBuildFailure.log
    grep -F 'root/deep_path_violation.nix:1:' ${failing}/testBuildFailure.log
    if grep -F 'root/clean.nix' ${failing}/testBuildFailure.log; then exit 1; fi
    if grep -F 'lib/default.nix' ${failing}/testBuildFailure.log; then exit 1; fi
    touch "$out"
  ''
