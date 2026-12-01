# Shared execution protocol

`execution_protocol` defines the provider-free boundary for a supervised engine
bridge. Cargo ships the schema and Rust and TypeScript types; the runtime
custodian owns authorization, process/credential custody and qualification of
advertised guarantees.

## Wire contract

`runtime/execution/protocol.json` defines versions, fields, string constraints,
counter representation and frame size. Generate and check both type inventories:

```sh
python3 scripts/generate-execution-protocol.py
python3 scripts/generate-execution-protocol.py --check
```

TypeScript recursively freezes generated schema metadata at initialization to
bind exports and validation to one digest. Encoding and negotiation reject
sparse arrays or inherited elements and use `structuredClone` before
validation, serialization or discovery checks. Accessors run during capture;
checks read detached data. Proxies, throwing accessors and other uncloneable
inputs give redacted `invalid-frame` errors. Negotiation captures and validates
required capabilities before either message, so message accessors cannot change
requirements. The array must be dense and contain only known capabilities;
duplicates have the Rust API's set semantics.

`decode` accepts one compact UTF-8 JSON document with recursively sorted object
keys and canonical escapes. It rejects duplicate keys, unknown fields, alternate
encodings, invalid UTF-8, unpaired surrogates and incompatible versions. Numeric
literals must be unsigned 32-bit integers: fractions, exponents, negatives and
larger literals fail before version negotiation. `encode` validates and emits the
same representation. Transport delimiters do not count toward the 65,536-byte
limit; future transports must bound reads before decoding. Callers set queue,
deadline, outstanding-request, captured-output and deployment-resource limits.

Opaque identifiers preserve UTF-8 bytes, exclude Unicode controls and have a
256-byte limit. SHA-256 uses 64 lowercase hexadecimal characters; engine revisions
use all 40 Git characters. Generations and execution counters use canonical decimal
**strings** in the unsigned 64-bit range to preserve JavaScript precision.
Generations start at one. Identifiers and digests grant no authority.

`describe` binds the expected engine revision and executable, bridge, exact schema,
configuration and scoped credential-reference digests, never secret bytes.
`negotiate` checks correlation, full implementation equality, the library's
actual schema digest, the requested profile, required extra capabilities and
mandatory authenticated-IPC/durable-intent/zero-effect-reopen/
descendant-cleanup guarantees. Executable, configuration or credential-reference
changes invalidate the match.

Negotiation checks the custodian's discovery evidence; advertising support does
not prove it. macOS untrusted-review remains unsupported even if advertised.
Managed profiles keep their application-specific local-host trust boundary.

Messages carry identities, observations, retained-output receipts and redacted
failures, not mutating engine operations. Callers establish application completion
and validate retained bytes. An `unknown` observation, event gap, idle engine or
process exit neither proves completion nor authorizes another effect.

## Conformance

Rust and TypeScript exercise `tests/execution-protocol-fixtures.json`, including
maximum counters, Unicode identities, duplicate keys, malformed messages and
unavailable guarantees:

```sh
cargo test --locked --no-default-features --test execution_protocol
node --test runtime/execution/protocol.test.ts
```

Use Node 24 or a compatible TypeScript runner; format with `treefmt`. Tests
invoke no provider and read no sessions, secrets, journals or daemon state.
Lifecycle, authenticated IPC, the exact generated OpenCode V2 client and
interrupted-state zero-effect reopening need separate implementation and qualification.
