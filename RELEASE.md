# Rust release execution

## Paperclip integration qualification (2026-10-19)

The qualification branch retains two rejected downstream candidates:

- `acf23fa1ae943ec471688a9c30e07c432bd8dd85`: the original
  [CI run](https://github.com/caniko/canix-toolbelt/actions/runs/39184097857)
  failed the ZIP audit. The successor uses published Pklx `0.2.0`.
- `bd75045594045fbaf3ed2c98bff209187ea974cb`: the original
  [CI run](https://github.com/caniko/canix-toolbelt/actions/runs/39189037001)
  passed all six jobs. Its original
  [Nix run](https://github.com/caniko/canix-toolbelt/actions/runs/39189036972)
  passed 32 of 34 jobs. A connection reset broke Roborev's Nix installer download
  before setup. The resumable-operator runtime's cache transfer returned HTTP 416
  before VM execution; the transport cause remains unproven.

The [retention run](https://github.com/caniko/canix-toolbelt/actions/runs/39189036965)
preserved terminal attempt-1 evidence without granting acceptance. SHA-256:

- [Custody artifact](https://github.com/caniko/canix-toolbelt/actions/runs/39189036965/artifacts/12160742578):
  `e103df691519a21c91f2aab60f05b167bdf722c0b67b57bc68476e3b4a41f815`.
- Retained Nix provider logs: `7d8f1f02dbc9b45435ec61192b29fa27c4e17c4a730fc3019450294c1bb98b1c`.

Require fresh original attempt-1 runs for every mandatory producer. Inspect
mandatory outcomes and environment bindings; verify at least 30 days of artifact
retention remaining. Prior passes and failures give no execution credit.
Publication and production activation have separate gates.

## 0.4.0 shared construction

Historical release record: optional Unix `build-train` used registry Fleetix `0.5.1` and nix-manager-core
`0.3.0`, retaining Toolbelt `0.3.0` Roborev interfaces and qualification fixtures.
`packages.<system>.canix-toolbelt-build-train` enabled it; default library/CLI
had no coordinator service.

- Native backend: [run 37512848122](https://github.com/caniko/nix-manager-core/actions/runs/37512848122),
  18/18 publication steps passed. Downloaded registry SHA-256:
  `927c3eb02e457b2a8f7b4c44d86b9d6ccf136234c87e977b13813f2e13ad1253`.
  Canix provisioned credentials via targeted Secret Manager sync from `age/secrets/users/can/crates_io.age`.
- Fleetix recovery fix: [run 37526212444](https://github.com/caniko/fleetix/actions/runs/37526212444),
  20/20 publication steps passed. Unyanked `0.5.1` SHA-256:
  `430f1aa9a8a5f7a3581c0d6e9fa25a3067355fe560bb3a8c798c723906153987`.

`0.4.0` tagging required full exact-candidate hosted CI, all declared Nix installables,
Simit `afb7939` parity, maintainer trust and archive inspection. Post-publication
gates: unyanked version, matching checksum, then registry-only `build-train` build.
Separate production admission, host activation and Atlas/Murph gates:
[BUILD_TRAIN.md](BUILD_TRAIN.md).

## 0.3.0 Roborev publication

Historical release record: [PR #9](https://github.com/caniko/canix-toolbelt/pull/9) merged the producer for
Toolbelt `0.3.0` and the independent Linux worker `0.1.0`. Both required full CI,
all declared Nix installables, native worker regression/publication gates,
maintainer trust and archive inspection. Final receipt coverage and ID/UUID
custody fixes belonged in the `0.3.0` release notes. HEAD no longer includes Roborev.

Publication required signed annotated tags (numeric `0.3.0` and `roborev-worker-0.1.0`)
verified against the pinned maintainer keyring. Root `publish-crate.yaml` covered
only Toolbelt; Cargo had to publish the separately qualified worker from the same
tagged source. Migration required both registry versions and archive checksums verified.
Nix pins the qualified producer separately; registry availability cannot qualify a flake revision.

## 0.2.0 publication

Historical release record: `0.2.0` added the review library and guarded CLI
([PR #6](https://github.com/caniko/canix-toolbelt/pull/6)); the dated changelog
and Cargo release validation came in [PR #8](https://github.com/caniko/canix-toolbelt/pull/8).
Gates for the exact merged revision, in order:

1. Full CI and Nix installable builds. `gate-crate-release` used
   `cargo publish --dry-run --locked --all-features` to compile the archive
   with review and CLI enabled.
2. `simit release trust check`, confirmation of the operator identity and key,
   and an unused `0.2.0` tag locally and remotely. Workflow generation and
   verification required qualified Simit `aab017d8bc5db17133d7730585b441cd0246a731`;
   older versions could not parse that `ci.nix_build` policy.
3. Signed annotated `0.2.0` tag, verified before pushing that exact tag.
   `publish-crate.yaml` accepts numeric semver, verifies signatures against
   `keys/maintainers.gpg`, reruns flake, tests, MSRV, audit, docs, Clippy and the
   default-feature dry-run, then publishes using `CRATES_IO_API_TOKEN`.
4. Successful publication and unyanked `0.2.0` in the crates.io version API
   before installation or Cargo migration.

Verify the existing `CRATES_IO_API_TOKEN` at publication. Unconfigured Pages
failed separately, not in the publisher. Provider-review App enrollment and
native protection gate runtime `merge --apply`, not packaging.

## Initial release record (2026-09-30)

On 2026-09-30 the operator authorized publication and downstream sync of
Fleetix `0.2.0` and canix-toolbelt `0.1.0` for library/release changes only,
excluding concurrent topology/health and cloud-host/public-edge work.

## Publication and credentials

- Fleetix `0.2.0`: unyanked via crates.io API on 2026-09-30; signed tag
  `cce1be1ce91ba90f385aad18c21eacf0164e42fb`.
  [Full CI](https://github.com/caniko/fleetix/actions/runs/36644730641) and
  [publication](https://github.com/caniko/fleetix/actions/runs/36646242304) passed.
- Toolbelt: release-only `90bd092`; Zola sandbox CA fix `416364f`.
  [full CI](https://github.com/caniko/canix-toolbelt/actions/runs/36646299699)
  passed. After registry Fleetix `0.2.0` alignment, the isolated archive
  again passed both test/Clippy modes, rustdoc, listing and dry-run, plus audit
  and release metadata. The signed `0.1.0` tag required aligned CI.
- On 2026-09-30, full `modde-crates-io-api-token` sync applied the Codeberg user
  secret and both GitHub repository secrets after hardware-key decryption and
  Codeberg OAuth renewal. GitHub listed `2026-09-30T05:50:12Z` (Toolbelt) and
  `2026-09-30T05:50:13Z` (Fleetix). Stale `regicide-attic-token` was left alone.

## Validation evidence

Isolated Git-tree archives preserved concurrent checkout edits.

- Fleetix: 66 all-feature tests, library-only tests, both Clippy feature modes,
  warning-free rustdoc, treefmt, package listing, publication dry-run, and audit.
  GitHub CI also passed Nix checks and actual Rust 1.88 MSRV compilation.
- Toolbelt before Fleetix alignment: seven all-feature and five library-only
  integration tests, a doctest in each mode, both Clippy modes,
  warning-free rustdoc, treefmt, package listing, publication dry-run, and audit.
  Named MSRV-shell and all 36 x86_64 Nix checks evaluated successfully. Full CI
  passed after the CA-bundle fix; the local site-helper check built.
- Tests covered explicit consumer paths, schema defaults, typed entries, source-preserving
  errors, async loading and CLI subprocess with empty search path. Loading used the embedded evaluator.
- Maintainer trust and signatures passed with the configured operator identity; no substitution or hook bypass.

## Generator and operational follow-ups

Historical 2026-09-30 record: Simit generates CI and publication. Authorized checkout invocation for feature-policy,
actual MSRV in Nix/split-runner jobs and named MSRV shells:

```sh
direnv exec . cargo run --manifest-path ../simit/Cargo.toml -- init ci --platform github --check --diff
simit release trust check
```

Installed Simit would have removed the required Pages environment. Source kept
Nix CI and Pages, Cargo for crates, Harbor only for toolchains; it covered
library-only and CLI-enabled builds. `.#msrv` verified Rust 1.88.0 and cleared inherited nightly flags.

- Simit's concurrent renderer/flake fixes were uncommitted. Six release-gate
  regressions, 44 flake-generator integration tests and 16 renderer unit tests
  passed; `init_ci` previously passed 90/91.
  `check_failure_hint_includes_effective_generation_flags` and six dead-helper
  warnings in concurrent `src/commands/init_ci.rs` needed coordination.
- Unconfigured GitHub Pages returned HTTP 404 (`Get Pages site failed`); crate CI passed.
- `canix secret sync` panicked on incompatible Clap `verbose` types. Workaround: guarded evaluation of
  `.#secretSyncTargets`, then `secret-manager sync --config <evaluated-json>
  --target modde-crates-io-api-token`. The old workspace checker rejected GitHub
  origins; publisher contracts and forge secret listings established readiness.
- The hooks-only template assumed a `pkgs.rust-bin` overlay absent from ordinary packages.
  Hook integration had to keep treefmt and the named MSRV shell.

## Downstream migration

Historical 2026-09-30 plan: required crates.io verification of Toolbelt `0.1.0` first:

1. A versioned `canix-toolbelt` dependency without default features, inherited
   by `canix-foundation`.
2. Library runtime types/loading with the `/run/canix/runtime.pkl` default
   facade, JSON shape, diagnostics, role gates, amended-schema and missing-file tests.
3. Registry Fleetix `0.2` replacing the Git pin: one shared Fleetix series.
4. Cargo.lock and obsolete Cargo Git hashes updated together.

Canix's three-product contract: `docs/src/design/cli-products.md`. This release
loaded manifests; deployment extraction and CLI remained future work.
