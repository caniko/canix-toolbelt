//! Direct routing for explicitly enrolled cgroups while a host VPN owns the default route.
//!
//! Packet classification covers existing sockets. Persistent slice anchors and a
//! readiness socket order enrollment before service execution. A separate DNS
//! listener keeps background queries independent of the desktop's resolver.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;
use std::fs;
use std::io::{self, Read, Write};
use std::net::IpAddr;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Component, Path};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

/// Fallible direct-network operations with underlying I/O diagnostics.
pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;
/// Reserved packet mark; never matches a whole UID or a desktop application slice.
pub const MARK: u32 = 0xca01_0000;
const TABLES: [u32; 2] = [51821, 51822];
// This daemon's explicit route namespace, including its unreachable fallback.
// Untagged routes from older versions are never silently adopted.
const ROUTE_PROTOCOL: u32 = 242;
const LOCAL_PRIORITY: u32 = 49;
const DIRECT_PRIORITY: u32 = 50;
const NFT_TABLE: &str = "toolbelt_direct_network";
// Separate redirected UDP DNS tuples from the desktop stub's retained flows.
const DNS_ZONE: u16 = 0xca01;

mod dns;

/// Root-owned policy. Executables and destinations are explicit, never supplied by clients.
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Policy {
    /// Readiness socket in a root-owned runtime directory.
    pub socket: String,
    /// dnsmasq's separately reloadable servers file.
    pub servers_file: String,
    /// Absolute iproute2 executable.
    pub ip: String,
    /// Absolute nft executable.
    pub nft: String,
    /// Absolute `NetworkManager` CLI executable.
    pub nmcli: String,
    /// Absolute systemctl executable.
    pub systemctl: String,
    /// Relative paths beneath the unified cgroup mount; children inherit enrollment.
    pub cgroup_paths: Vec<String>,
    /// Resolver cgroup whose upstream DNS must be routed directly without DNAT recursion.
    #[serde(default)]
    pub dns_cgroup: Option<String>,
    /// UIDs permitted to request readiness (this does not exempt their traffic).
    pub allowed_users: Vec<u32>,
    /// Additional direct interfaces, such as a fleet `WireGuard` interface.
    pub direct_interfaces: Vec<String>,
    /// Explicit public DNS servers, in addition to current uplink DNS.
    pub dns_servers: Vec<String>,
    /// Domain-specific direct DNS servers, independent of the desktop DNS configuration.
    pub dns_zones: BTreeMap<String, String>,
    /// Discover DNS from physical `NetworkManager` uplinks.
    pub network_manager_dns: bool,
}

fn invalid(message: impl Into<String>) -> Box<dyn std::error::Error + Send + Sync> {
    io::Error::new(io::ErrorKind::InvalidInput, message.into()).into()
}

fn token(value: &str) -> bool {
    !value.is_empty()
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"_.-/:@".contains(&b))
}

impl Policy {
    /// Validate paths and all tokens that will enter kernel command languages.
    pub fn validate(&self) -> Result<()> {
        for path in [
            &self.socket,
            &self.servers_file,
            &self.ip,
            &self.nft,
            &self.nmcli,
            &self.systemctl,
        ] {
            if !Path::new(path).is_absolute() || path.contains('\n') {
                return Err(invalid("direct-network policy requires absolute paths"));
            }
        }
        if self.cgroup_paths.is_empty() {
            return Err(invalid("direct-network requires explicit cgroups"));
        }
        for path in self.cgroup_paths.iter().chain(self.dns_cgroup.iter()) {
            if !token(path)
                || path
                    .split('/')
                    .any(|segment| segment.is_empty() || segment == "." || segment == "..")
                || Path::new(path)
                    .components()
                    .any(|c| !matches!(c, Component::Normal(_)))
            {
                return Err(invalid("invalid relative cgroup path"));
            }
        }
        for device in &self.direct_interfaces {
            if !token(device) || device.contains('/') || device.len() > 15 {
                return Err(invalid("invalid direct interface"));
            }
        }
        for server in self.dns_servers.iter().chain(self.dns_zones.values()) {
            server
                .parse::<IpAddr>()
                .map_err(|_| invalid("DNS servers must be literal IP addresses"))?;
        }
        for zone in self.dns_zones.keys() {
            if zone.is_empty()
                || !zone
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b".-".contains(&b))
            {
                return Err(invalid("invalid DNS zone"));
            }
        }
        Ok(())
    }
}

/// A safe, replayable main-table route on a direct interface.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct Route {
    /// CIDR or `default`.
    pub destination: String,
    /// Interface for a single-path route; empty when `nexthops` is nonempty.
    pub device: String,
    /// Gateway, including scoped IPv6 link-local gateways via `device`.
    pub gateway: Option<String>,
    /// Preferred source address.
    pub source: Option<String>,
    /// Route metric.
    pub metric: u64,
    /// Canonical scope, including global scope omitted by iproute2's printer.
    pub scope: RouteScope,
    /// Connected routes are also kept reachable from desktop applications.
    pub local: bool,
    /// Gateways explicitly declared on-link by the producer.
    pub onlink: bool,
    /// Complete multipath route. Mixed eligible/ineligible routes are omitted
    /// rather than rewriting the producer's forwarding policy.
    pub nexthops: Vec<NextHop>,
}

/// Canonical route scopes supported by the direct-table projection.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum RouteScope {
    /// Universe scope; the canonical default in a route-table snapshot.
    Global,
    /// Link-local scope, including ordinary IPv4 connected routes.
    Link,
    /// Host-local scope.
    Host,
}

impl RouteScope {
    fn as_str(self) -> &'static str {
        match self {
            Self::Global => "global",
            Self::Link => "link",
            Self::Host => "host",
        }
    }
}

/// One validated, weighted direct-route nexthop.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct NextHop {
    /// Eligible interface.
    pub device: String,
    /// Gateway, scoped by the interface for IPv6 link-local addresses.
    pub gateway: Option<String>,
    /// Kernel multipath weight, in the range 1 through 256.
    pub weight: u64,
    /// Producer explicitly declares the gateway on-link.
    pub onlink: bool,
}

fn direct_devices(policy: &Policy, links: &Value) -> Result<BTreeSet<String>> {
    let links = links
        .as_array()
        .filter(|links| links.len() <= 4096)
        .ok_or_else(|| invalid("invalid or oversized link snapshot"))?;
    let mut devices = links
        .iter()
        .filter_map(|link| {
            let name = link["ifname"].as_str()?;
            let kind = link["linkinfo"]["info_kind"].as_str();
            let physical = link["link_type"] == "ether" && kind.is_none();
            (token(name) && (physical || policy.direct_interfaces.iter().any(|d| d == name)))
                .then(|| name.to_owned())
        })
        .collect::<BTreeSet<_>>();
    // Bridge/bond membership and VLAN lower-link evidence must lead to an
    // eligible uplink. Bounded traversal omits container-only graphs and cycles.
    for _ in 0..64 {
        let previous = devices.len();
        for link in links {
            let Some(name) = link["ifname"].as_str().filter(|name| token(name)) else {
                continue;
            };
            let backed = match link["linkinfo"]["info_kind"].as_str() {
                Some("bridge" | "bond") => links.iter().any(|member| {
                    member["ifname"]
                        .as_str()
                        .is_some_and(|name| devices.contains(name))
                        && (member["master"].as_str() == Some(name)
                            || (link["ifindex"].as_u64().is_some()
                                && member["master"].as_u64() == link["ifindex"].as_u64()))
                }),
                // iproute2 names a same-namespace VLAN parent in `link`.
                // `link_index` identifies a foreign-namespace parent and must
                // not be matched against a coincident local interface index.
                Some("vlan") => link["link"]
                    .as_str()
                    .is_some_and(|lower| devices.contains(lower)),
                _ => false,
            };
            if backed {
                devices.insert(name.to_owned());
            }
        }
        if previous == devices.len() {
            break;
        }
    }
    Ok(devices)
}

fn supported_route_flags(flags: &Value) -> bool {
    flags.as_array().is_some_and(|flags| {
        flags.iter().all(|flag| {
            matches!(
                flag.as_str(),
                Some(
                    "onlink"
                        | "dead"
                        | "linkdown"
                        | "unresolved"
                        | "offload"
                        | "trap"
                        | "notify"
                        | "rt_offload"
                        | "rt_trap"
                        | "rt_offload_failed"
                )
            )
        })
    })
}

/// Select direct routes, rejecting VPN/dummy/container interfaces and malformed data.
pub fn select_routes(policy: &Policy, links: &Value, routes: &Value) -> Result<Vec<Route>> {
    let devices = direct_devices(policy, links)?;
    let mut selected = Vec::new();
    for route in routes
        .as_array()
        .ok_or_else(|| invalid("ip route did not return an array"))?
    {
        if route["type"].as_str().is_some_and(|kind| kind != "unicast") {
            continue;
        }
        let nexthops = if let Some(hops) = route.get("nexthops") {
            let hops = hops
                .as_array()
                .filter(|hops| !hops.is_empty())
                .ok_or_else(|| invalid("invalid multipath nexthops"))?;
            if hops.iter().any(|hop| {
                !hop["dev"]
                    .as_str()
                    .is_some_and(|name| devices.contains(name))
            }) {
                continue;
            }
            // Only eligible routes will be replayed. ip -batch allows 511
            // arguments; a maximal supported hop takes eight arguments and
            // 28 netlink bytes (IPv6 gateway). Sixty leaves room for route
            // attributes under that limit and the 4096-byte netlink request.
            // Never truncate a larger direct group or partially replay it.
            if hops.len() > 60 {
                return Err(invalid("invalid multipath nexthops (replay limit: 60)"));
            }
            if route.get("dev").is_some() || route.get("gateway").is_some() {
                return Err(invalid("ambiguous multipath route"));
            }
            hops.iter()
                .map(|hop| {
                    if hop.get("to").is_some() {
                        return Err(invalid("unsupported multipath destination rewrite"));
                    }
                    if hop.get("flow").is_some() {
                        return Err(invalid("unsupported multipath realms"));
                    }
                    if hop.get("via").is_some() {
                        return Err(invalid("unsupported cross-family multipath gateway"));
                    }
                    if hop.get("encap").is_some() {
                        return Err(invalid("unsupported multipath encapsulation"));
                    }
                    let gateway = hop["gateway"].as_str();
                    let weight = hop
                        .get("weight")
                        .map_or(Some(1), Value::as_u64)
                        .filter(|weight| (1..=256).contains(weight))
                        .ok_or_else(|| invalid("invalid multipath weight"))?;
                    if gateway.is_some_and(|ip| ip.parse::<IpAddr>().is_err()) {
                        return Err(invalid("invalid multipath gateway"));
                    }
                    if hop
                        .get("flags")
                        .is_some_and(|flags| !supported_route_flags(flags))
                    {
                        return Err(invalid("unsupported multipath flags"));
                    }
                    // iproute2 print_rt_flags includes kernel-derived status.
                    // Replay only authored onlink; the kernel determines live
                    // reachability/offload from the actual destination devices.
                    Ok(NextHop {
                        device: hop["dev"]
                            .as_str()
                            .ok_or_else(|| invalid("missing multipath interface"))?
                            .to_owned(),
                        gateway: gateway.map(str::to_owned),
                        weight,
                        onlink: hop["flags"]
                            .as_array()
                            .is_some_and(|flags| flags.iter().any(|f| f == "onlink")),
                    })
                })
                .collect::<Result<Vec<_>>>()?
        } else {
            Vec::new()
        };
        let device = if nexthops.is_empty() {
            let Some(device) = route["dev"].as_str().filter(|d| devices.contains(*d)) else {
                continue;
            };
            device
        } else {
            ""
        };
        if route.get("to").is_some() {
            return Err(invalid("unsupported direct route destination rewrite"));
        }
        // Authored pervasive cannot be discarded like kernel-derived status.
        // Apply the same supported flag vocabulary at both projection levels.
        if route
            .get("flags")
            .is_some_and(|flags| !supported_route_flags(flags))
        {
            return Err(invalid("unsupported direct route flags"));
        }
        if route.get("encap").is_some() {
            return Err(invalid("unsupported direct route encapsulation"));
        }
        if route.get("via").is_some() {
            return Err(invalid("unsupported cross-family direct route gateway"));
        }
        if route.get("metrics").is_some() {
            return Err(invalid("unsupported direct route metrics"));
        }
        // Replaying a sampled remaining lifetime would either drop expiration
        // or extend it on every reconciliation. Reject before any route effects.
        if route.get("expires").is_some() {
            return Err(invalid("unsupported direct route lifetime"));
        }
        // iproute2 spells RTA_TTL_PROPAGATE this way in JSON, even when false.
        if route.get("ttl-propogate").is_some() {
            return Err(invalid("unsupported direct route TTL propagation"));
        }
        if route.get("flow").is_some() {
            return Err(invalid("unsupported direct route realms"));
        }
        if route.get("tos").is_some() {
            return Err(invalid("unsupported direct route TOS selector"));
        }
        if route.get("from").is_some() || route.get("src").is_some() {
            return Err(invalid("unsupported direct route source selector"));
        }
        // Compatibility output can expand a referenced resilient group into
        // ordinary-looking hops. Their members/weights do not encode its
        // bucket-based policy, so never rewrite the group as inline ECMP.
        if route.get("nhid").is_some() {
            return Err(invalid("unsupported direct route referenced nexthop"));
        }
        // iproute2 omits canonical universe scope in ordinary JSON output.
        // Replaying a device-only IPv4 route without an explicit scope would
        // instead infer link scope. Retain scope in both the snapshot and batch.
        let scope = match route.get("scope") {
            None => RouteScope::Global,
            Some(value) => match value.as_str() {
                Some("global") => RouteScope::Global,
                Some("link") => RouteScope::Link,
                Some("host") => RouteScope::Host,
                _ => return Err(invalid("unsupported direct route scope")),
            },
        };
        if !nexthops.is_empty() && scope != RouteScope::Global {
            return Err(invalid("unsupported direct route multipath scope"));
        }
        // iproute2 emits the canonical medium default on ordinary IPv6
        // routes. Replaying that default preserves preference; accepting a
        // high/low or malformed value would silently change uplink selection.
        if route.get("pref").is_some_and(|pref| pref != "medium") {
            return Err(invalid("unsupported direct route preference"));
        }
        let destination = route["dst"].as_str().unwrap_or("default");
        let gateway = route["gateway"].as_str();
        let source = route["prefsrc"].as_str();
        if !token(destination)
            || gateway
                .into_iter()
                .chain(source)
                .any(|ip| ip.parse::<IpAddr>().is_err())
        {
            return Err(invalid("invalid address in direct route snapshot"));
        }
        selected.push(Route {
            destination: destination.to_owned(),
            device: device.to_owned(),
            gateway: gateway.map(str::to_owned),
            source: source.map(str::to_owned),
            metric: route["metric"].as_u64().unwrap_or(0),
            scope,
            local: destination != "default"
                && gateway.is_none()
                && nexthops.iter().all(|hop| hop.gateway.is_none()),
            onlink: route["flags"]
                .as_array()
                .is_some_and(|flags| flags.iter().any(|f| f == "onlink")),
            nexthops,
        });
    }
    // Populate connected routes before gateway routes. Sorting is stable for
    // equal preferences, retaining the producer's route ordering.
    selected.sort_by_key(|route| {
        route.gateway.is_some() || route.nexthops.iter().any(|hop| hop.gateway.is_some())
    });
    Ok(selected)
}

fn output(program: &str, args: &[String], input: Option<&str>) -> Result<String> {
    let mut child = Command::new(program)
        .args(args)
        .stdin(if input.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    if let Some(data) = input {
        child
            .stdin
            .take()
            .ok_or_else(|| invalid("missing command stdin"))?
            .write_all(data.as_bytes())?;
    }
    let result = child.wait_with_output()?;
    if !result.status.success() {
        return Err(invalid(format!(
            "{} {:?}: {}",
            program,
            args,
            String::from_utf8_lossy(&result.stderr).trim()
        )));
    }
    Ok(String::from_utf8(result.stdout)?)
}

fn args(values: &[&str]) -> Vec<String> {
    values.iter().map(|v| (*v).to_owned()).collect()
}

fn json(program: &str, values: &[&str]) -> Result<Value> {
    Ok(serde_json::from_str(&output(
        program,
        &args(values),
        None,
    )?)?)
}

fn active_cgroups(policy: &Policy) -> BTreeMap<String, u64> {
    policy
        .cgroup_paths
        .iter()
        .chain(policy.dns_cgroup.iter())
        .filter_map(|path| {
            fs::metadata(Path::new("/sys/fs/cgroup").join(path))
                .ok()
                .filter(fs::Metadata::is_dir)
                .map(|metadata| (path.clone(), metadata.ino()))
        })
        .collect()
}

fn nft_rules(
    policy: &Policy,
    paths: &[String],
    devices: &BTreeSet<String>,
    exists: bool,
) -> String {
    let mut text = String::new();
    if exists {
        writeln!(text, "delete table inet {NFT_TABLE}").unwrap();
    }
    let dns_path = policy
        .dns_cgroup
        .as_ref()
        .filter(|path| paths.contains(path));
    writeln!(text, "table inet {NFT_TABLE} {{\n chain dns_zone {{\n type filter hook output priority raw; policy accept;").unwrap();
    // UDP conntrack belongs to a tuple, not a socket/cgroup. Classify DNS from
    // the current socket before lookup so a new desktop socket cannot inherit
    // a closed enrolled socket's DNAT mapping, or suppress later interception.
    if let Some(path) = dns_path {
        let level = path.split('/').count();
        // A reply to a client bound to port 53 is not an upstream query. The
        // DNS QR bit distinguishes listener responses even when both ports
        // overlap an upstream socket; check it before the upstream exemption.
        for address in ["ip saddr 127.0.0.54", "ip6 saddr ::1"] {
            writeln!(text, "meta mark {{ 0, {MARK} }} {address} udp sport 5354 @th,80,8 & 0x80 == 0x80 socket cgroupv2 level {level} \"{path}\" ct zone set {DNS_ZONE} return").unwrap();
        }
        writeln!(
            text,
            "udp dport 53 socket cgroupv2 level {level} \"{path}\" return"
        )
        .unwrap();
    } else if policy.dns_cgroup.is_none() {
        // Packet-rule compatibility only: native readiness still rejects a
        // missing resolver identity. This reply socket must carry SO_MARK.
        for address in ["ip saddr 127.0.0.54", "ip6 saddr ::1"] {
            writeln!(
                text,
                "meta mark {MARK} {address} udp sport 5354 ct zone set {DNS_ZONE}"
            )
            .unwrap();
        }
    }
    writeln!(text, "meta mark {MARK} udp dport 53 ct zone set {DNS_ZONE}").unwrap();
    for path in paths {
        let level = path.split('/').count();
        writeln!(text, "meta mark 0 udp dport 53 socket cgroupv2 level {level} \"{path}\" ct zone set {DNS_ZONE}").unwrap();
    }
    text.push_str(" }\n chain output {\n type route hook output priority mangle; policy accept;\n");
    // Passive TCP handshakes may be emitted from request sockets without the
    // listener's cgroup metadata. Restore the enrolled incoming flow's mark.
    writeln!(
        text,
        "meta l4proto tcp meta mark 0 ct mark {MARK} meta mark set {MARK}"
    )
    .unwrap();
    for path in paths {
        let level = path.split('/').count();
        // Respect explicitly marked sockets used by other VPN/proxy engines.
        writeln!(
            text,
            "meta mark 0 socket cgroupv2 level {level} \"{path}\" meta mark set {MARK}"
        )
        .unwrap();
    }
    writeln!(text, "meta mark {MARK} ct mark set {MARK}\n }}\n chain incoming {{\n type filter hook prerouting priority mangle; policy accept;\n meta mark 0 ct mark {MARK} meta mark set {MARK}").unwrap();
    for path in paths {
        let level = path.split('/').count();
        writeln!(
            text,
            "meta mark 0 socket cgroupv2 level {level} \"{path}\" counter meta mark set {MARK}"
        )
        .unwrap();
    }
    writeln!(text, "meta mark {MARK} ct mark set {MARK}\n }}\n chain dns {{\n type nat hook output priority dstnat; policy accept;").unwrap();
    if let Some(path) = dns_path {
        writeln!(
            text,
            "socket cgroupv2 level {} \"{path}\" return",
            path.split('/').count()
        )
        .unwrap();
    }
    writeln!(text, "meta mark {MARK} meta l4proto {{ tcp, udp }} th dport 53 dnat ip to 127.0.0.54:5354\n meta mark {MARK} meta l4proto {{ tcp, udp }} th dport 53 dnat ip6 to [::1]:5354\n }}\n chain source {{\n type nat hook postrouting priority srcnat; policy accept;").unwrap();
    for device in devices {
        // A new socket may initially choose the VPN/dummy address. Preserve
        // established conntrack mappings; normalize new direct flows only.
        writeln!(text, "meta mark {MARK} oifname \"{device}\" masquerade").unwrap();
    }
    text.push_str("}\n}\n");
    text
}

fn route_batch(routes: &[Route], table: u32, family: &str) -> String {
    let mut text = format!("route flush table {table} proto {ROUTE_PROTOCOL}\n");
    // IPv6 stores same-prefix/metric routes on different interfaces as siblings
    // (including every interface's fe80::/64). Exclusive add rejects the second
    // sibling; append adds it without replacing existing routes. Reservations
    // remain checked before the owned-only flush and after this batch.
    let operation = if family == "-6" { "append" } else { "add" };
    for route in routes {
        write!(
            text,
            "route {operation} table {table} {} proto {ROUTE_PROTOCOL}",
            route.destination
        )
        .unwrap();
        if let Some(gateway) = &route.gateway {
            write!(text, " via {gateway}").unwrap();
        }
        if let Some(source) = &route.source {
            write!(text, " src {source}").unwrap();
        }
        write!(
            text,
            " scope {} metric {}",
            route.scope.as_str(),
            route.metric
        )
        .unwrap();
        if route.nexthops.is_empty() {
            write!(text, " dev {}", route.device).unwrap();
            if route.onlink {
                text.push_str(" onlink");
            }
        } else {
            for hop in &route.nexthops {
                text.push_str(" nexthop");
                if let Some(gateway) = &hop.gateway {
                    write!(text, " via {gateway}").unwrap();
                }
                write!(text, " dev {} weight {}", hop.device, hop.weight).unwrap();
                if hop.onlink {
                    text.push_str(" onlink");
                }
            }
        }
        text.push('\n');
    }
    // Never fall through to the VPN when the direct uplink has no route.
    writeln!(
        text,
        "route add unreachable default table {table} proto {ROUTE_PROTOCOL} metric {}",
        u32::MAX
    )
    .unwrap();
    text
}

fn family_rules(policy: &Policy, family: &str) -> Result<Value> {
    json(&policy.ip, &[family, "-j", "rule", "show"])
}

fn own_rule(rule: &Value) -> bool {
    let Some(fields) = rule.as_object() else {
        return false;
    };
    if !TABLES
        .iter()
        .any(|t| rule_table(rule) == Some(u64::from(*t)))
        || rule["src"] != "all"
    {
        return false;
    }
    // Only adopt the exact rules this daemon installs. Extra selectors (a
    // source, interface, mark mask, inversion, etc.) belong to another owner,
    // even when the priority, table and mark happen to match ours.
    let allowed = if rule["priority"] == LOCAL_PRIORITY {
        let Some(destination) = rule["dst"]
            .as_str()
            .and_then(|dst| dst.parse::<IpAddr>().ok())
        else {
            return false;
        };
        if rule.get("dstlen").is_some_and(|prefix| {
            !prefix.as_u64().is_some_and(|length| {
                length > 0 && length <= if destination.is_ipv4() { 32 } else { 128 }
            })
        }) {
            return false;
        }
        &["priority", "src", "dst", "dstlen", "table"][..]
    } else if rule["priority"] == DIRECT_PRIORITY && rule["fwmark"] == format!("0x{MARK:x}") {
        &["priority", "src", "fwmark", "table"][..]
    } else {
        return false;
    };
    fields.keys().all(|key| allowed.contains(&key.as_str()))
}

fn rule_table(rule: &Value) -> Option<u64> {
    rule["table"]
        .as_u64()
        .or_else(|| rule["table"].as_str()?.parse().ok())
}

fn delete_rule(policy: &Policy, family: &str, rule: &Value) -> Result<()> {
    let mut command = args(&[family, "rule", "del", "priority"]);
    command.push(rule["priority"].to_string());
    if rule["priority"] == DIRECT_PRIORITY {
        command.extend(args(&["fwmark", &MARK.to_string()]));
    } else {
        let destination = rule["dst"]
            .as_str()
            .ok_or_else(|| invalid("local direct rule lacks destination"))?;
        // iproute2's rule JSON separates the destination and its prefix length.
        // Passing just `dst` silently asks to delete a /32 or /128 instead.
        let destination = if let Some(prefix) = rule["dstlen"].as_u64() {
            format!("{destination}/{prefix}")
        } else {
            destination.to_owned()
        };
        command.extend(args(&["to", &destination]));
    }
    let table = rule_table(rule).ok_or_else(|| invalid("invalid direct route table"))?;
    command.extend(args(&["lookup", &table.to_string()]));
    output(&policy.ip, &command, None)?;
    Ok(())
}

fn check_reservations(policy: &Policy) -> Result<()> {
    for family in ["-4", "-6"] {
        for rule in family_rules(policy, family)?
            .as_array()
            .into_iter()
            .flatten()
        {
            let reserved_table =
                rule_table(rule).is_some_and(|table| TABLES.iter().any(|t| u64::from(*t) == table));
            if (rule["priority"] == LOCAL_PRIORITY
                || rule["priority"] == DIRECT_PRIORITY
                || reserved_table)
                && !own_rule(rule)
            {
                return Err(invalid(
                    "direct-network routing priorities 49/50 or tables 51821/51822 conflict with an existing owner",
                ));
            }
        }
        let routes = json(
            &policy.ip,
            &[family, "-N", "-j", "route", "show", "table", "all"],
        )?;
        for route in routes
            .as_array()
            .ok_or_else(|| invalid("ip route did not return an array"))?
        {
            let table = numeric_id(&route["table"]);
            if TABLES.iter().any(|t| table == Some(u64::from(*t)))
                && numeric_id(&route["protocol"]) != Some(u64::from(ROUTE_PROTOCOL))
            {
                return Err(invalid(format!(
                    "reserved direct-network table contains an unowned route: {route}"
                )));
            }
        }
    }
    Ok(())
}

fn numeric_id(value: &Value) -> Option<u64> {
    value.as_u64().or_else(|| value.as_str()?.parse().ok())
}

fn remove_retained_fallback(policy: &Policy, family: &str, table: u32) -> Result<()> {
    if family != "-6" {
        return Ok(());
    }
    // iproute2 refuses to flush IPv6 unreachable defaults at the maximum
    // metric, even with an explicit type selector. Delete only an observed
    // owned fallback from the inactive table before its next exclusive add.
    let routes = json(
        &policy.ip,
        &[family, "-N", "-j", "route", "show", "table", "all"],
    )?;
    if routes
        .as_array()
        .ok_or_else(|| invalid("ip route did not return an array"))?
        .iter()
        .any(|route| {
            numeric_id(&route["table"]) == Some(u64::from(table))
                && numeric_id(&route["protocol"]) == Some(u64::from(ROUTE_PROTOCOL))
                && numeric_id(&route["type"]) == Some(7)
                && route["dst"] == "default"
                && route["metric"] == u32::MAX
        })
    {
        output(
            &policy.ip,
            &args(&[
                family,
                "route",
                "del",
                "unreachable",
                "default",
                "table",
                &table.to_string(),
                "proto",
                &ROUTE_PROTOCOL.to_string(),
                "metric",
                &u32::MAX.to_string(),
            ]),
            None,
        )?;
    }
    Ok(())
}

fn switch_routes(policy: &Policy, family: &str, routes: &[Route]) -> Result<()> {
    check_reservations(policy)?;
    let initial = family_rules(policy, family)?;
    let active = initial
        .as_array()
        .into_iter()
        .flatten()
        .find(|rule| rule["priority"] == DIRECT_PRIORITY && own_rule(rule))
        .and_then(rule_table);
    let table = if active == Some(u64::from(TABLES[0])) {
        TABLES[1]
    } else {
        TABLES[0]
    };
    // Recover an interrupted switch without ever flushing the table used by
    // the first live direct rule. This also handles a daemon restart safely.
    for rule in initial
        .as_array()
        .into_iter()
        .flatten()
        .filter(|rule| own_rule(rule) && rule_table(rule) == Some(u64::from(table)))
    {
        delete_rule(policy, family, rule)?;
    }
    check_reservations(policy)?;
    remove_retained_fallback(policy, family, table)?;
    let batch = route_batch(routes, table, family);
    output(&policy.ip, &args(&[family, "-batch", "-"]), Some(&batch)).map_err(|error| {
        invalid(format!(
            "{error}\ndirect-network {family} route batch:\n{batch}"
        ))
    })?;
    check_reservations(policy)?;
    let current = family_rules(policy, family)?;
    // New rules are installed while the previous complete table remains live.
    output(
        &policy.ip,
        &args(&[
            family,
            "rule",
            "add",
            "priority",
            &DIRECT_PRIORITY.to_string(),
            "fwmark",
            &MARK.to_string(),
            "lookup",
            &table.to_string(),
        ]),
        None,
    )?;
    let local: BTreeSet<_> = routes
        .iter()
        .filter(|r| r.local)
        .map(|r| r.destination.as_str())
        .collect();
    for destination in local {
        output(
            &policy.ip,
            &args(&[
                family,
                "rule",
                "add",
                "priority",
                &LOCAL_PRIORITY.to_string(),
                "to",
                destination,
                "lookup",
                &table.to_string(),
            ]),
            None,
        )?;
    }
    for rule in current
        .as_array()
        .into_iter()
        .flatten()
        .filter(|r| own_rule(r))
    {
        delete_rule(policy, family, rule)?;
    }
    Ok(())
}

fn scoped_nm_dns(address: &str, device: &str) -> Option<String> {
    let (address, scope) = address
        .split_once('%')
        .map_or((address, None), |(ip, scope)| (ip, Some(scope)));
    let ip = address.parse::<IpAddr>().ok()?;
    if ip.is_loopback() {
        return None;
    }
    if matches!(ip, IpAddr::V6(ip) if (ip.segments()[0] & 0xffc0) == 0xfe80) {
        if scope.is_some_and(|scope| scope != device) {
            return None;
        }
        return Some(format!("{ip}%{device}"));
    }
    scope.is_none().then(|| ip.to_string())
}

fn dns_servers(policy: &Policy, devices: &BTreeSet<String>, links: &Value) -> Result<String> {
    let mut servers: BTreeSet<String> = policy.dns_servers.iter().cloned().collect();
    if policy.network_manager_dns {
        for device in devices {
            // Fleet VPN DNS is domain-specific below, never a public fallback.
            let virtual_kind = links
                .as_array()
                .into_iter()
                .flatten()
                .find(|link| link["ifname"] == *device)
                .and_then(|link| link["linkinfo"]["info_kind"].as_str());
            if virtual_kind == Some("wireguard") {
                continue;
            }
            let response = output(
                &policy.nmcli,
                &args(&[
                    "--wait",
                    "2",
                    "--escape",
                    "no",
                    "--get-values",
                    "IP4.DNS,IP6.DNS",
                    "device",
                    "show",
                    device,
                ]),
                None,
            )?;
            for line in response.lines() {
                if let Some(server) = scoped_nm_dns(line, device) {
                    servers.insert(server);
                }
            }
        }
    }
    let mut text = String::new();
    for server in servers {
        writeln!(text, "server={server}").unwrap();
    }
    for (zone, server) in &policy.dns_zones {
        writeln!(text, "server=/{zone}/{server}").unwrap();
    }
    Ok(text)
}

#[derive(Default)]
struct State {
    snapshot: Option<String>,
    cgroups: BTreeMap<String, u64>,
    devices: BTreeSet<String>,
    nft_present: bool,
    // HUP dispatch is process/socket-generation-bound, not a claim that
    // dnsmasq has completed applying the file. DNS answers are runtime gates.
    dns_dispatch: Option<(String, dns::Observation)>,
    dns_error: Option<String>,
}

fn sync_dns_servers(policy: &Policy, state: &mut State, servers: &str) -> Result<()> {
    sync_dns_servers_with(policy, state, servers, dns::observe)
}

fn sync_dns_servers_with(
    policy: &Policy,
    state: &mut State,
    servers: &str,
    observe: impl Fn(&Policy, &BTreeMap<String, u64>) -> Result<dns::Observation>,
) -> Result<()> {
    if fs::read_to_string(&policy.servers_file).ok().as_deref() != Some(servers)
        || fs::metadata(&policy.servers_file).is_ok_and(|m| m.mode() & 0o777 != 0o644)
    {
        state.dns_dispatch = None;
        let temp = format!("{}.new", policy.servers_file);
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create(true)
            .mode(0o644)
            .custom_flags(i32::from_ne_bytes(
                (rustix::fs::OFlags::NOFOLLOW | rustix::fs::OFlags::NONBLOCK)
                    .bits()
                    .to_ne_bytes(),
            ))
            .open(&temp)?;
        let metadata = file.metadata()?;
        if !metadata.is_file()
            || metadata.uid() != rustix::process::geteuid().as_raw()
            || metadata.nlink() != 1
        {
            return Err(invalid("invalid DNS servers replacement ownership"));
        }
        file.set_len(0)?;
        file.set_permissions(fs::Permissions::from_mode(0o644))?;
        file.write_all(servers.as_bytes())?;
        file.sync_all()?;
        fs::rename(temp, &policy.servers_file)?;
    }
    let resolver = match observe(policy, &state.cgroups) {
        Ok(resolver) => resolver,
        Err(error) => {
            // Missing/starting DNS must not deadlock its root routes barrier.
            // Ordinary readiness still requires an authenticated observation.
            state.dns_dispatch = None;
            let message = error.to_string();
            if state.dns_error.as_ref() != Some(&message) {
                eprintln!("direct-network DNS not ready: {message}");
                state.dns_error = Some(message);
            }
            return Ok(());
        }
    };
    state.dns_error = None;
    if state.dns_dispatch.as_ref() != Some(&(servers.to_owned(), resolver.clone())) {
        state.dns_dispatch = None;
        output(
            &policy.systemctl,
            &args(&[
                "kill",
                "--kill-whom=main",
                "--signal=HUP",
                "direct-network-dns.service",
            ]),
            None,
        )?;
        if observe(policy, &state.cgroups)? != resolver {
            return Err(invalid("resolver changed during reload dispatch"));
        }
        state.dns_dispatch = Some((servers.to_owned(), resolver));
    }
    Ok(())
}

fn reconcile(policy: &Policy, state: &mut State) -> Result<()> {
    let links = json(&policy.ip, &["-j", "-d", "link", "show"])?;
    let devices = direct_devices(policy, &links)?;
    let v4 = select_routes(
        policy,
        &links,
        &json(&policy.ip, &["-4", "-j", "route", "show", "table", "main"])?,
    )?;
    let v6 = select_routes(
        policy,
        &links,
        &json(&policy.ip, &["-6", "-j", "route", "show", "table", "main"])?,
    )?;
    let snapshot = serde_json::to_string(&(&v4, &v6))?;
    check_reservations(policy)?;
    let rules_live = ["-4", "-6"]
        .into_iter()
        .map(|family| {
            family_rules(policy, family).map(|rules| {
                rules
                    .as_array()
                    .into_iter()
                    .flatten()
                    .any(|r| r["priority"] == DIRECT_PRIORITY && own_rule(r))
            })
        })
        .collect::<Result<Vec<_>>>()?
        .into_iter()
        .all(|live| live);
    if state.snapshot.as_ref() != Some(&snapshot) || !rules_live {
        switch_routes(policy, "-4", &v4)?;
        switch_routes(policy, "-6", &v6)?;
        state.snapshot = Some(snapshot);
    }
    let cgroups = active_cgroups(policy);
    // Dumping rules resolves socket cgroup IDs by walking the cgroup tree.
    // Read only the table inventory on the readiness path.
    let tables = json(&policy.nft, &["-j", "list", "tables", "inet"])?;
    let present = nft_table_present(&tables, "inet", NFT_TABLE)?;
    if !state.nft_present || !present || cgroups != state.cgroups || devices != state.devices {
        let paths = cgroups.keys().cloned().collect::<Vec<_>>();
        output(
            &policy.nft,
            &args(&["-f", "-"]),
            Some(&nft_rules(policy, &paths, &devices, present)),
        )?;
        state.cgroups = cgroups;
        state.devices.clone_from(&devices);
        state.nft_present = true;
    }
    let servers = dns_servers(policy, &devices, &links)?;
    sync_dns_servers(policy, state, &servers)
}

fn nft_table_present(tables: &Value, family: &str, name: &str) -> Result<bool> {
    Ok(tables["nftables"]
        .as_array()
        .ok_or_else(|| invalid("invalid nft table inventory"))?
        .iter()
        .any(|entry| entry["table"]["family"] == family && entry["table"]["name"] == name))
}

fn read_authorized_request(
    stream: &mut UnixStream,
    uid: u32,
    allowed: &[u32],
) -> Result<Option<Vec<u8>>> {
    if uid != 0 && !allowed.contains(&uid) {
        return Ok(None);
    }
    stream.set_read_timeout(Some(Duration::from_secs(1)))?;
    let mut request = [0u8; 16];
    let count = stream.read(&mut request).unwrap_or(0);
    Ok(Some(request[..count].to_vec()))
}

/// Run the root daemon. Kernel protection survives daemon failure or normal exit.
///
/// Only policy-selected cgroups are enrolled. Readiness clients cannot supply
/// routes, commands, interface names or new exemptions.
pub fn daemon(policy_path: &Path) -> Result<()> {
    if !rustix::process::geteuid().is_root() {
        return Err(invalid("direct-network daemon must run as root"));
    }
    let metadata = fs::metadata(policy_path)?;
    if metadata.uid() != 0 || metadata.mode() & 0o022 != 0 {
        return Err(invalid(
            "direct-network policy must be root-owned and not group/world writable",
        ));
    }
    let policy: Policy = serde_json::from_slice(&fs::read(policy_path)?)?;
    policy.validate()?;
    check_reservations(&policy)?;
    let listener = UnixListener::bind(&policy.socket)?;
    fs::set_permissions(&policy.socket, fs::Permissions::from_mode(0o666))?;
    listener.set_nonblocking(true)?;
    let mut state = State::default();
    let mut previous_error = String::new();
    loop {
        serve(&policy, &listener, &mut state, &mut previous_error)?;
        // Wake for the next request, or reconcile periodically when idle.
        let _ = rustix::event::poll(
            &mut [rustix::event::PollFd::new(
                &listener,
                rustix::event::PollFlags::IN,
            )],
            Some(&rustix::event::Timespec {
                tv_sec: 1,
                tv_nsec: 0,
            }),
        );
    }
}

/// Accept every queued request, reconcile once, and answer the whole batch.
///
/// A reconciliation per request outlasts client timeouts once a queue forms,
/// so abandoned connections would keep the queue from ever draining.
fn serve(
    policy: &Policy,
    listener: &UnixListener,
    state: &mut State,
    previous_error: &mut String,
) -> Result<()> {
    let mut requests = Vec::new();
    // Bound every accepted peer, rejected or silent, so a flood cannot postpone
    // reconciliation. The remainder keeps the listener readable for the next.
    let deadline = Instant::now() + Duration::from_secs(1);
    for _ in 0..256 {
        if Instant::now() >= deadline {
            break;
        }
        let (mut stream, _) = match listener.accept() {
            Ok(connection) => connection,
            Err(error) if error.kind() == io::ErrorKind::WouldBlock => break,
            Err(error) => return Err(error.into()),
        };
        stream.set_write_timeout(Some(Duration::from_secs(1)))?;
        let credentials = rustix::net::sockopt::socket_peercred(&stream)?;
        let Some(request) =
            read_authorized_request(&mut stream, credentials.uid.as_raw(), &policy.allowed_users)?
        else {
            continue;
        };
        let routes_only = request == b"routes\n" && credentials.uid.is_root();
        let supported = routes_only || request == b"ready\n";
        requests.push((stream, supported.then_some(routes_only)));
    }
    // A slice may have appeared after the previous snapshot. Reconciling after
    // accepting enrolls it before acknowledging its anchor's startup barrier.
    let result = reconcile(policy, state);
    if let Err(error) = &result {
        let message = error.to_string();
        if message != *previous_error {
            eprintln!("direct-network not ready: {message}");
            *previous_error = message;
        }
    } else {
        previous_error.clear();
    }
    let routes = result.is_ok();
    let dns = routes
        && requests.iter().any(|(_, kind)| *kind == Some(false))
        && state
            .dns_dispatch
            .as_ref()
            .is_some_and(|(servers, resolver)| {
                fs::read_to_string(&policy.servers_file).ok().as_deref() == Some(servers.as_str())
                    && dns::observe(policy, &state.cgroups)
                        .is_ok_and(|current| &current == resolver)
            });
    for (mut stream, kind) in requests {
        let current = match kind {
            Some(true) => routes,
            Some(false) => dns,
            None => false,
        };
        // Peers that already gave up only cost this failed write.
        let _ = stream.write_all(if current { b"ready\n" } else { b"not-ready\n" });
    }
    Ok(())
}

/// Wait a bounded time for the daemon's current route/DNS/cgroup readiness.
pub fn ready(socket: &Path) -> Result<()> {
    wait_ready(socket, false)
}

/// Root-only DNS bootstrap barrier, before the independent DNS listener starts.
pub fn routes_ready(socket: &Path) -> Result<()> {
    wait_ready(socket, true)
}

fn wait_ready(socket: &Path, routes_only: bool) -> Result<()> {
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        let remaining = deadline.saturating_duration_since(Instant::now());
        match request_ready(socket, routes_only, remaining.min(Duration::from_secs(2))) {
            Ok(()) => return Ok(()),
            Err(error) if Instant::now() >= deadline => return Err(error),
            Err(_) => thread::sleep(Duration::from_millis(100)),
        }
    }
}

fn request_ready(socket: &Path, routes_only: bool, timeout: Duration) -> Result<()> {
    let mut stream = UnixStream::connect(socket)?;
    stream.set_read_timeout(Some(timeout))?;
    stream.set_write_timeout(Some(timeout))?;
    stream.write_all(if routes_only { b"routes\n" } else { b"ready\n" })?;
    let mut response = String::new();
    stream.take(32).read_to_string(&mut response)?;
    if response == "ready\n" {
        Ok(())
    } else {
        Err(invalid("direct-network guard is not ready"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    pub(super) fn policy() -> Policy {
        serde_json::from_value(serde_json::json!({
            "socket": "/run/direct-network/ready.sock", "serversFile": "/run/direct-network/servers",
            "ip": "/usr/bin/ip", "nft": "/usr/bin/nft", "nmcli": "/usr/bin/nmcli", "systemctl": "/usr/bin/systemctl",
            "cgroupPaths": ["system.slice/system-direct.slice"], "allowedUsers": [1000],
            "directInterfaces": [], "dnsServers": [], "dnsZones": {}, "networkManagerDns": true
        })).unwrap()
    }

    fn executable(path: &Path, script: &str) {
        use std::io::Write;
        // Write from a child process: a write descriptor held here leaks into
        // children that concurrent tests fork, until they exec, and executing
        // the script while any writer remains fails with ETXTBSY.
        let mut writer = Command::new("/bin/sh")
            .args(["-c", "cat > \"$1\" && chmod 700 \"$1\"", "sh"])
            .arg(path)
            .stdin(Stdio::piped())
            .spawn()
            .unwrap();
        writer
            .stdin
            .take()
            .unwrap()
            .write_all(format!("#!/bin/sh\n{script}\n").as_bytes())
            .unwrap();
        assert!(writer.wait().unwrap().success());
    }

    #[test]
    fn ttl_snapshots_reject_reconciliation_before_commands_or_dns_changes() {
        let root = tempfile::tempdir().unwrap();
        let ip = root.path().join("ip");
        let attempted = root.path().join("unexpected-command");
        let mut p = policy();
        p.ip = ip.to_str().unwrap().into();
        p.nft = p.ip.clone();
        p.nmcli = p.ip.clone();
        p.systemctl = p.ip.clone();
        p.servers_file = root.path().join("servers").to_str().unwrap().into();
        fs::write(&p.servers_file, "retained DNS\n").unwrap();
        // Linux retains this attribute only for MPLS today. Supply the iproute2
        // wire shape explicitly rather than claiming a native IPv4/IPv6 fixture.
        for family in ["-4", "-6"] {
            for propagation in [true, false] {
                executable(
                    &ip,
                    &format!(
                        "case \"$*\" in\n '-j -d link show') printf '%s' '[{{\"ifname\":\"enp1s0\",\"link_type\":\"ether\"}}]';;\n '{family} -j route show table main') printf '%s' '[{{\"dst\":\"default\",\"dev\":\"enp1s0\",\"ttl-propogate\":{propagation}}}]';;\n *'route show table main') printf '[]';;\n *) printf attempted >'{}'; exit 91;;\nesac",
                        attempted.display()
                    ),
                );
                let mut state = State {
                    snapshot: Some("retained routes".into()),
                    ..State::default()
                };
                let error = reconcile(&p, &mut state).unwrap_err();
                assert!(error.to_string().contains("TTL propagation"), "{error}");
                assert!(!attempted.exists());
                assert_eq!(state.snapshot.as_deref(), Some("retained routes"));
                assert_eq!(
                    fs::read_to_string(&p.servers_file).unwrap(),
                    "retained DNS\n"
                );
            }
        }
    }

    #[test]
    fn failed_dns_reload_retries_unchanged_files_and_resynchronizes_after_restart() {
        let root = tempfile::tempdir().unwrap();
        let systemctl = root.path().join("systemctl");
        let count = root.path().join("reload-count");
        executable(
            &systemctl,
            &format!(
                "case \"$1\" in\n kill) count=0; test ! -f '{0}' || read -r count <'{0}'; count=$((count + 1)); printf '%s\\n' \"$count\" >'{0}'; test \"$count\" -gt 1;;\n *) exit 3;;\nesac",
                count.display()
            ),
        );
        let mut p = policy();
        p.systemctl = systemctl.to_str().unwrap().into();
        p.servers_file = root.path().join("servers").to_str().unwrap().into();
        let mut state = State::default();
        let servers = "server=192.0.2.53\n";
        let temporary_servers = format!("{}.new", p.servers_file);
        fs::write(&temporary_servers, "restrictive stale replacement").unwrap();
        fs::set_permissions(&temporary_servers, fs::Permissions::from_mode(0o600)).unwrap();
        let observe = |_: &Policy, _: &BTreeMap<String, u64>| Ok(dns::test_observation(42));
        assert!(
            sync_dns_servers_with(&p, &mut state, servers, observe).is_err(),
            "failed reload was acknowledged"
        );
        assert!(state.dns_dispatch.is_none());
        assert_eq!(fs::read_to_string(&p.servers_file).unwrap(), servers);
        assert_eq!(fs::metadata(&p.servers_file).unwrap().mode() & 0o777, 0o644);
        sync_dns_servers_with(&p, &mut state, servers, observe).unwrap();
        assert!(state.dns_dispatch.is_some());
        assert_eq!(fs::read_to_string(&count).unwrap(), "2\n");
        // A DNS restart must invalidate a receipt while the daemon survives.
        sync_dns_servers_with(&p, &mut state, servers, |_, _| {
            Ok(dns::test_observation(43))
        })
        .unwrap();
        assert!(state.dns_dispatch.is_some());
        assert_eq!(fs::read_to_string(&count).unwrap(), "3\n");
        let mut bootstrap = State::default();
        sync_dns_servers_with(&p, &mut bootstrap, servers, |_, _| {
            Err(invalid("absent resolver"))
        })
        .unwrap();
        assert!(
            bootstrap.dns_dispatch.is_none(),
            "absent resolver acknowledged DNS readiness"
        );
        fs::remove_file(&p.servers_file).unwrap();
        fs::create_dir(format!("{}.new", p.servers_file)).unwrap();
        assert!(sync_dns_servers_with(&p, &mut state, servers, observe).is_err());
        assert!(
            state.dns_dispatch.is_none(),
            "failed file installation retained reload admission"
        );
    }

    #[test]
    fn reserved_table_contents_are_checked_without_rules_before_any_flush() {
        let root = tempfile::tempdir().unwrap();
        let ip = root.path().join("ip");
        let mut p = policy();
        p.ip = ip.to_str().unwrap().into();
        for family in ["-4", "-6"] {
            for table in TABLES {
                executable(
                    &ip,
                    &format!(
                        "case \"$*\" in\n *'rule show') printf '[]';;\n '{family} -N -j route show table all') printf '%s' '[{{\"dst\":\"192.0.2.0/24\",\"dev\":\"enp1s0\",\"table\":{table},\"protocol\":\"static\"}}]';;\n *'route show table all') printf '[]';;\n *) exit 91;;\nesac"
                    ),
                );
                assert!(
                    check_reservations(&p).is_err(),
                    "foreign {family} table {table} was accepted without a policy rule"
                );
            }
        }
    }

    #[test]
    fn link_local_dns_servers_keep_distinct_interface_scopes_and_reject_mismatches() {
        let root = tempfile::tempdir().unwrap();
        let nmcli = root.path().join("nmcli");
        executable(
            &nmcli,
            "case \"$*\" in\n '--wait 2 --escape no --get-values IP4.DNS,IP6.DNS device show wlan0') printf '%s\\n' 'fe80::1' 'fe80::2%wlan0' 'fe80::3%other0' 'fe80::4%' '2001:db8::53' '::1';;\n '--wait 2 --escape no --get-values IP4.DNS,IP6.DNS device show enp1s0') printf '%s\\n' 'fe80::1';;\n *) exit 3;;\nesac",
        );
        let mut p = policy();
        p.nmcli = nmcli.to_str().unwrap().into();
        let servers = dns_servers(
            &p,
            &BTreeSet::from(["wlan0".into(), "enp1s0".into()]),
            &serde_json::json!([]),
        )
        .unwrap();
        assert!(servers.contains("server=fe80::1%wlan0\n"));
        assert!(servers.contains("server=fe80::1%enp1s0\n"));
        assert!(servers.contains("server=fe80::2%wlan0\n"));
        assert!(servers.contains("server=2001:db8::53\n"));
        assert!(
            !servers.contains("fe80::3")
                && !servers.contains("fe80::4")
                && !servers.contains("server=::1")
        );
        assert_eq!(servers.lines().count(), 4);
    }

    #[test]
    fn batches_preserve_canonical_scope_including_omitted_global_device_routes() {
        let links = serde_json::json!([{"ifname":"enp1s0","link_type":"ether"}]);
        for (family, route, scope) in [
            (
                "-4",
                serde_json::json!({"dst":"192.0.2.0/24","dev":"enp1s0","metric":44}),
                "global",
            ),
            (
                "-4",
                serde_json::json!({"dst":"192.0.2.0/24","dev":"enp1s0","scope":"global","metric":44}),
                "global",
            ),
            (
                "-4",
                serde_json::json!({"dst":"192.0.2.0/24","dev":"enp1s0","scope":"link","metric":44}),
                "link",
            ),
            (
                "-6",
                serde_json::json!({"dst":"2001:db8::/64","dev":"enp1s0","pref":"medium","metric":44}),
                "global",
            ),
        ] {
            let routes = select_routes(&policy(), &links, &serde_json::json!([route])).unwrap();
            assert!(
                route_batch(&routes, TABLES[0], family)
                    .contains(&format!(" scope {scope} metric 44 dev enp1s0\n"))
            );
        }
    }

    #[test]
    fn multipath_batch_preserves_order_weights_and_onlink_flags() {
        let routes = select_routes(
            &policy(),
            &serde_json::json!([
                {"ifname":"enp1s0","link_type":"ether"}, {"ifname":"enp2s0","link_type":"ether"}
            ]),
            &serde_json::json!([
                {"dst":"default","metric":42,"nexthops":[
                    {"dev":"enp1s0","gateway":"192.0.2.1","weight":2,"flags":["onlink"]},
                    {"dev":"enp2s0","gateway":"198.51.100.1","weight":3}
                ]}
            ]),
        )
        .unwrap();
        assert!(route_batch(&routes, TABLES[0], "-4").contains("default proto 242 scope global metric 42 nexthop via 192.0.2.1 dev enp1s0 weight 2 onlink nexthop via 198.51.100.1 dev enp2s0 weight 3\n"));
    }

    #[test]
    fn silent_unauthorized_peers_are_rejected_without_reading_or_delaying_reconciliation() {
        let (mut server, _silent_peer) = UnixStream::pair().unwrap();
        let started = Instant::now();
        assert!(
            read_authorized_request(&mut server, u32::MAX, &[1000])
                .unwrap()
                .is_none()
        );
        assert!(
            started.elapsed() < Duration::from_millis(500),
            "unauthorized peer consumed a blocking read timeout"
        );
        for uid in [0, 1000] {
            let (mut server, mut peer) = UnixStream::pair().unwrap();
            peer.write_all(b"ready\n").unwrap();
            assert_eq!(
                read_authorized_request(&mut server, uid, &[1000])
                    .unwrap()
                    .unwrap(),
                b"ready\n"
            );
        }
    }

    #[test]
    fn queued_requests_share_one_reconciliation_within_the_client_timeout() {
        let root = tempfile::tempdir().unwrap();
        let ip = root.path().join("ip");
        let count = root.path().join("reconciliations");
        // Each reconciliation starts with a slow link snapshot, then fails.
        executable(
            &ip,
            &format!("printf x >>'{}'; sleep 0.3; exit 1", count.display()),
        );
        let mut p = policy();
        p.ip = ip.to_str().unwrap().into();
        p.allowed_users = vec![rustix::process::geteuid().as_raw()];
        let listener = UnixListener::bind(root.path().join("ready.sock")).unwrap();
        listener.set_nonblocking(true).unwrap();
        let mut clients = (0..32)
            .map(|_| {
                let mut client = UnixStream::connect(root.path().join("ready.sock")).unwrap();
                client.write_all(b"ready\n").unwrap();
                client
            })
            .collect::<Vec<_>>();
        let started = Instant::now();
        serve(&p, &listener, &mut State::default(), &mut String::new()).unwrap();
        // request_ready's read timeout: later answers reach only abandoned peers.
        assert!(
            started.elapsed() < Duration::from_secs(2),
            "{:?}",
            started.elapsed()
        );
        assert_eq!(fs::read_to_string(&count).unwrap(), "x");
        for client in &mut clients {
            client
                .set_read_timeout(Some(Duration::from_millis(100)))
                .unwrap();
            let mut response = String::new();
            client.read_to_string(&mut response).unwrap();
            assert_eq!(response, "not-ready\n");
        }
    }

    #[test]
    fn nft_table_inventory_checks_family_and_name() {
        let inventory = serde_json::json!({
            "nftables": [
                {"metainfo": {"version": "1.1.0"}},
                {"table": {"family": "inet", "name": NFT_TABLE, "handle": 1}}
            ]
        });
        assert!(nft_table_present(&inventory, "inet", NFT_TABLE).unwrap());
        assert!(!nft_table_present(&inventory, "ip", NFT_TABLE).unwrap());
        assert!(!nft_table_present(&inventory, "inet", "other").unwrap());
        assert!(nft_table_present(&serde_json::json!({}), "inet", NFT_TABLE).is_err());
    }
}
