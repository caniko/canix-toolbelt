{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkOption types escapeShellArg;
  cfg = config.canix-toolbelt.services.atticCacheClient;

  hasPrimary = cfg.endpoint != null && cfg.cacheName != null;
  primaryUrl = "${lib.removeSuffix "/" cfg.endpoint}/${cfg.cacheName}";
  primaryPrivate = hasPrimary && cfg.tokenFile != null;

  effectivePrivateCaches =
    lib.optionalAttrs primaryPrivate {
      ${cfg.cacheName} = {
        url = primaryUrl;
        credentialUrls = [primaryUrl] ++ cfg.credentialUrls;
        inherit (cfg) publicKey tokenFile;
      };
    }
    // cfg.privateCaches;

  caches = builtins.attrValues effectivePrivateCaches;
  hostFromUrl = url: let
    parts = builtins.match "https?://([[][0-9a-fA-F:]+[]]|[a-zA-Z0-9._-]+)(:[0-9]+)?(/[^[:space:]]*)?" url;
  in
    if parts == null
    then throw "canix-toolbelt.services.atticCacheClient: expected a credential URL with an HTTP(S) hostname and no userinfo."
    else lib.toLower (lib.removeSuffix "]" (lib.removePrefix "[" (builtins.head parts)));

  credentials = lib.groupBy (entry: entry.host) (lib.concatLists (lib.mapAttrsToList (name: cache:
      map (url: {
        host = hostFromUrl url;
        inherit name;
        inherit (cache) tokenFile;
      }) (lib.unique ([cache.url] ++ cache.credentialUrls)))
    effectivePrivateCaches));

  netrc = escapeShellArg cfg.netrcFile;
  coreutils = "${pkgs.coreutils}/bin";

  pushTarget =
    if cfg.pushHook.serverName != null && cfg.cacheName != null
    then "${cfg.pushHook.serverName}:${cfg.cacheName}"
    else if cfg.cacheName != null
    then cfg.cacheName
    else "";

  generatedPushHook = pkgs.writeShellScript "attic-post-build-hook" ''
    set -euo pipefail
    candidates=()
    for out_path in ''${OUT_PATHS:-}; do
      skip=0
      ${lib.concatMapStringsSep "\n" (pattern: ''
        if printf '%s\n' "$out_path" | ${pkgs.gnugrep}/bin/grep -Eq -- ${escapeShellArg pattern}; then
          skip=1
        fi
      '')
      cfg.pushHook.denyPatterns}
      if [ "$skip" -eq 1 ]; then
        continue
      fi
      ${lib.optionalString cfg.pushHook.zeroByteKmodGuard ''
      if [ -d "$out_path" ] && [ -n "$(${pkgs.findutils}/bin/find "$out_path" -type f -name '*.ko*' -size 0 -print -quit)" ]; then
        echo "refusing to publish — zero-byte kernel modules in $out_path" >&2
        continue
      fi
    ''}
      candidates+=("$out_path")
    done
    if [ "''${#candidates[@]}" -eq 0 ]; then
      exit 0
    fi
    exec ${cfg.pushHook.atticPackage}/bin/attic push -j ${toString cfg.pushHook.concurrency} -- ${escapeShellArg pushTarget} "''${candidates[@]}"
  '';

  effectivePushHookProgram =
    if cfg.pushHook.program != null
    then cfg.pushHook.program
    else if cfg.cacheName != null
    then toString generatedPushHook
    else null;
in {
  options.canix-toolbelt.services.atticCacheClient = {
    enable = lib.mkEnableOption "Attic cache consumption";
    endpoint = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Optional primary Attic server base URL (for example `https://cache.example.test`). Combined with `cacheName` to register a substituter.";
    };
    cacheName = mkOption {
      type = types.nullOr (types.strMatching "[a-zA-Z0-9_-]+");
      default = null;
      description = "Optional primary Attic cache name on `endpoint` and default target for generated post-build push hooks.";
    };
    publicKey = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Optional trusted signing key for `cacheName`.";
    };
    tokenFile = mkOption {
      type = types.nullOr (types.strMatching "/run/[^[:space:]]+");
      default = null;
      description = "Optional runtime token file for authenticating pulls from `endpoint`/`cacheName` via the generated netrc.";
    };
    credentialUrls = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Additional URL aliases sharing `tokenFile` for the primary cache without adding extra substituters.";
    };
    substituters = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Public cache URLs to add as Nix substituters.";
    };
    trustedPublicKeys = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Trusted cache signing keys.";
    };
    netrcFile = mkOption {
      type = types.strMatching "/[^[:space:]]+";
      default = "/run/nix/attic-netrc";
      description = "Absolute path for the generated private cache netrc. Its parent and ancestors must not be writable by unprivileged users.";
    };
    privateCaches = mkOption {
      default = {};
      description = "Private caches and their runtime credential files, keyed by cache name.";
      type = types.attrsOf (types.submodule ({config, ...}: {
        options = {
          url = mkOption {
            type = types.str;
            description = "Private cache URL to add as a substituter.";
          };
          credentialUrls = mkOption {
            type = types.listOf types.str;
            default = [config.url];
            defaultText = lib.literalExpression "[ url ]";
            description = "URLs that use the same token without adding substituters. The cache URL always uses this token.";
          };
          publicKey = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Trusted signing key for this cache, if not configured separately.";
          };
          tokenFile = mkOption {
            type = types.strMatching "/run/[^[:space:]]+";
            description = "Path to a runtime-provisioned token. For an activation-time secret provider, order atticCacheClientNetrc after the provider with system.activationScripts.atticCacheClientNetrc.deps.";
          };
        };
      }));
    };
    pushHook = {
      enable = lib.mkEnableOption "setting Nix's global post-build hook to a consumer-supplied or generated Attic push script";
      program = mkOption {
        type = types.nullOr (types.strMatching "/[^[:space:]]+");
        default = null;
        description = "Optional absolute executable path overriding the generated push hook. The hook must decide which outputs may be published and where.";
      };
      concurrency = mkOption {
        type = types.ints.positive;
        default = 4;
        description = "Maximum concurrent upload jobs passed to `attic push -j` by the generated push hook.";
      };
      denyPatterns = mkOption {
        type = types.listOf types.str;
        default = [];
        description = "Extended regular expressions matching store paths that the generated push hook must skip.";
      };
      zeroByteKmodGuard = mkOption {
        type = types.bool;
        default = true;
        description = "Refuse publishing store paths that contain zero-byte kernel module (`*.ko*`) files in the generated push hook.";
      };
      atticPackage = mkOption {
        type = types.package;
        default = pkgs.attic-client;
        defaultText = lib.literalExpression "pkgs.attic-client";
        description = "Attic client package invoked by the generated post-build hook.";
      };
      serverName = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Optional Attic client server alias prefixed to `cacheName` as `<serverName>:<cacheName>` in the generated push hook.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = [
        {
          assertion = cfg.tokenFile == null || hasPrimary;
          message = "canix-toolbelt.services.atticCacheClient: tokenFile requires both endpoint and cacheName.";
        }
      ];
      nix.settings = {
        substituters =
          lib.optional (hasPrimary && !primaryPrivate) primaryUrl
          ++ cfg.substituters
          ++ map (cache: cache.url) caches;
        trusted-public-keys =
          lib.optional (hasPrimary && !primaryPrivate && cfg.publicKey != null) cfg.publicKey
          ++ cfg.trustedPublicKeys
          ++ lib.concatMap (cache: lib.optional (cache.publicKey != null) cache.publicKey) caches;
      };
    }
    (lib.mkIf (caches != []) {
      assertions =
        lib.mapAttrsToList (host: entries: {
          assertion = builtins.length (lib.unique (map (entry: entry.tokenFile) entries)) == 1;
          message = "canix-toolbelt.services.atticCacheClient: conflicting token files for ${host}; use one token scoped to the required caches.";
        })
        credentials
        ++ lib.mapAttrsToList (name: cache: {
          assertion =
            builtins.match "[a-zA-Z0-9_-]+" name
            != null
            && !builtins.hasContext cache.tokenFile
            && !lib.elem ".." (lib.splitString "/" cache.tokenFile);
          message = "canix-toolbelt.services.atticCacheClient: use a valid cache name and a runtime token path under /run, not a store dependency.";
        })
        effectivePrivateCaches;

      nix.settings.netrc-file = cfg.netrcFile;
      system.activationScripts.atticCacheClientNetrc.text = ''
        (
          set -eu
          umask 077
          ${coreutils}/mkdir -p -- ${escapeShellArg (builtins.dirOf cfg.netrcFile)}
          if [ -L ${netrc} ] || { [ -e ${netrc} ] && [ ! -f ${netrc} ]; }; then
            echo 'Refusing to replace an Attic netrc that is not a regular file.' >&2
            exit 1
          fi
          tmp="$(${coreutils}/mktemp -- ${escapeShellArg "${cfg.netrcFile}.XXXXXX"})"
          trap '${coreutils}/rm -f -- "$tmp"' EXIT
          {
            ${lib.concatStringsSep "\n" (lib.mapAttrsToList (host: entries: let
            entry = builtins.head entries;
          in ''
            token="$(${coreutils}/cat -- ${escapeShellArg entry.tokenFile})"
            case "$token" in
              ""|*[!A-Za-z0-9_.-]*) echo 'Invalid Attic token; keeping existing netrc.' >&2; exit 1 ;;
              *.*.*) ;;
              *) echo 'Malformed Attic token; keeping existing netrc.' >&2; exit 1 ;;
            esac
            printf '%s\n' ${escapeShellArg "machine ${host}"} ${escapeShellArg "login ${entry.name}"}
            printf 'password %s\n' "$token"
          '')
          credentials)}
          } > "$tmp"
          ${coreutils}/chown root:root "$tmp"
          ${coreutils}/chmod 0600 "$tmp"
          if ${pkgs.diffutils}/bin/cmp -s -- "$tmp" ${netrc}; then
            ${coreutils}/chown root:root ${netrc}
            ${coreutils}/chmod 0600 ${netrc}
          else
            ${coreutils}/mv -fT -- "$tmp" ${netrc}
            ${pkgs.systemd}/bin/systemctl try-restart nix-daemon.service
          fi
        )
      '';
    })
    (lib.mkIf cfg.pushHook.enable {
      assertions = [
        {
          assertion = effectivePushHookProgram != null;
          message = "canix-toolbelt.services.atticCacheClient.pushHook requires either pushHook.program or cacheName.";
        }
      ];
      nix.settings = lib.mkIf (effectivePushHookProgram != null) {
        post-build-hook = effectivePushHookProgram;
      };
    })
  ]);
}
