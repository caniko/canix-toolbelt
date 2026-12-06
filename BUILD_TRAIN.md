# Shared construction

Toolbelt `0.5.0` preserved public build-train paths as adapters to registry
Fleetix `0.6.0`. Fleetix owns the builder-local coordinator, backend,
standalone commands and roots. Toolbelt reuses its `Connection`, `Service` and
command types and keeps the `Result<ExitCode, String>` runner contract.
Enable `build-train` and, for the executable, `cli`. That release required
published Fleetix `0.6.0`; `nix-manager-core` `0.3.0` owned native realization.

Since Fleetix `0.5.1`, completion and restart preserve request-local terminal
failures before importing store evidence. Materialized outputs cannot clear a
failure; that request still needs explicit retry and live admission.

## Service and policy

Give `canix-toolbelt.services.buildTrain` an existing operator account, qualified
feature-enabled package, builder identity and consumer resource admission contract.
It provisions a private same-UID socket, private persistent state and preparation
directories, and request-scoped direct GC roots. Its memory ceiling does not replace
Nix daemon build-resource admission.

Workers and graph planners have separate capacity. Realization has its own
worker deadline. Planning replies must allow for both the dry-run budget and
the derivation-walk budget, plus termination grace. The walk can issue multiple
batched queries within its budget.

The immutable policy digest uses versioned positional JSON. It binds backend
tools, system, store-root namespace, substitution policy, worker and planner
limits, queue capacity, aging, deadlines, socket/state locations, memory ceiling,
and admission identity. The service fixture checks Nix/Rust parity independently
of `serde_json/preserve_order` feature unification.

Toolbelt imports Fleetix's service and aliases its option leaves, sharing one
policy renderer, systemd unit and root lifecycle. New configurations bind operator
identity in the opaque version-2 admission string. At startup, foreign protocol
or policy journals are discarded; the train starts empty, and Nix deduplicates
their scheduled outputs. For policy changes, activate and restart without a staged
handover. Activation fences expire after `fenceSeconds`, so dead owners cannot
hold dispatch.

## Request lifecycle

Callers evaluate and freeze source, then `Register` exact derivation and
named-output roots before live preparation checks. `Register` records the request
durably; it stays held until `Admit`. Callers own attempts, checkpoints, cache
publication and activation.
Discovery checks the builder identity at the caller-supplied path. Only an absent
default allows standalone operation; invalid explicit, malformed or mismatched
contracts fail, including dangling default symlinks.

Planning never blocks completion, status, cancellation or activation fences.
A timeout fails the request but holds planner capacity and roots until exit.
Explicit retry restores held admission without bypassing caller checks.
Disconnect detaches; cancellation removes only that request's pending interests.

Explicit `Retire` archives a terminal request's identity, outcome and graph
before removing membership and releasing its private root namespace. Status stays
available. Live planners, running interests and fence owners block retirement.
Root-release failures remain retryable across restarts; other requests and caller-owned
attempt roots keep independent pins.

Retention and retirement use the same archived closure: selectorless source,
requested derivations, reachable derivations and outputs. Exclude unused sibling
outputs in native derivation JSON; retain restored parents' dependencies even
when restoration prunes dispatch. Unrelated entries, even well-formed store
symlinks, preserve the whole namespace for inspection.
Retiring a newer activation never authorizes an older superseded request.

## Qualification status

Toolbelt `0.4.0` passed all-feature and library-only tests, warnings-denied Clippy
and rustdoc, and packaged archive compilation with registry dependencies.
Path-patched lifecycle fixtures qualify only captured candidates. Evaluation and
Rust regressions cover native policy and private roots. A bounded real Nix
fixture covered cold dispatch, late joining, shared-dependency priority,
independent completion, cancellation, held retry,
restart, fence recovery and archived request-local root release. A signed local
cache fixture covered NAR restoration, content verification, dependency pruning
and cache-loss rejection with compilation disabled for every realization.

Consumers still qualify production resource admission, activation, Atlas/Murph
behavior and measured performance. Routine fleet enablement requires qualified
upstream publication and registry-only consumption.
