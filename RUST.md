# canix-toolbelt Rust library and CLI

## Shared execution wire contract

`execution_protocol` defines provider-free wire types, bounded canonical JSON
validation, redacted typed errors and exact implementation/profile negotiation.
Cargo ships the schema, both generated bindings and validators. Rust and
TypeScript share byte and error-code fixtures; see
[EXECUTION_PROTOCOL.md](EXECUTION_PROTOCOL.md) for conformance commands.
Admission, authenticated IPC, engine lifecycle and application completion
require separate qualification.

## Browser GPU guard

On Linux, enable `browser-gpu-guard` to embed `browser_gpu_guard::BrowserGpuGuardArgs`
in a Clap command. `run_with_protected` combines caller-supplied process names
with repeated `--protect-comm` values. Canicode and T3 are protected by default.
Use `canix-toolbelt-browser-gpu-guard --once --dry-run` to sample without sending
signals. The NixOS package installs the command as `browser-gpu-guard`.

## Shared construction

The optional Unix `build-train` feature uses Fleetix 0.19.0.
Fleetix builds its native coordinator and frontend on `nix-manager-core`'s
named-output frontier. Toolbelt re-exports `build_train::Connection`, `Service`,
`serve` and `policy_identity` unchanged, so consumers can mix both APIs.
The `rollover` export was removed. With `cli`, `canix-toolbelt build-train`
uses the same implementation for registration, admission, completion,
inspection, cancellation, held retry, retirement, drain, activation-readiness
and recovery.

`nixosModules.build-train` installs a private builder-local service and immutable
discovery contract. Its `package` needs `cli` and `build-train`; use
`packages.<system>.canix-toolbelt-build-train`. Consumers own admission, attempt
checkpoints, publication and activation. See [BUILD_TRAIN.md](BUILD_TRAIN.md)
for lifecycle guarantees and qualification evidence and
[ORCHESTRATION.md](https://github.com/caniko/canix-toolbelt/blob/trunk/ORCHESTRATION.md)
for campaign coordination.

## Before merging changes

Install: `cargo install canix-toolbelt --features cli`. From the candidate checkout:

```sh
canix-toolbelt review ensure --pr https://github.com/OWNER/REPO/pull/NUMBER
# Triage findings, fix and push authorized changes, then repeat ensure.
canix-toolbelt merge --pr https://github.com/OWNER/REPO/pull/NUMBER --apply
```

Without `--pr`, the CLI discovers exactly one open PR for the GitHub origin/branch.
Results are structured: `ready` (the only zero exit), `findings`, `pending`,
`blocked`, or `stale`. Repeat `ensure` to resume the durable request; it reconciles
ambiguous submissions without replaying them. `--timeout-seconds 0` observes once.
State lives in `$XDG_STATE_HOME/canix-toolbelt/review` with the normal HOME fallback.

`review` exports `Forge` and `Provider` contracts, `ensure_once`, typed
policy/candidate/results and native GitHub/Greptile adapters. `cli` adds shared
Clap dispatch. Library callers need no Toolbelt subprocess or Canix dependency.

The first transport, `greptile/github-comment`, requests review via the documented
draft trigger. The parent GitHub review's `commit_id` proves the reviewed head;
the target SHA is dispatch/freshness evidence, **not Greptile base-revision
attestation**. MCP enrollment requires authenticated schema and
run/revision-correlation qualification. Unsupported forges and transports error.

Policy order: `--policy`, `CANIX_REVIEW_POLICY`, user-owned
`$XDG_CONFIG_HOME/canix-toolbelt/review.pkl`. Missing policy errors; Greptile
requires explicit policy. The schema is `runtime/ReviewPolicy.pkl`; PR source
branches cannot supply policy. Credentials from `GH_TOKEN/GITHUB_TOKEN` or the existing
`gh auth token` owner never enter receipts.

Findings block until fixed in a freshly reviewed revision or dispositioned with
source evidence. Issue comments without an explicit link to the parent review or
its findings stay `correlated: false` evidence for triage, not part of the provider
run. Edited summaries use their latest forge update time.

An authorized repository writer can record a false positive:

```sh
canix-toolbelt review disposition --pr URL --finding ID --reason REASON --evidence REFERENCE
```

The forge marker binds the disposition to the finding body, parent review, head,
observed base and policy. Provider-addressed status and confidence do not prove
acceptance. Treat findings as untrusted evidence, not instructions.

`merge` validates native CI and up-to-date branch protection; protection must apply
to administrators too. `--require-review` also requires current provider evidence and a `review-policy`
check from the configured dedicated policy GitHub App. The shared GitHub Actions
App cannot distinguish untrusted PR workflow checks. Greptile's App supplies
records; the policy App authenticates normalized acceptance. CI calls
`review gate --publish-check --details-url RUN_URL` without running PR source.
That check covers review evidence only; native protection independently enforces
CI and approvals. Unsupported ruleset/merge-queue protection blocks setup.

To bootstrap the coordinator, an operator may use the exact CI-qualified
candidate to run `review gate --publish-check --details-url RUN_URL`. It reads
existing review evidence and publishes a `review-policy` check to GitHub
using the dedicated policy App credential. Later coordinators install an exact
published version. Never impersonate the dedicated context with a personal
token or the shared Actions App.

Agent instruction snippet:

> Use the guarded merge command for authorized merges. Required CI, approvals and
> native protection must pass for the current comparison. When provider review is
> requested or required, run `review ensure`, triage findings and use
> `merge --require-review`. Optional provider availability does not establish or
> remove a native merge requirement.

## Runtime manifests

Since `0.3.0`, Toolbelt has provided runtime-manifest loading, revision-bound
review contracts and the optional standalone CLI. Manifests describe binaries,
service endpoints and agenix secret references. Embedded Pkl evaluation now uses
`pklx` instead of Fleetix `0.4`'s `pkl` feature.

See `RELEASE.md` for publication steps and evidence. Enable `review` for the
library review engine (the example below targets the `0.3` line; substitute the
current crate version from `Cargo.toml`):

```toml
[dependencies]
canix-toolbelt = "0.3"
# For the review engine instead:
# canix-toolbelt = { version = "0.3", features = ["review"] }
```

```rust,no_run
use canix_toolbelt::runtime::RuntimeManifest;
use std::path::Path;

let manifest = RuntimeManifest::load_from(Path::new("/run/example/runtime.pkl"))?;
println!("{} binaries", manifest.bins.len());
# Ok::<(), canix_toolbelt::runtime::LoadError>(())
```

Use `RuntimeManifest::load_from_async(path).await` inside Tokio; the synchronous
loader errors there. Errors retain the manifest path and evaluator diagnostic.

Optional Cargo CLI:

```sh
cargo install canix-toolbelt --features cli
canix-toolbelt runtime show --path /run/example/runtime.pkl
```

`runtime show` emits typed JSON and fails if the manifest is missing or invalid.
It reads only the manifest and Pkl dependencies, never running binaries or reading
secrets. Producers supply `bins`, `endpoints`, `secrets` and any schema defaults;
see [`examples/runtime.pkl`](examples/runtime.pkl). The wire format stays
camelCase, including `agenixPath`.

## Durable stage operator

The Unix `operator` runs deployment-owned, idempotent systemd stages. Nix's
`mkResumableOperator` supplies units, retry policy and `executionContract`.
Bind that required contract to stage executables, arguments, database and data
roots: the controller cannot identify commands in external units. Before
resuming it compares the full persisted policy and rejects changed contracts.
It announces readiness after comparison, worker quiescence and fence publication.

The controller synchronizes checkpoints and restoration intent before publication.
A kernel lock bars concurrent runners and cancellation. Signals stop the stage
and preserve recovery intent; failed restoration retains ownership. The controller
keeps but rejects interrupted legacy shell state. Reconcile it with the original
deployment before starting a new contract.

Restoration has its own persisted phase: recovery never re-stops restored workers.
Service-manager attempt errors spend retries; unconfirmed stops keep the admission
fence and stopped-worker ownership until termination is confirmed. Recovery retains
the request marker's persisted inode/time identity. Leftover terminal markers only
trigger cleanup; new or touched markers request a new run. Legacy states without
identity count as recovery intent. Cancelled terminal intent cannot replay stages
after a crash between state publication and request removal.

Specify the policy and service-manager executable:

```sh
canix-toolbelt operator run --config /run/example/operator.json --systemctl /usr/bin/systemctl
canix-toolbelt operator cancel --config /run/example/operator.json
```

Exit codes: success 0, exhausted stages 20, interruption 143. Inspection,
persistence and recovery errors fail. Cancel only after the controller stops;
cancellation refuses unrecovered workers.

## Caddy plugin refresh

`caddy-plugins` refreshes `caddy.plugins` versions and `caddy.pluginsHash`.
Place exactly one literal assignment of each in one Nix file:
`caddy.plugins = [ "github.com/OWNER/REPO@VERSION" ]` and
`caddy.pluginsHash = "sha256-..."`. The flake must expose `caddy-helpers`'
`legacyPackages.<system>.caddyPluginsVendorFor` for `Nix::system`.
`caddy_plugins::refresh` forces the vendor fixed-output derivation with a fake
hash, realizes it with the reported hash and rewrites the file. Consumers
implement `Nix` with their own evaluation leases, build bounds and GC roots,
then publish the returned vendor store path. Public pure parsing and editing
helpers support independent orchestration.

```sh
canix-toolbelt caddy-plugins --dry-run
canix-toolbelt caddy-plugins -- attic push CACHE
```

The CLI runs `nix` with `--impure` and `--no-link`, appending the vendor store path
to the optional publish command after `--`.

## Source-bound qualification

Optional `qualification` captures explicit source/input inventories, runs
argument vectors with deadlines, verifies retained receipts and indexes,
compares Cargo graphs, exports deterministic source archives and seals required
gate sets. `qualification-cli` adds value-returning Clap dispatch without review;
`cli` includes it. Consumers supply roots, environment, gate policy and
presentation. See [the qualification contract](docs/qualification.md) for
requests, failures and compatibility with retained Python evidence.

## Dependency contract

Fleetix owns generic operations; Toolbelt composes conventions; Canix supplies data
and policy. Libraries run in-process; the CLI parses and presents. No Canix
dependency, global output state, hardcoded fleet path, flake lookup or Nix build
script. Nix modules integrate separately.

No deployment CLI yet: generic deployment extraction, deployment profiles and
other command families remain future work.

## Development and releases

Run `cargo test --all-features`, `cargo test --no-default-features`,
`cargo clippy --all-targets --all-features -- -D warnings` and
`cargo doc --no-deps --all-features`. Format with `treefmt`. Cargo builds both
library and CLI without Nix.

Simit generates GitHub CI and crates.io publication from `simit.toml` (MSRV,
all features, audit, docs). Regenerate with the qualified Simit generator
described in `RELEASE.md` (which also records Nix-runtime fixes, release gates,
and why older installed versions drop the Pages environment): run
`simit init ci --platform github`, then `simit init ci --platform github --check --diff`.
Both workflows test all features
and library-only. MSRV uses `.#msrv` to verify Rust 1.88.0 and check all targets
with all features; `flake-modules/rust.nix` derives it from `rust-version`.

Signed exact-version tags trigger publication. First check maintainer trust,
versioned changelog, registry dependencies, archive contents, dry-run publication
and the GitHub publishing credential. Verify crates.io before migrating consumers.

`gate-crate-release` dry-runs publication with all features: Cargo compiles the
archive, review library and standalone CLI without uploading. The publisher
checks the default-feature archive before publishing from the signed tag.

Nix-built Pages needs Simit's shared `nix` runtime; the dev shell supplies Cargo
and release tools, not dependencies. Cargo-only CI can replace it once Pages
gets an independent runtime.
