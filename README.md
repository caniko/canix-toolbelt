# canix-toolbelt

<!-- simit:badges:start -->

[![CI](https://img.shields.io/badge/CI-managed+extra-2088ff)](.github/workflows/ci.yaml) [![docs](https://img.shields.io/badge/docs-enabled-6f42c1)](https://docs.rs/canix-toolbelt) [![crates.io](https://img.shields.io/badge/crates.io-publishable-f46623)](https://crates.io/crates/canix-toolbelt) ![artifacts](https://img.shields.io/badge/artifacts-configured-2ea44f)

<!-- simit:badges:end -->

The [Rust library and standalone CLI](RUST.md) provide Cargo-native runtime-manifest loading and
revision-bound PR review and merge. See [RELEASE.md](RELEASE.md) for publication and verification, [VISION.md](VISION.md) for scope.

[caniko/canix](https://github.com/caniko/canix) modules and helpers without host/secret coupling:

- **`nixosModules.*`** — CPU microcode, GPU stacks, EFI/btrfs/pipewire/fwupd defaults, boot-assessment and watchdog.
- **`flakeModules.*`** — `flake-parts` modules for `treefmt-nix`, git-hooks, host-output selection and ripgrep structure/boundary checks.
- **`lib.mk*Site` helpers** — share Zola, mdBook, combined trees and Codeberg Pages deployment across projects.

## Usage

### Evaluation and source checks

`lib.mkEvalCheck { inherit pkgs; }` checks named `assertions` (`name`, `assertion`, `message`),
with optional `runtimeScript`, `nativeBuildInputs` and `resultMessage`. Failure rejects
evaluation; successful outputs retain `assertions.json` and `result`.

`flakeModules.structure-check` fails on matches (with the consumer rule's message), invalid patterns
or scanner errors. Scope scans and exceptions with `paths` and `globs`.
`paths` accepts directories within `src` only: explicit files bypass ripgrep filtering.
For one file, put its parent in `paths` and its name in `globs`.

Scans honor copied ignore files without Git metadata; include globs can override them.
Only selected subtrees and ancestor ignore files affect the closure. For independent names, use the module's constructor:
`lib.mkStructureCheck { inherit pkgs; } { name = "..."; src = ./.; rules = [...]; }`.

### Hosted evidence custody

Simit's `producer-custody.yaml` observes completed original attempt-1 `CI` and grouped
`Nix installable builds` via default-branch `workflow_run`, without a waiting runner or reruns.
It retains provider logs, job metadata, executed workflows and required artifacts, and reports
`simit/producer-custody/<event>/<target>` on the source head. PRs qualify via `pull_request`; pushes run only on `trunk`.
`tests/producer_custody_enrollment.rs` checks completeness of `[ci.custody]` in `simit.toml`.
Custody proves neither coverage, zero skips nor architecture execution. Independently inspect
retained results; see [source-bound qualification](docs/qualification.md). Failed pinentry
integration tests print disposable fixture pane and process state before cleanup; assertions and deadlines stay unchanged.

### Live executor admission

`nixosModules.executor-admission` binds independently enabled workers to live profiles and
registers admission files as activation artifacts. Detach to block new admission without changing
units or restart triggers. See [executor admission](docs/executor-admission.md).

### Recoverable deployment

The [recoverable deployment units](docs/recoverable-deployment.md) run Fleetix's worker on NixOS and Home Manager.

### Direct networking

See the [direct-network overview](DIRECT_NETWORK.md) and [ownership and readiness contract](docs/direct-network.md).

### DNS reconciliation, ACME, and DDNS

Import `nixosModules.dns-octodns` with flake `inputs` as a NixOS special argument.
Enable `canix-toolbelt.dns.enable` for reconciliation and `canix-toolbelt.dns.ddns.enable`
for periodic updates, or use `nixosModules.dns-ddns` for DDNS alone:

```nix
{ config, ... }:
{
  canix-toolbelt.dns = {
    enable = true;
    providers.eu = {
      kind = "desec";
      token.secretPath = "/run/agenix/dns-eu";
      ddnsTokenPath = "/run/agenix/ddns-eu";
    };
    zones."example.org" = {
      provider = "eu";
      exclude = [
        { name = "home"; type = "A"; }
        { name = "home"; type = "AAAA"; }
      ];
    };
    ddns = {
      enable = true;
      hosts.home = {
        fqdn = "home.example.org";
        provider = "eu";
        families = [ "ipv4" ];
      };
    };
  };
  security.acme.certs."example.org" = config.canix-toolbelt.dns.acmeFor "example.org";
}
```

Use `exclude` for DDNS addresses: both A and AAAA on deSEC, which clears omitted families.
Hetzner needs an existing RRset; Bunny needs an existing record per selected family.
Gcore replaces the selected RRset. Upstream Cloudflare DDNS uses one credential per machine.

`migrateTo` adds an octoDNS target; ACME and `stalwartDnsFor` keep the authoritative `provider`.
Migrations and non-Cloudflare zones require DNS-manager `generate.sync` plus provider Python packages
from nixpkgs or DNS-manager. Single-target Cloudflare also works with the older pin.
`dns-octodns-cloudflare`, `cloudflareToken` and local `octodns-sync-cloudflare` remain available.

### Hardware-key pinentry

`homeModules.pinentry` routes GPG and rage/age-plugin PIN requests to an
origin-relative Zellij popup, Qt or the requesting terminal. Packages use
`lib.pinentry.mkPackages` or `lib.pinentry.mkRage`; see [hardware-key pinentry](docs/pinentry.md).

### OpenCode Claude subscriptions

`homeModules.opencode-claude` connects the native V2 plugin to per-user Meridian on Fleetix-declared loopback, optionally via Jev.
[Claude subscription integration](docs/opencode-claude.md) covers setup, login and lifecycle.

### Desktop and agent integration

[Default-browser connections](docs/browser-connection.md), [OpenCode project environments](docs/opencode-environment.md)
and [Headroom coding-agent adapters](docs/headroom.md).

### GPU routing

Fleetix owns the typed Pkl GPU contract and Nix projections. Pass `gpuRoutes = fleetix.lib.gpu.routes host.gpu`
as a special argument or use legacy `gpuMedia`/`gpuRender`. Integrated Home Manager inherits NixOS
routes; standalone uses topology defaults. Explicit Home Manager settings override either.

Import `homeModules.modde-gpu` with modde's Home Manager module to default `programs.modde.gpu.renderNode`;
explicit settings and saved choices win. Enabled routes need a stable `/dev/dri/by-path/pci-...-render`
alias and routing-aware modde module. modde checks the live device at launch; proprietary NVIDIA
uses explicit launch environment settings.

Render, media and compute are independent. Browser wrappers use resolved `canix-toolbelt.gpuMedia`. Import
`homeModules.gpu-media` with media adapters. `homeModules.mpv-gpu` supplies `hwdec`/`vaapi-device` defaults with copy-mode
decoding and automatic presentation (`nvdec-copy` on NVIDIA without VA-API). Explicit mpv settings win;
missing routes stay disabled. No adapter sets global `DRI_PRIME`.

### Module composition

```nix
{
  inputs.canix-toolbelt.url = "git+ssh://git@github.com/caniko/canix-toolbelt.git";

  outputs = {nixpkgs, canix-toolbelt, ...}: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        canix-toolbelt.nixosModules.hardware-base
        canix-toolbelt.nixosModules.cpu-amd
        canix-toolbelt.nixosModules.efi
        canix-toolbelt.nixosModules.pipewire
        canix-toolbelt.nixosModules.gpu-amd
        # ...your own configuration
      ];
    };
  };
}
```

### Cloud-host configurator

Opt into `nixosModules.cloud-host` for a small Disko/NetworkManager NixOS guest; supply disk, firmware, network selector, state version and operator public keys:

```nix
{
  imports = [inputs.canix-toolbelt.nixosModules.cloud-host];
  nixpkgs.hostPlatform = "x86_64-linux";
  networking.hostName = "edge";
  canix-toolbelt.cloudHost = {
    enable = true;
    stateVersion = "25.11"; # keep the host's initial value on upgrades
    platform = "qemu";
    boot.mode = "uefi";
    disk = "/dev/disk/by-id/virtio-root"; # verify against this instance
    network.interfaceName = "ens3"; # or network.macAddress
    access = {
      port = 1337;
      authorizedKeys = [ (builtins.readFile ./operator.pub) ];
    };
  };
}
```

Use `nixpkgs.lib.nixosSystem` or your fleet builder, no second registry. NixOS options handle accounts,
packages, services and secret managers. If your fleet imports Disko, share the pinned module identity:
`inputs.canix-toolbelt.inputs.disko.follows = "disko"`.

Choose firmware: `uefi` uses systemd-boot and a 512 MiB FAT ESP (x86_64 or aarch64);
`bios` uses GRUB and a GPT BIOS boot partition (x86_64 only). Both use Btrfs with `compress=zstd:3` and `noatime`:

| Subvolume | Mount | Recovery boundary |
| --- | --- | --- |
| `@root` | `/` | Snapshotted operating-system files |
| `@nix` | `/nix` | Store, profiles and GC roots retained independently |
| `@state` | `/var/lib` | Service databases, WireGuard identity and ACME state |
| `@log` | `/var/log` | Logs retained across root recovery |
| `@identity` | `/etc/ssh` | SSH host identity retained across root recovery |
| `@snapshots` | `/.snapshots` | Root-only Snapper snapshots, root-readable |

The shared filesystem scrubs once weekly at up to 32 MiB/s. Snapper keeps seven daily root snapshots
and five ordinary plus five important numbered snapshots, subject to minimum age. Tune `storage.snapshots.*`
and `storage.compressionLevel`. Counts aren't quotas or backups. Use application-aware backups for service state;
keep WireGuard keys in `/var/lib` or regenerate runtime secrets with the fleet secret manager.

Roll back deployments by NixOS generation. For filesystem recovery, GC-root the matching Nix closure
before the checkpoint, restore root files, then activate that generation. Disko mounts `@root` explicitly:
`snapper rollback` changes the default subvolume, not the boot root. To replace the root, restore a writable
snapshot as `@root` offline; identity and state stay separate. Disko partitions at explicit install,
never activation. Reinstalling on the same disk destroys data.

Unless separately mounted, `/tmp`, `/var/tmp`, `/home`, `/srv` and `/var` stay ordinary directories.
This stops systemd creating nested subvolumes whose unwritable Btrfs snapshot placeholders
would break `PrivateTmp` services after recovery. Add subvolumes only with explicit mount and recovery policies.

`platform = "qemu"` adds virtio and the QEMU guest agent; `custom` leaves drivers to the platform module.
Neither chooses a vendor. Verify firmware, disk/NIC identity, serial-console/recovery and addressing with the provider.

IPv4 defaults to DHCP; IPv6 is disabled by default. Static/routed example:

```nix
canix-toolbelt.cloudHost.network.ipv4 = {
  method = "manual";
  addresses = [ "192.0.2.10/32" ];
  gateway = "192.0.2.1";
  gatewayOnLink = true;
  dns = [ "192.0.2.53" ];
};
```

IPv6 uses the same fields with IPv6 literals. Manual addressing needs addresses, gateway and DNS;
routed `/32` or `/128` gateways can be on-link. NetworkManager alone manages runtime networking,
without competing DHCP profiles. Test reachability before enrollment; valid syntax doesn't prove routing.

SSH is key-only, including root before VPN setup. The module opens only the admin port; roles add listeners.
Forwarding public Git SSH on port 22 requires another admin port. The installer/fleet owns bootstrap host-key
verification, installed-key enrollment, secret rekeying and cloud firewall restrictions.

Defaults: zero local build jobs, 256/1024 MiB Nix GC watermarks, 128 MiB persistent journal,
five boot-menu generations and weekly GC after 30 days. Tune sizes and jobs with `resources.*`.
Menu limits don't protect against GC; retain rollback closures with deployment GC roots.
Get build-host and private-cache policy from the fleet; don't put credentials here.

- `cloud-host-eval` forces full UEFI, BIOS, ARM UEFI, MAC-matched and routed static NixOS derivations; it tests disabled behavior and invalid input.
- `cloud-host-install-bios` / `cloud-host-install-uefi` use Disko to partition empty virtual
  disks, boot, reactivate and reboot. They check Btrfs mounts, retained host keys/service state,
  root-file recovery, numbered cleanup and specialisation rollback with a persistent GC root.
  After offline whole-root restore, they check writable directories, startup, activation and
  retained identity/state. With the shared store read-only, writable `@nix` holds the full closure through unreferenced-path GC and retained-content verification.

Before use, require these checks. Canix runs `canix repo eval` and opts into VMs with
`canix cache binary build .#checks.x86_64-linux.cloud-host-install-uefi --include-tests --no-push`.
Use the analogous BIOS check. Provider-backed deployment, tunnel access and key enrollment have separate gates.

### Public edge role

`nixosModules.public-edge` adds an optional NixOS gateway; home peers can import `nixosModules.edge-transport` separately.
Its dedicated kernel WireGuard interface installs exact peer `/32` routes, never public client prefixes or defaults.

```nix
{
  imports = [inputs.canix-toolbelt.nixosModules.public-edge];
  # Administrative SSH must not collide with forwarded Git SSH on port 22.
  canix-toolbelt.cloudHost.access.port = 1337;
  canix-toolbelt.networking.edgeTransport = {
    enable = true;
    address = "10.77.0.1";
    privateKeyFile = "/run/agenix/wg-edge";
    listenPort = 51821;
    mtu = 1380; # Select from measurements of the actual underlay.
    openFirewall = true;
    peers.home = {
      address = "10.77.0.2";
      publicKey = "<home-peer-public-key>";
    };
  };
  canix-toolbelt.services.publicEdge = {
    enable = true;
    publicAddress = "192.0.2.10";
    publicInterface = "ens3";
    http."app.example.org" = {
      serverName = "origin.example.org";
      upstreams = [{address = "10.77.0.2"; port = 443;}];
    };
    tcp.git = {publicPort = 22; address = "10.77.0.2"; port = 22;};
    udp.webtransport = {publicPort = 8443; address = "10.77.0.2"; port = 8443;};
  };
}
```

Example addresses only. Home imports `edge-transport` with its runtime private key, `endpoint` at the edge's
stable public IP/port and `keepaliveSeconds = 25`. Open only required origin ports on `wg-edge`; endpoint DNS
must not depend on the forwarded service. Under `canix-toolbelt`, use `services.caddy.certificates` or
`services.caddy.tlsPolicies`, with runtime zone-scoped DNS-01 credentials if pre-cutover issuance needs them.

Public HTTPS: HTTP/1.1, HTTP/2 and HTTP/3, no TLS early data. `http.<hostname>.originProtocols` selects
verified upstream HTTPS independently (default HTTP/1.1 + HTTP/2; HTTP/3 needs `["3"]`). Upstreams must be
enrolled peers. The edge preserves Host independently of TLS SNI. Active health checks need `200` on `healthPath` (default `/`);
use an unauthenticated path if the main page redirects or requires login.

The edge replaces forwarding identity. Each home ingress/relay must set `caddy.servers.<name>.cidrAllowlist`
for source admission and `trustedProxies` for strict right-to-left `X-Forwarded-For` parsing. Include known
earlier proxy hops for forwarded chains; never trust an entire subnet just because it's private.

HAProxy handles TCP without TLS termination. Set `proxyProtocol = "v1"` only where the origin accepts PROXY v1
from the edge's exact tunnel IP: metadata, not authentication. UDP uses connection-scoped DNAT/SNAT with
exact public-interface/address/port matches; origins see the edge tunnel IP.
Application QUIC/WebTransport needs its own UDP port; Caddy's HTTP/3 listener does not provide it.

`checks.<system>.public-edge-eval` checks composition, rejects port conflicts, unenrolled destinations
and invalid protocol combinations, then validates rendered Caddy and HAProxy configs. The x86_64
`public-edge` VM covers the packet path, header spoofing, protocol fallback, large transfers and the
application-owned WebTransport fixture, not provider, Stalwart, browser WebTransport or paid transit certification.
See Canix's public-edge design for enrollment and publication gates.

### Caddy service registry auth policies

`canix-toolbelt.services.httpSites.<site>.routes[].authPolicy` selects from `canix-toolbelt.services.caddy.authProviders`.
Omitting `type` defaults to a [caddy-security](https://github.com/greenpau/caddy-security) identity provider and portal.
`type = "forwardAuth"` uses Caddy [`forward_auth`](https://caddyserver.com/docs/caddyfile/directives/forward_auth):
proxy `GET <uri>` with `X-Forwarded-Method` and `X-Forwarded-Uri` before the route
handlers. Only 2xx proceeds; other statuses return unchanged, failing closed.

```nix
canix-toolbelt.services.caddy.authProviders.oauth2-proxy = {
  type = "forwardAuth";
  endpoint = "oauth2-proxy"; # services.endpoints key
  uri = "/oauth2/auth";
  copyHeaders = ["Cookie"];
  stripUpstreamCookies = ["oauth2_session"];
  streamReauth = {interval = "7s"; timeout = "2s";};
};
```

`endpoint` must name a registry HTTP endpoint; its loopback/relay/VPN address selects the dial target as in a
proxy action. Forward auth injects no caddy-security plugin or app config.
`streamReauth` inserts third-party [`stream_reauth`](https://github.com/caniko/caddy-stream-reauth)
before `reverse_proxy` to recheck open hijacked WebSockets. Pin
`github.com/caniko/caddy-stream-reauth` in `canix-toolbelt.services.caddy.plugins` and set `pluginsHash` yourself.
`stripUpstreamCookies` defaults to `[]`; it strips named cookies only from requests sent to the application proxy.
Forward auth and stream reauthentication receive the originals.

### GPU compute requests

`lib.gpu.normalize` and `lib.gpu.forHost` expose optional `compute`.
`{ dgpu = "intel"; compute.backend = "oneapi"; }` selects Intel with `compute.backend = "oneapi"`.
Requests are validated against the primary GPU (dGPU, else iGPU): Intel/oneAPI, AMD/ROCm, NVIDIA/CUDA.
Absent or null becomes `compute = null` (does not opt into acceleration). Consumers choose package sources and runtime devices.

### Dev-stack flake-parts module

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    treefmt-nix.url = "github:numtide/treefmt-nix";
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    canix-toolbelt.url = "git+ssh://git@github.com/caniko/canix-toolbelt.git";
  };

  outputs = inputs @ {flake-parts, canix-toolbelt, ...}:
    flake-parts.lib.mkFlake {inherit inputs;} {
      systems = ["x86_64-linux"];
      imports = [
        canix-toolbelt.flakeModules.dev-stack    # formatters + git-hooks
        canix-toolbelt.flakeModules.structure-check
      ];

      perSystem = {pkgs, ...}: {
        canix-toolbelt.pre-commit.mypy = {
          enable = true;
          excludes = ["^vendor/" "^submodules/"];
        };

        canix-toolbelt.structure-check = {
          enable = true;
          src = ./.;
          rules = [
            {
              name = "no-home-imports-in-root";
              pattern = "\\.\\./.*home/";
              paths = ["root"];
              globs = ["*.nix"];
              message = "root/ must not import home/ paths";
            }
            {
              # `exclude` allowlists source-root-relative files; `pcre2`
              # enables lookarounds such as skipping comment lines.
              name = "no-deep-relative-paths";
              pattern = "^(?!\\s*#).*\\.\\./\\.\\./";
              pcre2 = true;
              paths = ["root" "lib"];
              globs = ["*.nix"];
              exclude = ["lib/default.nix"];
              message = "use the path facade instead of ../../";
            }
          ];
        };
      };
    };
}
```

### Host-output selection

`flakeModules.host-selection` shares flake policy across outputs from one host registry. Omitted hosts stay
enabled; `enable = false` lets consumers filter NixOS, Home Manager and installer outputs without removing hosts from topology or SSH inventory.

```nix
{
  imports = [canix-toolbelt.flakeModules.host-selection];

  canix-toolbelt.host-selection.bar.enable = false;
}
```

### Site helpers

Static directories work on any host; Plinth's `mkDeployPagesApp` deploys Pages.
`lib.mkZolaSite` copies generated or external `dataFiles` into the tree before `zola build`; `theme = { name, src; }` injects an AdiDoks-style theme under `themes/<name>`.

```nix
packages.${system}.website = canix-toolbelt.lib.mkZolaSite {
  inherit pkgs;
  src = ./website;
  dataFiles."data/capability-matrix.toml" = ./docs/capability-matrix.toml;
  theme = {
    name = "adidoks";
    src = inputs.adidoks;
  };
};
```

`lib.mkMdBookDocs` builds an mdBook tree as-is, with themes and settings from `book.toml`.

```nix
packages.${system}.docs = canix-toolbelt.lib.mkMdBookDocs {
  inherit pkgs;
  src = ./docs;
};
```

`lib.mkCombinedSite` puts the site at root and docs under `/docs/`. `domains = null` omits `.domains`;
a non-empty list emits it for Codeberg Pages (first line canonical).

```nix
packages.${system}.site = canix-toolbelt.lib.mkCombinedSite {
  inherit pkgs;
  website = config.packages.website;
  docs = config.packages.docs;
  domains = ["example.org" "www.example.org"];
};
```

## Module index

### Hardware basics

| Module | What it does |
| --- | --- |
| `hardware-base` | Enables `hardware.enableRedistributableFirmware` |
| `cpu-amd` / `cpu-intel` | Microcode updates gated on redistributable firmware |
| `efi` | systemd-boot with `configurationLimit = 10` |
| `fwupd` | Enables fwupd |
| `pipewire` | Pipewire (alsa/jack/pulse), disables PulseAudio |
| `btrfs-autoscrub` | Weekly btrfs scrub |
| `boot-assessment` | UKI boot-counting auto-rollback (option-gated) |
| `watchdog` | Hardware watchdog with chipset selector |

### GPU

Vendor backends: `gpu-amd`, `gpu-mesa`, `gpu-nvidia`, `gpu-backend`, `gpu-backend-opengl-only`, `gpu-backend-vulkan`.

Intel:

- `gpu-intel` — base (intel-gpu-tools)
- `gpu-intel-compute` — compute runtime + level-zero
- `gpu-intel-media` — media driver + iHD VAAPI
- `gpu-intel-vulkan` — common + media + vulkan backend
- `gpu-intel-xe` — generic xe driver force-probe support
- `gpu-intel-hd-615` — Kaby Lake HD 615 (no Vulkan)
- `gpu-intel-arc-a770`, `gpu-intel-arc-a770-i915`

Model modules read `canix-toolbelt.hardware.gpu.profile`, e.g. `"intel-arc-a770-xe"` or `"intel-arc-a770-i915"`.
`gpu-switcheroo` supplies the switcheroo-control service and custom build.

## Stability

The code ran for months in Canix without churn. The module API aims for stability; commits flag breaking option renames.

## License

MIT
