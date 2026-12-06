# Native campaign coordination

The optional Unix `orchestration` feature provides restart-safe, host-neutral
primitives for existing campaigns. Consumers own inventory, routes, credentials,
model/permission policy, goals and native adapters; Canix owns its fleet
frontend. The API never starts workers, fetches credentials or grants merge authority.

## Journal compatibility

`Manifest::validate` checks complete assignment counts, distinct existing owners,
linked repairs and releases, and producer references. Refresh accepts added
registered linked work, not ownership or class changes or lost assignments.
`linkedReleasePRs` and `linkedReleasePRCount` stay separate from baseline and
supported repairs. `Manifest::coverage` reports per-class counts and native
state totals including UNKNOWN; consumers retain unknown manifest and journal fields.

Declared producer IDs enter the event hash before handoff, triggering immediate
delivery. The evidence map includes every producer, with explicit nulls for
missing handoffs. Missing or empty digests block progress/terminal certification
and audit adoption; only delivery of a fresh complete audit restores dependency-audit
coverage. Each transition to incomplete evidence advances the durable generation
once for subsequent event/audit fingerprints: pre-loss audits cannot complete
even after identical bytes return. Retain exact waiting reports, retry metadata
and bounded follow-up obligations while evidence is incomplete.

Transactional `refresh` preserves pending IDs/bodies, audit checkpoints, admission
history and unknown fields. Source/review/CI hashes exclude poll times and derived
progress. Terminal hashes ignore unrelated later target/check movement, not
historical feedback edits. Keep sorted ASCII JSON and legacy finite-number
spelling. A checked monotonic per-PR generation survives feedback/state changes
and collector record replacement. Reclosing requires a fresh generation-bound
audit even for identical history; unrelated terminal movement doesn't advance it.

Refresh compares the validated `retainedManifest` across restarts. Initial imports
must cover journaled scope. Legacy imports with retained packets require a complete
explicit assignment-to-packet map and matching `sessionID` / `ownerHost`; otherwise
store the independently verified historical `retainedManifest` under the shared
writer lease first. Never infer historical owners from the replacement. Failed
imports leave pending bodies and checkpoints untouched; matching imports preserve
exact inputs and unknown fields. Hash assignments and producers in stable identity
order: reordering alone neither triggers a turn nor expires dependency audits.
Persisted IDs and bodies keep their hashes.

Progress and terminal audits require a delivered event whose retained observation
matches current source, feedback and dependencies. Unbound legacy deliveries
need a fresh turn to certify progress. New source-bound audits supersede stale
coverage only with a current feedback fingerprint. Adapters keep original import
bytes, supply source-bound digests and reports, and report observation failures
independently.

Neither an idle session nor a waiting report proves completion. `finished`
requires complete idle host observations and exact audited terminal coverage,
including linked work and pending admissions. With dependencies, require a refreshed
matching manifest, current retained dependency fingerprint and per-PR audit
coverage; added producers cannot certify against pre-refresh journals.
Audited terminal PRs with `ready_for_work` checkpoints need durable delivery of their
progress version: retain pending `progressVersion`, record `deliveredProgressVersion`
on acknowledgment. Waiting obligations survive refresh, restart and recheck
delivery. Only a supported non-waiting report bound to current delivery and source
can release them and permit completion; stale reports cannot replace current
waits. Keep source-bound audits. Missing or unsupported statuses abort refresh
before audit adoption.
Untimestamped waits start the recheck delay at receipt, not pending submission.

## Admission and recovery

`Policy` sets host capacity, producer priority, explicit first-goal expedites and
ordering. `select` rejects incomplete/wrong-host activity and picks original
owners only: first current-goal turns, then oldest repeat admissions by parsed
RFC 3339 instant. Unknown times sort last; invalid preparation times fall back
to valid delivery times.

`prepare` keeps pending bodies verbatim. Persist via `atomic_json` before
submission. Reconcile ambiguous IDs exactly against inbox and transcript: a
transcript 404 can coexist with queued input. Before observation, reconciliation
or dispatch, retained prompts need nonempty event version, goal-policy and
preparation metadata. Legacy observation/progress bindings may be null; body
event metadata, if present, must match. Malformed imports leave the journal
unchanged and fail before provider effects. `acknowledge` needs the exact
persisted ID and records delivery, not execution or acceptance. Verify owner
identity/model/permissions before native submission; OpenCode V2 prompts cannot
override the registered session model. Fresh inputs advance durable
`admissionGeneration`, preventing reverted events from reusing delivered IDs
without changing pending IDs or bodies.

With an injected clock, `record_idle_recovery` allows at most three bounded
continuations per source without a usable checkpoint; `schedule_recheck` allows one bounded
follow-up per unchanged wait. New source/evidence or reports can release work.
Persist `pending.submissionAttemptAt` before each POST and retain
`deliveredSubmissionAttemptAt` in the receipt. Recovery compares full instants
against the actual attempt, conservatively using `deliveredAt` for legacy
receipts; preparation time alone is insufficient.

`Lease` locks the existing persistent anchor without replacing or unlinking it.
`atomic_json` uses private, fsynced, collision-resistant create-new staging and
atomic rename; abandoned legacy temp files stay untouched. Scope the state
directory and share one writer lease, including with the legacy coordinator at
cutover. Evaluation, activation and campaign leases are distinct.

## Read-only shadow qualification

```sh
cargo run --locked --features orchestration --example orchestration_shadow -- \
  MANIFEST STATE CONTROL HANDOFFS
```

The example checks manifest/journal event-hash parity, pending body preservation
and input digests, without admission, submission or journal writes. Use a retained
snapshot for repeatability; live handoff changes can legitimately change events.
This supplies wire-compatibility evidence, not live cutover or completion qualification.

Before enabling, qualify and publish through the normal release workflow and
verify the registry artifact. Separately qualify consumer transport (including
host-aware IPC), complete forge collection, evidence exchange and single-writer
idle-boundary cutover.

## Native driver and observation boundaries

Before admission, `driver::cycle` checks all declared hosts, exact owner
titles/models/permission selectors, mirror execution and inboxes, queued-input
capacity and context pressure. Keep original selectors in `Expectations` and
verify the selected agent's effective policy. Compare prompt receipts to exact
inbox and transcript payloads. Publish before submission; lost responses keep
pending IDs and bodies. Read-only cycles neither publish nor submit.

`observe` and `cycle` call `Adapter::acquire_observation_fence` before provider
reads and hold the owned `ObservationFence` through durable admission, compaction
and dispatch. All writers of owner/mirror sessions, usage, policy, inboxes,
compactions or host activity/reservations honor that native authority. Acquire
scope atomically or in stable order; release partial acquisitions on error.
`verify` fails closed on authority loss; `Drop` releases on all exits. Local
mutexes and repeated idle reads don't qualify. The default returns `Unsupported`
before reads, writes or dispatch. V2 needs consumer-qualified native exclusivity.
Revalidate both inboxes before using capacity, reject duplicate receipt IDs,
validate all pending receipts before journal commit, and recheck selectors
immediately before submitting prompts or compactions.

Compact at 180k observed input/cache tokens; hard ceiling 300k. New IDs hash a
versioned session and physical message ID tuple with unambiguous boundaries.
Persist requests before submission; retry retained IDs (including legacy) and
bodies verbatim. Distinguish queued, running, completed and failed; only verified
completion releases continuation.

Fetch usage with V2's pre-pagination assistant/compaction filters, at most four
64-message pages per type. Preserve `{data, cursor}` in `Reply.data` when
pagination is possible. Missing, malformed, overflowing or exhausted usage fails,
never defaults to zero. Count input and cache reads and writes. Keep the actual
usage-bearing assistant ID despite newer empty assistants or completed
compactions. Share an identity set across both kinds to prevent aliases.
Unknown pending-compaction statuses retain the request, report malformed
evidence and block dispatch.

Queued compactions are healthy waits. Native queued/running work reserves owner
capacity and blocks prompts and new compactions even without a journaled request
or with newer assistant messages. Report exact records in `inProgressCompactions`;
completion releases capacity without inventing requests. Exhaust bounded filtered
history independently of context reset: newer completed/failed records cannot
hide older reservations. Incomplete pages or exhausted bounds fail observation.

Before publication or dispatch, compare the complete validated history again,
including reservations older than the exposed newest record and context-reset
witnesses. Any changed set or record fails the cycle. Re-fetch and compare the
exact physical assistant identity and usage before admission. The native fence
prevents a turn between activity reads from hiding changed context or bypassing
compaction/the 300k ceiling; authority loss invalidates observation even if both
reads say idle.
Before observation, publication or capacity selection, non-null compactions need
an object body, valid durable message and physical IDs, steer delivery and a
retained preparation marker. Use `occupied`, including all queued inputs, for
`finished`; refresh after mutations before claiming completion.

`snapshots` collects full GitHub/Forgejo history via explicit authenticated
transports. Bind exact canonical URLs (`/pull/` on GitHub, `/pulls/` on Forgejo)
with positive canonical decimal PR numbers; no aliases. Both re-fetch complete
check rollups after history collection and reject malformed ones.
Malformed/truncated pagination, repeated cursors or changed comparisons fail
collection. Each collector budgets 128 requests across nested pagination and
2,000 inline comments per PR, requiring globally unique inline-comment IDs.
Exhaustion fails, never returns a partial snapshot. Keep the last valid snapshot and log
errors. Evidence supports scheduling, not merge or closure authority.

GitHub paginates issue comments, reviews, outdated/resolved threads, nested
inline comments and check contexts. All connections need stable declared counts;
the single checked commit must match the head. Validate scheduling enums,
booleans, branches and requested comment, review, thread and check-context fields
before publication. Missing nullable fields are truncated evidence; explicit null
is valid for deleted authors, review commits/submission times and pending-check
conclusions, timestamps and URLs. Before history, require full 40-digit hex
revisions and RFC 3339 update identity. Match the requested PR URL; recheck it,
opaque ID and all published mergeability, review, draft and target fields at final
fetch. Accept native deprecated `DRAFT` alongside `isDraft`. Recheck repository
`viewerPermission`. Missing/unsupported values fail, but retain explicit native
null for GitHub App authentication.

Before history, Forgejo binds the returned number and canonical URL and requires
nonempty base SHA and branch identities. Validate base/head as complete hex
object IDs (40-digit SHA-1 or 64-digit SHA-256) before history/check reads.
Require a valid retained update timestamp, inline counts and nonempty unique
history IDs. Validate review, issue/inline-comment and native `CommitStatus`
rows (`status` in rows, `state` in rollups); native nullable user pointers and
empty string fields are valid. Require stable published draft and mergeability
booleans through final observation.

`ForgeRest::get` returns `ForgeResponse` with native JSON `body` and optional
parsed `x-total-count` in `total_count`. Preserve the header even when migrating
bare-JSON adapters; reject malformed or duplicate metadata. Every history page
needs the same authoritative total and exact expected length, never inferred
counts or short-page fallback. Exactly 2,000 rows require an empty count-bound
sentinel page; reject larger declared totals before further requests.

`evidence` exchanges bounded byte-exact artifacts under declared owner roots.
Exclude symlinks, project checkouts and files over 8 MiB; record omitted/deferred
work separately. Validate scope and digests before applying to private mirrors
of authoritative paths. Receiver edits conflict and preserve bytes; only
acknowledged digests advance the journal.

`evidence::apply` locks before receiver validation or mutation.
`evidence::Mirror::acquire` pins a mode-0700 root and locks its inode exclusively
without waiting. Guard every local mutation and use `Mirror::apply` under that
lease. Its exclusive mutable borrow prevents concurrent exchanges; use a
caller-owned mutex to share the guard across threads. Legacy adapters lock the
same inode before edits, renames or deletions. Never replace the active root.
The lease serializes cooperating writers, not inode-CAS against bypasses.

Normalize overlapping roots. `Batch.verify` retains unchanged acknowledged
paths to catch receiver edits or deletions. Source `Batch.delete` removes only
acknowledged bytes and replays idempotently. Persist `Receipt.removed` and drop
exact path/digest bindings from `known`. File-to-directory transitions first
defer descendants and remove the acknowledged file, then send descendants only
after a durable receipt clears its identity; a conflicting file blocks them.
Directory-to-file transitions defer the replacement while deleting acknowledged
descendants with `Batch.prune` retirement roots. Drain oversized transitions
in bounded exchanges; partial drains name only outermost fully drained subtrees,
retaining structural cleanup authority until the final drain.

Retire only empty non-checkout directories. Foreign descendants preserve the
directory and withhold removal identities: keep `known` and retry that phase.
Persist `Receipt.pruned` with `Receipt.removed` before clearing identities and
sending the deferred replacement. Completed retirement replays resync surviving ancestors.
Receiver leaf-type changes (including sockets or oversized files) conflict per
path. Files, symlinks or checkouts blocking receiver ancestors conflict only
affected descendants for writes, unchanged verification and deletion; unrelated
work advances under the lease.

`evidence::Exchange` retains `known`, exact pending batch, receipt and receipt-bound
retry cursor. Conflicted paths take one exchange off, including sibling subtrees,
ordinary deletions and writes, so early conflicts cannot monopolize retries.
Reset the cursor from each complete receipt; retain conflicts for later turns.
Persist checkpoints before sending and atomically after `Exchange::acknowledge`.
Resend the exact pending batch on lost responses. Unbound, incomplete, foreign
or stale receipts fail without changing checkpoints. `Receipt.batch_sha256` binds
encoded bytes; a new OS-random `exchange_id` per batch survives retries and
prevents old receipts from certifying identical later payloads. Missing or
invalid imported nonces block preparation and acknowledgment without mutation.
Migrate from independently verified historical custody; never mint a nonce to
legitimize a historical receipt.

If an acknowledged path disappears after collection, keep its byte-exact snapshot
as the only operation for that path in this exchange; delete next time, avoiding a contradictory
upload/verification-and-delete retry. Reserve journal capacity for new identities
at collection; only acknowledged removals free space for the next exchange,
keeping valid conflicted receipts adoptable. Acknowledged paths with files or
ancestors newly excluded as symlinks or checkouts stay omitted even for narrow
allowlists, preserving receiver identities and bytes while unrelated work
advances. Stateless `collect` rejects budget deferrals; use checkpointed draining.
Bounded structural transitions keep conditional removal.

Application independently caps file mutations at 10,000, verification entries
at 20,000, omitted/deferred entries at 20,000 and payloads at 48 MiB. Count
compact JSON without buffering before acceptance or application, including
escaped paths. Allowlist roots must be nonempty scoped relative paths. Pinned
no-follow directory handles protect receiver reads, directory creation, staging,
rename and deletion, and source enumeration, reads and deletion discovery;
ancestor replacement cannot redirect collection outside the open authoritative
directory. Source traversal caps total directory entries at 20,000 and depth
at 64 components, including empty directories.

Fsync ancestor links before descent or writes, including existing links after
interrupted exchanges. Fsync failure blocks acceptance. Verification and
idempotent write/deletion replays resync ancestors and containing directories:
visible equality or absence cannot acknowledge a rename/unlink after failed fsync.

Duplicate report URLs across `prs` and `linkedReleasePRs` abort refresh without
partial progress or audits. Historical terminal coverage keeps the producer
fingerprint in `auditedDependencies`; changes invalidate completion until fresh
report delivery. Imported audits with producers require `dependencyVersion`,
the canonical digest of
`{"producers": packet.dependencies, "evidence": current_dependency_map}`.
Old feedback alone cannot cover a new dependency event.
