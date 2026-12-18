{pkgs}: let
  inherit (pkgs) lib;
  evaluate = settings:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      inherit pkgs;
      system = null;
      modules = [
        ../modules/nixos/services/attic-cache-client.nix
        {canix-toolbelt.services.atticCacheClient = settings;}
      ];
    }).config;
  public = evaluate {
    enable = true;
    substituters = ["https://cache.example/public"];
    trustedPublicKeys = ["public:test-key"];
  };
  privateSettings = {
    enable = true;
    privateCaches.project = {
      url = "https://cache.example/project";
      credentialUrls = ["http://cache.example:8080/project" "https://alias.example/project"];
      publicKey = "project:test-key";
      tokenFile = "/run/secrets/project-token";
    };
  };
  private = evaluate privateSettings;
  duplicate = evaluate (lib.recursiveUpdate privateSettings {
    privateCaches.other = {
      url = "https://CACHE.example/other";
      tokenFile = "/run/secrets/other-token";
    };
  });
  hook = pkgs.writeShellScript "attic-push-hook" "exit 0";
  push = evaluate (privateSettings
    // {
      pushHook = {
        enable = true;
        program = toString hook;
      };
    });
  generatedPush = evaluate {
    enable = true;
    endpoint = "https://cache.example.test";
    cacheName = "team-cache";
    publicKey = "team-cache:test-key";
    tokenFile = "/run/secrets/team-cache-token";
    pushHook = {
      enable = true;
      concurrency = 2;
      denyPatterns = ["-secret-" "-private-sdk"];
      zeroByteKmodGuard = true;
      serverName = "primary";
    };
  };
  generatedHookPath = generatedPush.nix.settings.post-build-hook;
  script = private.system.activationScripts.atticCacheClientNetrc.text;
in
  assert lib.elem "https://cache.example/public" public.nix.settings.substituters;
  assert lib.elem "public:test-key" public.nix.settings.trusted-public-keys;
  assert !(public.nix.settings ? netrc-file);
  assert !(public.system.activationScripts ? atticCacheClientNetrc);
  assert private.nix.settings.netrc-file == "/run/nix/attic-netrc";
  assert lib.elem "https://cache.example/project" private.nix.settings.substituters;
  assert !lib.elem "https://alias.example/project" private.nix.settings.substituters;
  assert lib.elem "project:test-key" private.nix.settings.trusted-public-keys;
  assert lib.all (needle: lib.hasInfix needle script) [
    "/run/secrets/project-token"
    "machine cache.example"
    "machine alias.example"
    "chmod 0600"
    "mv -fT"
    "cmp -s"
    "try-restart nix-daemon.service"
  ];
  assert lib.any (entry: !entry.assertion && lib.hasInfix "conflicting token files for cache.example" entry.message) duplicate.assertions;
  assert !(public.nix.settings ? post-build-hook);
  assert !(private.nix.settings ? post-build-hook);
  assert push.nix.settings.post-build-hook == toString hook;
  assert lib.elem "https://cache.example.test/team-cache" generatedPush.nix.settings.substituters;
  assert lib.elem "team-cache:test-key" generatedPush.nix.settings.trusted-public-keys;
  assert lib.hasInfix "/run/secrets/team-cache-token" generatedPush.system.activationScripts.atticCacheClientNetrc.text;
    pkgs.runCommand "attic-cache-client-eval" {} ''
      grep -F 'refusing to publish — zero-byte kernel modules' ${generatedHookPath} >/dev/null
      grep -F 'attic push -j 2 --' ${generatedHookPath} >/dev/null
      grep -F 'primary:team-cache' ${generatedHookPath} >/dev/null
      grep -F -- '-secret-' ${generatedHookPath} >/dev/null
      grep -F -- '-private-sdk' ${generatedHookPath} >/dev/null
      grep -F -- "-name '*.ko*' -size 0" ${generatedHookPath} >/dev/null
      touch "$out"
    ''
