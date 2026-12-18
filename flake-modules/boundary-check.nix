# High-level Nix repository boundary check extending `structure-check`.
#
# Consumers provide their own fenced library names, allowlists, path-facade
# exceptions, and any extra structure-check rules without carrying Canix-
# specific paths or domain lists inside canix-toolbelt.
{
  lib,
  flake-parts-lib,
  ...
}: {
  imports = [./structure-check.nix];

  options.perSystem = flake-parts-lib.mkPerSystemOption ({
    config,
    pkgs,
    ...
  }: let
    cfg = config.canix-toolbelt.boundary-check;
    mkStructureCheck = import ../lib/mkStructureCheck.nix {inherit lib;};
    escapeRegex = lib.strings.escapeRegex;

    fencedLibRule = lib.optional (cfg.fencedLibFiles != []) {
      name = "fenced-lib-imports";
      pattern = "import[\\s(]+.*(?:lib/|\\./)(?:${lib.concatStringsSep "|" (map escapeRegex cfg.fencedLibFiles)})\\.nix";
      pcre2 = true;
      paths = cfg.scanRoots;
      inherit (cfg) globs;
      exclude = cfg.fencedLibAllowlist;
      message = "Protected lib/* files (${lib.concatStringsSep ", " (map (name: "lib/${name}.nix") cfg.fencedLibFiles)}) may only be imported by allowlisted facades/adapters.";
    };

    generatedImportRule = lib.optional cfg.generatedImports.enable {
      name = "generated-sidecar-imports";
      pattern = "^(?!\\s*#).*(?:(?:import|builtins\\.import).*${cfg.generatedImports.dirPattern}/.*\\.nix|${cfg.generatedImports.helperPattern})";
      pcre2 = true;
      paths = cfg.scanRoots;
      inherit (cfg) globs;
      exclude = cfg.generatedImports.allowlist;
      message = cfg.generatedImports.message;
    };

    identifierRules =
      map (entry: {
        name = "direct-identifier-${entry.name}";
        pattern = "(?:^|[^A-Za-z0-9_.])${escapeRegex entry.identifier}\\.|(?:^\\s*|[{,]\\s*)${escapeRegex entry.identifier}(?:\\s*,|\\s*\\?|\\s*\\})";
        pcre2 = true;
        paths = cfg.scanRoots;
        inherit (cfg) globs;
        exclude = entry.allowlist;
        inherit (entry) message;
      })
      cfg.directIdentifiers;

    withPkgsRule = lib.optional cfg.forbidWithPkgsPackageLists.enable {
      name = "no-with-pkgs-package-lists";
      pattern = "(?:${lib.concatStringsSep "|" (map escapeRegex cfg.forbidWithPkgsPackageLists.attributes)})\\s*=\\s*with\\s+[^;]+;";
      pcre2 = true;
      paths = cfg.scanRoots;
      inherit (cfg) globs;
      exclude = cfg.forbidWithPkgsPackageLists.allowlist;
      message = cfg.forbidWithPkgsPackageLists.message;
    };

    deepRelativePathRule = lib.optional cfg.forbidDeepRelativePaths.enable (let
      ignoreLookahead =
        lib.optionalString (cfg.forbidDeepRelativePaths.ignoredSubstrings != [])
        "(?!.*(?:${lib.concatStringsSep "|" (map escapeRegex cfg.forbidDeepRelativePaths.ignoredSubstrings)}))";
    in {
      name = "no-deep-relative-paths";
      pattern = "^(?!\\s*#)${ignoreLookahead}.*\\.\\./\\.\\./";
      pcre2 = true;
      paths = cfg.scanRoots;
      inherit (cfg) globs;
      exclude = cfg.forbidDeepRelativePaths.allowlist;
      message = cfg.forbidDeepRelativePaths.message;
    });

    allRules =
      fencedLibRule
      ++ generatedImportRule
      ++ identifierRules
      ++ withPkgsRule
      ++ deepRelativePathRule
      ++ cfg.extraRules;
  in {
    options.canix-toolbelt.boundary-check = {
      enable = lib.mkEnableOption "Nix repository boundary checks";

      src = lib.mkOption {
        type = lib.types.path;
        description = "Repository source root to scan.";
      };

      name = lib.mkOption {
        type = lib.types.str;
        default = "boundary-check";
        description = "Name of the resulting flake check derivation.";
      };

      scanRoots = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = ["root" "home" "flake" "lib"];
        description = "Directories under `src` scanned by built-in boundary rules.";
      };

      globs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = ["*.nix"];
        description = "File globs matched by built-in boundary rules.";
      };

      reportAll = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Report all failing boundary rules instead of stopping at the first failure.";
      };

      fencedLibFiles = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Basenames (without `.nix`) under `lib/` that may only be imported by `fencedLibAllowlist`.";
      };

      fencedLibAllowlist = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Source-root-relative files permitted to import `fencedLibFiles` directly.";
      };

      generatedImports = {
        enable = lib.mkEnableOption "restricting imports of generated Nix sidecars to pure-data facades";
        dirPattern = lib.mkOption {
          type = lib.types.str;
          default = "generated";
          description = "Regex matching the generated sidecar directory segment.";
        };
        helperPattern = lib.mkOption {
          type = lib.types.str;
          default = ''generatedFile\s+"[^"]+\.nix"'';
          description = "Regex matching sidecar helper invocations.";
        };
        allowlist = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Source-root-relative files allowed to import generated sidecars.";
        };
        message = lib.mkOption {
          type = lib.types.str;
          default = "Generated sidecars may only be imported by allowlisted pure-data facades.";
          description = "Failure message emitted when a non-allowlisted file imports a generated sidecar.";
        };
      };

      directIdentifiers = lib.mkOption {
        default = [];
        description = "Identifiers whose direct parameter/attribute reads are restricted to an allowlist.";
        type = lib.types.listOf (lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Rule suffix name.";
            };
            identifier = lib.mkOption {
              type = lib.types.str;
              description = "Nix identifier restricted to `allowlist` (for example `hostsData`).";
            };
            allowlist = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [];
              description = "Source-root-relative files allowed to read this identifier directly.";
            };
            message = lib.mkOption {
              type = lib.types.str;
              description = "Failure message emitted when a non-allowlisted file reads this identifier.";
            };
          };
        });
      };

      forbidWithPkgsPackageLists = {
        enable = lib.mkEnableOption "forbidding broad `with pkgs;` scope on package list assignments";
        attributes = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = ["home.packages" "environment.systemPackages" "extraPackages"];
          description = "Attribute paths checked for `= with ...;` assignments.";
        };
        allowlist = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Source-root-relative files exempted from the `with pkgs;` package list check.";
        };
        message = lib.mkOption {
          type = lib.types.str;
          default = "Package lists must not use broad `with pkgs;` scope.";
          description = "Failure message emitted on matching assignments.";
        };
      };

      forbidDeepRelativePaths = {
        enable = lib.mkEnableOption "forbidding deep relative path literals (`../../`) outside allowlisted facades";
        allowlist = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Source-root-relative files permitted to contain `../../`.";
        };
        ignoredSubstrings = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Literal substrings exempted from the deep relative path check (for example `node_modules`).";
        };
        message = lib.mkOption {
          type = lib.types.str;
          default = "Deep relative path literals (`../../`) must go through the repository path facade unless allowlisted.";
          description = "Failure message emitted when a non-allowlisted file contains `../../`.";
        };
      };

      extraRules = lib.mkOption {
        default = [];
        description = "Additional structure-check rules appended to the boundary check.";
        type = lib.types.listOf (lib.types.submodule {
          options = {
            name = lib.mkOption {type = lib.types.str;};
            pattern = lib.mkOption {type = lib.types.str;};
            paths = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = cfg.scanRoots;
            };
            globs = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = cfg.globs;
            };
            exclude = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [];
            };
            pcre2 = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            message = lib.mkOption {type = lib.types.str;};
          };
        });
      };
    };

    config = lib.mkIf cfg.enable {
      checks.${cfg.name} = mkStructureCheck {inherit pkgs;} {
        inherit (cfg) name src reportAll;
        rules = allRules;
      };
    };
  });
}
