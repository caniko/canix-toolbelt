# Direct-network routing and readiness

`canix-toolbelt.networking.directNetwork` enrolls explicit background cgroups.
Desktop apps keep host VPN policy. Route, resolver and daemon transitions
preserve existing sockets and slice limits.

## Uplink selection

Ordinary Ethernet qualifies. Bridges and bonds need an eligible member; VLANs
need an eligible lower link. Bounded traversal excludes container-only bridges.
`directInterfaces` adds explicit uplinks, including fleet WireGuard and virtual
interfaces backing bridges or VLANs. Use iproute2's named `link` for same-namespace
VLAN parents; a foreign `link_index` may numerically collide with a local index
and cannot establish eligibility. Non-array snapshots
or more than 4096 interfaces fail reconciliation and readiness before route,
nftables or DNS changes.

Keep every eligible nexthop and its order/weights/onlink policy. Omit the
whole route if any hop is ineligible; never rewrite forwarding by dropping hops.
Accept kernel-derived reachability/offload flags such as `linkdown` without
replay, but preserve authored `onlink`. Route and hop flags share a vocabulary.

Once all hops qualify, reject the following before changing either routing
table, policy rules, firewall or DNS:

- Authored `pervasive`, unknown flags or malformed flag arrays; do not treat
  them as kernel status.
- Route or hop encapsulation, `to` (`as to` destination rewrite), cross-family
  `via`, or `flow` (traffic-control realms). Null or malformed `to` and `via`
  also fail.
- ECMP over 60 hops: no truncation or partial append. At eight arguments and
  28 netlink bytes per hop, the maximum leaves room for route attributes within
  iproute2's 512-argument batch array and 4096-byte netlink request. Even larger
  VPN/container-only or mixed groups remain omitted and don't block readiness.
- Route-level `metrics` (path MTU, advertised MSS, congestion-control options)
  on single-path or ECMP routes. Ordinary preference `metric` is supported.
- `expires`: copying a sampled lifetime could make routes permanent or extend
  expiration on every reconciliation.
- `ttl-propogate` (iproute2 JSON for `ttl-propagate`), even explicit `false`,
  null or malformed values: replay can't preserve authored TTL/hop-limit policy.
  Linux currently retains this for MPLS, not ordinary IPv4/IPv6 routes. Controlled
  snapshots test rejection; native IP-route fixtures do not establish TTL coverage.
- `tos`, `from` or `src` selectors: replay would widen the match. Preferred
  source `prefsrc` is not a selector and remains supported. IPv6's canonical
  `pref = "medium"` uses the kernel default; reject non-default or malformed
  preferences rather than changing uplink selection.
- `nhid`, even when compatibility output expands members: inline ECMP loses
  resilient bucket policy.
- Unknown or malformed scopes, or explicit ECMP scopes other than canonical
  global; never rewrite them to inferred universe. Emit canonical
  global/link/host scopes explicitly for single-path routes, including global
  omitted by iproute2 JSON (device-only IPv4 replay otherwise infers link).

`Route` serializes typed `RouteScope` by canonical name, so scope changes alone
invalidate installed snapshots. Supply it in Rust `Route` literals from 0.5.0.

The projection keeps destinations, eligible interfaces, gateways, preferred
sources, canonical scopes, ordinary metrics and full inline hop policy. The
target namespace owns route protocol and table identity. Omit lifetime countdowns
and cache/statistics; poll main-table presence each reconciliation.
NetworkManager IPv6 link-local DNS retains uplink scope: authored scope must match,
and identical addresses on different uplinks are distinct upstreams.

## Kernel ownership and upgrades

Reserve mark `0xca010000`, priorities 49/50, tables 51821/51822, UDP DNS conntrack
zone `0xca01` and route protocol 242 **within those tables**. Other owners must stay
out. Inspect each table in both families even without rules; untagged or
differently tagged routes block reconciliation before any flush. Flush only
protocol 242. First delete the observed owned IPv6 unreachable fallback from the
inactive table: iproute2 cannot flush that maximum-metric default even by type.
Use `add` for IPv4 and the fallback, non-replacing `append` for IPv6 to keep
same-prefix, same-metric siblings on distinct interfaces, including link-local.
Neither overwrites concurrent foreign inserts. Install the complete inactive
snapshot before moving live rules; conflicts observed after installation also
block the switch.

Assign the UDP DNS zone from the current socket before conntrack lookup.
Resolver replies qualify only at the enrolled listener's exact source endpoints
with the DNS response bit, even to client source port 53. Check replies before
exempting upstream queries, which stay outside the zone. This separates retained
direct DNS mappings from new desktop sockets reusing a tuple in either policy
order. Foreign nonzero socket marks
bypass interception. Only TCP restores output marks from conntrack for passive
handshakes; UDP enrolls from the current socket. The zone doesn't isolate all
other UDP masquerade mappings; no other raw-output owner may assign it.

Upgrades neither adopt nor delete older untagged routes. Inspect route/rule
origin and perform operator-authorized namespace-scoped cleanup before starting
this version. Never delete a foreign route just because no rule refers to its table.

## Resolver admission

Normal readiness authenticates `direct-network-dns.service`'s native MainPID,
start time, exact unified-cgroup membership, enrolled cgroup inode and host
network namespace. MainPID must own unique listener inodes for all four endpoints:

| Transport | Endpoint |
| --- | --- |
| TCP | `127.0.0.54:5354` |
| UDP | `127.0.0.54:5354` |
| TCP | `[::1]:5354` |
| UDP | `[::1]:5354` |

Deny wildcard binds, competing IPv4-mapped sockets, foreign or child-only
ownership, missing or duplicate listeners and changed identity. Two bracketed
observations compare required socket mappings, not upstream activity. The startup
barrier cannot prevent exit after acknowledgment. Stream tables to EOF to
detect competitors; retain only required listener identities. Reject malformed,
unreadable or over-4096-byte rows, with no aggregate limit on unrelated sockets.

Systemd runs dnsmasq as the dedicated static `direct-network-dns` user and group,
without capabilities on its unprivileged port. The module emits empty
`CapabilityBoundingSet=` explicitly; an empty Nix list would keep systemd defaults.
Admission resolves the trusted account at runtime: all four process UIDs must
equal its nonzero UID, all five capability sets
must be empty, and `NoNewPrivs` set. Missing, malformed or duplicate credentials
deny admission. Compare credentials in both bracketed checks and reload receipts;
the same UID cannot substitute for MainPID-owned listeners.

Only the routing daemon gets `CAP_SYS_PTRACE` and `CAP_DAC_READ_SEARCH` alongside
`CAP_NET_ADMIN`. Cross-UID MainPID FD-link and host namespace inspection requires
both inspection capabilities: ptrace and the resolver's `0500` FD directory
have separate checks. The resolver cannot read root-only host files, signal
unrelated root processes or write the root-owned `0755` runtime directory and
`0644` servers file. Set replacement permissions explicitly despite umask or
stale staging files. Reject unauthorized UIDs before reading even silent peers.

Invalidate the reload-dispatch receipt before writing the servers file. Retry
failed dispatches even if committed bytes match. Receipts bind exact bytes and
authenticated process/socket generation, so restarts cannot inherit them. HUP
confirms signal delivery, **not reload completion or upstream reachability**.
The hosted VM separately checks effective DNS answers and persistent connections
through transitions.

Root-prefixed pre-start `ready --routes-only` bootstraps DNS after route and
cgroup reconciliation, before the unprivileged payload. Normal readiness needs
authenticated listeners and a current reload-dispatch receipt. Anchors want and
order after DNS but admit through the precheck; resolver transitions leave
running workloads intact.

Every configured system and Home Manager service checks normal readiness on
every start, after the last empty `ExecStartPre` reset and before remaining
pre-start hooks. Resets clear earlier hooks, not admission; even active anchors
cannot admit while DNS is down. System-manager prechecks give only the readiness
client a `+` prefix, requiring no extra service UID authorization. Admission
runs after submodule merges to preserve final command transformations
such as writer-custody guards. Importing both modules neither enables them nor
creates conflicting `serviceConfig.apply` declarations.

`RootDirectory` and `RootImage` retain inline admission. Denial is an execution
failure under existing `Restart`, `StartLimitIntervalSec` and `StartLimitBurst`
policy: systemd recovers when DNS returns if retries remain, and handles
exhaustion normally. There is no separate retry loop or host-side dependency
gate. Existing pre/start/post commands keep their root policy, credentials and limits.

A systemd drop-in for system and Home Manager units appends read-only binds for
individual readiness closure paths and host `/run/direct-network`. It keeps
authored binds and `RootDirectoryStartOnly` unchanged without exposing the whole
Nix store. Enumerate the closure at build time without import-from-derivation.
Bind the directory, not the socket inode, so new prechecks see recreated sockets.

**Prepare immutable roots** when control commands use them: create the correct
file/directory destination for `/run/direct-network` and every readiness closure
store path at image construction; rebuild destinations when that closure changes.
Unprepared read-only images are unsupported: absent mount points can fail namespace
setup before admission or authored hooks. Systemd may create them in writable roots;
the module does not modify images.

With explicit `RootDirectoryStartOnly = true` (`"yes"` in Home Manager), readiness
and other control commands run on the host while `ExecStart` uses the image.
The module omits readiness binds; no image changes are needed. Select this only
if authored pre/post/reload/stop hooks should use host paths; it is never implicit
or a fallback. Rooted user-manager units still need unprivileged user namespaces for
`RootDirectory` or authorized systemd mountfsd mounting for `RootImage`; readiness
binds change no kernel, authorization or service namespace policy.
