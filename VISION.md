# canix-toolbelt vision

Canix Toolbelt shares stable, host-agnostic code with other NixOS fleets and Rust
projects, including Canix itself. Nix consumers use `nixosModules.*`,
`flakeModules.*`, `homeModules.*` and `lib.mk*Site`. Rust consumers use the
`canix-toolbelt` library and CLI through Cargo, not Nix source injection.

## Problem

Modules tied to host names, secrets or private topology end up copied. Shell
glue makes review/merge and qualification hard to test or reuse. Toolbelt gives
stable components explicit inputs and publishes typed operations behind a thin CLI.

## Principles

- Extract low-churn code useful outside Canix without host/secret coupling.
  Fleet identity stays in the fleet.
- Depend on crate features, not copied source. Library callers need no Toolbelt
  subprocess or Canix dependency.
- Shared types are re-exported rather than reimplemented: `build-train`
  re-exports Fleetix's exact `Connection`, `Service`, `serve` and
  `policy_identity` over `nix-manager-core` (the `rollover` export was removed).
- Policy is explicit and consumer-owned. Review policy comes from `--policy`,
  `CANIX_REVIEW_POLICY`, or a user-owned `review.pkl`; a missing policy is an
  error and `Policy::default()` fails validation. PR source branches never
  supply policy, and credentials never enter receipts.
- Repeat `review ensure` to resume the same durable request. It reconciles
  ambiguous submissions without replaying them; only `ready` exits zero.
- Findings block until fixed in a freshly reviewed revision or dispositioned
  with source evidence; provider-addressed metadata cannot suppress them.
- Unsupported forges/transports error and native modes fail closed. Credentials
  stay in the declared environment or with the existing `gh` owner.
- Modules state their recovery boundary: cloud-host recovery keeps `/nix`,
  `/var/lib`, `/var/log`, `/etc/ssh` and snapshots on separate subvolumes, and
  snapshot count limits are not backups.

## Scope

- NixOS modules: CPU microcode, GPU vendor stacks and GPU routing, EFI/btrfs,
  pipewire, fwupd, boot assessment, hardware watchdog, cloud-host profile,
  build-train service.
- Home Manager modules: pinentry routing, OpenCode Claude subscriptions,
  modde/mpv GPU adapters.
- flake-parts modules for `treefmt-nix`, git-hooks, host-output selection and a
  ripgrep-based structure/boundary check; `lib.mk*Site` site plumbing.
- Rust library/CLI: runtime manifests, `review` (Forge/Provider contracts and
  guarded merges), `orchestration` (journal, admission, recovery),
  `qualification` (inventories, receipts, Cargo graph comparison, sealed
  handoff), `build-train`, `direct-network` and the execution protocol.
  The former GitHub/Roborev pairing lost its Roborev adapter; the GitHub forge
  and explicit Greptile adapter remain.
- Schemas and generated wire contracts (`runtime/ReviewPolicy.pkl`,
  `EXECUTION_PROTOCOL.md`) with generation scripts kept in the package.

## Non-goals

- Another host registry. Cloud hosts use the consumer's `nixosSystem` builder
  and normal NixOS options.
- Starting workers, fetching credentials or conferring merge authority.
  Orchestration keeps journals and admission policy; the consumer owns hosts,
  routes, models and permissions.
- Provider fallbacks. Greptile requires explicit policy and never acts as a default.
- A global GPU switch such as `DRI_PRIME`; roles stay independent and explicit
  settings win.

## Direction

Qualification now implements source-bound inventories, bounded receipts, legacy
evidence verification, deterministic export preserving directory symlinks
byte-for-byte, and composition-bound handoff sealing. Orchestration continues
work on bounded recovery and complete forge history. Typed Rust replaces scratch
evidence helpers; the 0.5.0 line moved shared construction to registry Fleetix.

## Place in the fleet

Canix pins the flake in `flake.nix` and uses `homeModules` and `nixosModules`
in `root/profiles/*`, `root/user/can/*` and `home/user/shared/skillnet.nix`.
`pink-raven` pins its own input for the execution-contract API.
`docs/src/operations/repository-review.md` documents `canix-toolbelt` review
and merge commands.
