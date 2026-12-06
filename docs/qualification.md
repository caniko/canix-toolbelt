# Source-bound qualification

## Hosted original-producer custody

`[ci.custody]` in `simit.toml` enrolls CI gates and grouped Nix builds
(`build (<group>)`, artifacts `nix-build-<index>`). On `workflow_run` completion,
Simit's generated `producer-custody.yaml` runs from the default branch, captures
each original attempt-1 producer and reports
`simit/producer-custody/<event>/<target-sha256>` on the source head. It replaces
`retain-producer-evidence.yaml` and `.github/original-producers.json`, which
held a runner throughout the producer run by long-polling. Historical Python
helpers, tests and failed packets stay unchanged.

### Failed packet: `b2ed9cc` push originals

Push custody [39338038977](https://github.com/caniko/canix-toolbelt/actions/runs/39338038977)
for `b2ed9ccbce228c24853564fdd1a2fd07df8a848e` reported
`simit: producer did not complete successfully`: two Nix producers in
[39338038850](https://github.com/caniko/canix-toolbelt/actions/runs/39338038850)
failed. PR originals and PR custody passed. No reruns; the push packet stays failed.

- `build (.#checks.x86_64-linux.direct-network-transitions)`: after `wg-proton`
  restoration, the inbound IPv6 direct probe (`directpeer` source
  `2001:db8:20::20` to `[2001:db8:1::1]:4096`) timed out in `check_direct()`.
  The same module, daemon and test sources passed in five other originals.
  **Open:** diagnose the intermittent IPv6 reply-path timeout.

## Hosted coverage applicability

`qualification verify-coverage SEAL --expected requirements.json --receipts
receipts.json --report-sha256 HASH` and library operation `verify_coverage`
check sealed `artifacts/coverage.json` against independently selected
obligations and provider-bound report/receipt hashes.

Take hashes from authenticated provider observations of repository, actual checkout
revision, workflow/generator identity, exact run/attempt, required terminal jobs
and artifact custody. Bundle hashes prove only self-consistency. The verifier
reports `coverage-integrity-and-applicability`; it doesn't gather forge evidence,
authenticate providers or authorize deployment.

`CoverageRequirements` selects a full `Composition` and nonempty stable-ID map:
exact `level`, sealed `gate` label and nonempty original `methods` per obligation.
`CoverageReport` matches composition and keys, mapping methods to terminal
statuses. Receipts must pass `verify_seal`; methods must all be `passed`.
It rejects failed, skipped, pending, cancelled, unknown, missing or extra results.
Consumers can bind all 174 original PostgreSQL selectors without replacing
inventory or frozen oracle bytes.

`producer` and `consumer-conformance` are distinct, with no implicit promotion.
Consumer conformance also binds immutable consumer artifact/source at
`Composition.sources["consumer"]` and the contract digest at
`Composition.inputs["consumer-contract"]`. Select all relevant patches,
features, tools and archived dependency inputs. Similar job names don't
substitute for exact cohort equality.

Hosted coverage excludes `live-acceptance`: observe configuration/runtime
equality, production restore/signature verification, recovery equality, explicit
thaw and application health separately on the live deployment.

The optional `qualification` feature exposes Rust APIs for source inventory and export,
command receipts, portable verification, Cargo graph comparison and handoff sealing.
For `canix-toolbelt qualification`, `cli` enables `qualification-cli` and thus
`qualification`; `cli,qualification` still works. Frontends call the library
directly and own output envelopes and exit handling.

## Run a gate

Supply a `RunRequest` JSON document with explicit roots and inputs:

```json
{
  "cwd": "/checkout",
  "sources": {
    "consumer": { "root": "/checkout", "paths": ["src", "Cargo.toml"] }
  },
  "inputs": {
    "lock": "/checkout/Cargo.lock",
    "cargoConfig": "/approved-cargo-home/config.toml"
  },
  "command": ["cargo", "test", "--locked", "--jobs", "2"],
  "environment": { "CARGO_BUILD_JOBS": "2" },
  "tools": { "rustc": "/approved-toolchain/bin/rustc" },
  "timeoutSeconds": 600
}
```

```text
canix-toolbelt qualification run --request gate.json --out /state/runs/test-1
canix-toolbelt qualification verify-run /state/runs/test-1 --expected composition.json
```

Run in an approved project environment. Use guarded Canix commands for Nix.
The library doesn't load direnv, approve shells, acquire Nix evaluation/activation
leases or select toolchains. Include all dependency source roots and environment
settings the command reads. It records relevant inherited Cargo/Rust settings
without serializing inherited credentials. Explicit overrides are recorded
verbatim; do not put credentials in them.

`inventory --root ROOT --git` selects tracked and unignored untracked files via
NUL-delimited Git output. Select Gitlinks separately. Explicit directories
include everything recursively, with no inferred build exclusions. Source
identity binds content, relative link text and executable bits. Escaping links,
non-UTF-8 names, special files, empty inventories and deleted tracked files fail.

Execution creates a new directory and pending marker before spawning, never
reuses evidence and streams stdout/stderr to files. A finite deadline is mandatory.
Cancellation/deadline stops the Unix process group and reaps its leader.
Producers exiting with live descendants fail. Receipts distinguish passed,
failed, cancelled, timed-out and source-changed; they bind the actual program,
explicit tool bytes/versions, request identity, before/after composition and
logs. Missing final receipts or changed source, inputs or tool bytes fail even on exit zero.

## Verify and seal

`verify-run` checks completed status, source inventories, request and log hashes,
and optional external composition. `verify-index` checks the Python relative-path/SHA-256
artifact index, rejecting traversal and symlink escapes. Unindexed files aren't evidence.

`verify-legacy-run` checks historical Python `source.json`, separate or combined
logs and optional retained lock; it exits nonzero for unacceptable runs.
It doesn't upgrade environment/tool/input provenance. External input and signature
obligations need recorded evidence; original receipts and frozen oracle bytes stay unchanged.

`verify-legacy-archive source.tar --index qualified-files.json` checks all tar
file contents against the Python path/hash map. It supports Git-exported
directories and resolves links in-archive without extraction. `content-only`
excludes executable bits and link text. Owning engines must separately apply
and check adapters that intentionally change source bytes.

`export-source --request inventory-spec.json --out source.tar` exports selected
bytes deterministically, rechecks source after writing and never overwrites.
`verify-archive source.tar --inventory inventory.json` checks without extraction.
Archives preserve executable bits and relative symlinks and require every link
target. Duplicates, hard links, escaping/cyclic links and special members fail closed.

Version 2 inventories hash exact relative symlink text and record the link's
executable bits for file or directory targets. Export requires separate target
selection, never implicit traversal. Directory links currently require a
nonempty, symlink-free selected subtree. Reject entries below archive symlinks.
Version 1 inventories and receipts still verify with target-content hashes;
legacy content-only verification uses version 1.

`seal --request seal-request.json --out /state/handoff` takes explicit `composition`,
nonempty `gates` (label → run directory), independently selected `expectedReceipts`
(label → receipt hash) and optional `artifacts` (name → file). All gates must pass
on that composition. It copies receipts, requests, logs and selected artifacts
with a hash index.
`verify-seal /state/handoff --expected composition.json --requirements gates.json`
requires the exact external gate set and attempt hashes, rejecting omissions
and substitution of an older pass for the independently selected attempt. Seals record integrity, not signatures or deployment authority.
Verify archive-to-source separately; sealing doesn't confer source identity.

## Cargo graph evidence

`parents metadata.json syn --version 2.0.119` preserves immediate parents,
features, dependency kinds, target expressions and shortest workspace paths in
the Python parent-report format. Unreachable resolved parents have empty paths.
`graph-delta before.json after.json` compares full name/version/source identities,
detecting source changes at the same version. Missing resolve graphs, duplicate
IDs and unknown references fail closed.

Cargo target expressions are graph facts, not compilation or runtime evidence.
These commands don't change dependency policy, select releases, collect passing
subsets of required gates or assert full Atlas acceptance.

## Python migration coverage

| Historical helper capability | Permanent Rust operation |
| --- | --- |
| `qualify.py`, `qualified-run.py`, `graph_run.py`: run, log, bind source/lock/tool inputs | `execute`, `verify_run` |
| `verify_handoff.py`: artifact hashes and portable run integrity | `verify_index`, `verify_legacy_run`, `verify_source_archive` |
| `graph.py`, `seal_join.py`: parents, shortest paths, distribution changes | `graph::Metadata::parents`, `graph::Metadata::delta` |
| `seal.py`, `seal_join.py`: source export and gate-bound handoff | `export_source`, `seal`, `verify_seal` |

Application-specific patch selection, Git signature/bundle qualification and
platform/UI gates stay with their owners. Keep old evidence as fixtures;
use the Rust operations without rerunning or replacing the Python helpers.
