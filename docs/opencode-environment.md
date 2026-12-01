# OpenCode project environments

Harbor's `harbor-llm` owns the generic engine and plugin APIs. Toolbelt owns the
Canix-fork patch, architecture-specific OOM policy, legacy aliases and
mixed-version lock transition. Consumers opt in and supply project membership,
roots and backend endpoints. Infernix owns model/provider configuration; the
adapter serves no models.

## V2 integration

Import `homeModules.opencode-environment` and supply the generic payload:

```nix
canix-toolbelt.opencodeEnvironment = {
  enable = true;
  package = inputs.harbor-llm.packages.${pkgs.stdenv.hostPlatform.system}.default;
  options = {
    roots = [ "/workspaces/example" ];
    serverURL = "http://127.0.0.1:4096";
    opencode = "${compatibleOpencode}/bin/opencode";
    direnvApproval = "manual";
  };
};
```

The module supplies immutable tool paths and a native V2 plugin entry. The
wrapper delegates to Harbor; disable Harbor's direct OpenCode entrypoint to
install preparation once.

The wrapper keeps the historical `harbor-canix-llm` preparation-lock directory
under private runtime or the same home-cache fallback, so old and new processes
share persistent anchor inodes. Override `options.preparationLockDirectory`
only after old holders drain or to use an already-shared explicit directory.
Never delete anchors to release locks. Explicit declaration/lock promotion
consistency locks remain consumer data.

## Legacy runtime

`lib.opencodeEnvironment.patchLegacy package` patches the real OpenCode
derivation for Harbor's `harborLlm: 1` / `harborLlmReplace` contract, keeps
the previous mixed-version handshake and restores the parent's
`OPENCODE_TOOL_OOM_SCORE_ADJ` after replacement. Wrappers must preserve both
retained capability markers. Permission checks precede rejection of V2 Bash.

The patch targets the `plugin/shell-environment.ts` API in the legacy Canix fork at
`b79c099b61ed0e67b5020844367cb6c1ba61c1eb`, not the native V2 backend. Check
the exact selected legacy source before use. Toolbelt neither selects it nor
silently patches V2.

```sh
node runtime/opencode-environment/check-legacy.mjs /path/to/legacy-opencode-source
node --test runtime/opencode-environment/*.test.mjs
```

On temporary copies, the legacy check verifies applicability, command
permission and replacement-branch ordering, OOM preservation and both
capability handshakes. It makes no provider requests. Harbor keeps generic
resolver, approval, isolation and lifecycle tests.
