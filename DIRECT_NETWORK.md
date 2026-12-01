# Background direct-network protection

`nixosModules.direct-network` keeps enrolled background cgroups on current
physical/fleet routes under a desktop VPN default. It runs
`canix-toolbelt-direct-network` (feature `direct-network`). The Rust library
contains no fleet paths, credentials or inventory.

```nix
canix-toolbelt.networking.directNetwork = {
  enable = true;
  users.operator = {
    services.backend = "app-amc.slice";
    services.sync = "app.slice";
    slices = ["app-amc.slice" "agent-tools.slice"];
  };
  systemServices.backup = "system.slice";
  directInterfaces = ["wg-home"];
  dnsZones."vpn.example.test" = "10.123.0.1";
};
```

Use enabled units and explicit UIDs. Map `services` to existing resource parents.
The module preserves an enrolled dedicated slice or supplies a `*-direct.slice`
child automatically, keeping ancestor and unit-local limits. Persistent anchors
retain cgroup identity and
order startup after routing/DNS enrollment. Enroll independent transient workers'
dedicated slices, never `app.slice`, an entire UID or the user manager.
System-owned `systemSlices` preserves native builder boundaries in place.

## Routing and DNS contract

- nftables matches socket cgroups on every output packet, even from sockets
  opened before VPN connection. It uses reserved mark `0xca010000` and preserves
  other engines' explicit socket marks.
- Reserve priorities 49/50 and tables 51821/51822. Rule conflicts fail readiness
  without mutation. Adopt only exact retained guards: a matching
  priority/table/mark cannot excuse foreign source, interface, mark-mask or
  inverted selectors. Copy live main-table physical and enrolled fleet routes,
  excluding dummy, tunnel and container links. Fill the inactive table before
  switching rules, even across restarts and interrupted IPv4/IPv6 updates.
  Without direct defaults, unreachable routes prevent VPN fallback.
- Desktop apps reach connected physical/fleet destinations; Internet follows
  VPN routing and kill-switch policy. Source NAT normalizes new sockets'
  VPN/dummy addresses without disturbing conntrack mappings or connections.
- Only enrolled ordinary TCP/UDP DNS requests are redirected to dedicated
  dnsmasq at `127.0.0.54:5354` and `[::1]:5354`. Its own queries bypass redirection and stay
  direct, using current physical NetworkManager devices, explicit DNS servers
  and fleet DNS zones, with no hard-coded public fallback.
- NSS uses `files mymachines myhostname dns` because `resolve` delegates over
  AF_UNIX and loses caller routing identity. Desktop DNS keeps the host stub and
  VPN policy. Explicit D-Bus/Varlink systemd-resolved clients are out of scope;
  encrypted DNS keeps its endpoints and direct egress. NixOS nsncd/nscd keeps
  account/group proxying but leaves hostname lookups to callers:
  `NSNCD_IGNORE_HOSTS=true` for nsncd; disable the hosts database in glibc nscd's
  final configuration. This preserves the cgroup for glibc files/DNS lookups.

Gate desktop VPN launch with `canix-toolbelt-direct-network launch --systemctl
/absolute/systemctl --unit direct-network-<slice>.service -- /absolute/client`.
It starts selected user anchors and execs the client only after readiness passes.
Readiness retries socket creation and route/DNS setup for up to 15 seconds.
Inspect with `canix-toolbelt-direct-network ready`. The root daemon accepts fixed
readiness requests only from configured UIDs; no enrollment or commands.
Root-only `ready --routes-only` bootstraps independent DNS. Normal readiness
synchronously refreshes cgroup identities and authenticates the DNS unit's
MainPID, process/cgroup generation, host network namespace and four exact TCP/UDP
IPv4/IPv6 sockets. See [ownership and readiness](docs/direct-network.md) for table
ownership, untagged upgrades and reload dispatch. Stopping the unit or daemon
exit keeps kernel routing rules and protection intact: no fail-open window.

Activation may migrate/restart enrolled units once. VPN connect, server change,
tunnel loss, reconnect and disconnect do not restart them. Unlike VPN-only
transitions, a physical uplink/address change can invalidate Internet TCP sessions.

## Qualification

Native tests cover route selection, IPv6 gateways/source addresses and invalid
policy. In disposable rootless namespaces, `tests/direct_network_probe.py`
tests the production daemon: existing/new IPv4/IPv6 TCP, UDP DNS redirection,
kill-switch-shaped routes, retained protection and external IPv4/IPv6 listener handshakes
with strict reverse-path filtering and retained conntrack routing. Namespace DNS
lacks native unit custody: reject ordinary readiness and guarded launch, not root's
routes-only barrier. Use the project's approved environment:

```sh
cargo build --features cli,direct-network --bin canix-toolbelt-direct-network
unshare --user --map-root-user --net python3 tests/direct_network_probe.py \
  target/debug/canix-toolbelt-direct-network /path/to/approved/scratch
```

The `checks.x86_64-linux.direct-network-transitions` VM tests authenticated
admission and guarded launch with systemd user/system cgroups, same-UID desktop
apps, timers, transient workers, NSS DNS, a real full-tunnel WireGuard peer and
independent fleet WireGuard. It checks persistent connections, new requests,
listener replies and unchanged resource limits through connect, server change,
tunnel loss, reconnect and disconnect. The
[`b2ed9cc` push failure](docs/qualification.md#failed-packet-b2ed9cc-push-originals)
left an open intermittent IPv6 reply-path timeout after tunnel restoration.
These fixtures cannot qualify future VPN client firewalls. Live acceptance
requires the consuming fleet to qualify its pinned client and run a real
credentialed transition test.
