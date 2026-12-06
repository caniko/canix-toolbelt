# Recoverable deployment units

`nixosModules.recoverable-deployment` and `homeModules.recoverable-deployment`
install fixed owner-side service, timer and path units and policy paths. Fleetix
owns the Rust worker and transaction state machine. Consumers own fleet
inventory, allowed effects, trusted verifiers, health checks and application recovery.

Off by default: no units, state directories or assertions until `enable = true`.
`package` has no default or older-package fallback. Explicitly select a package
that supplies `fleetix-deploy`, which Fleetix builds with `deployment-cli`.

## CLI contract

The installed policy is the only privileged input, fixed at build time:

```text
${package}/bin/fleetix-deploy run --policy POLICY --request REQUEST
${package}/bin/fleetix-deploy recover --policy POLICY
```

The writable, untrusted request can nominate a candidate, not supply commands,
privilege, health checks, a verifier or approval. Only installed policy supplies
the mandatory verifier and health command. Unknown, malformed or unadmitted
requests fail closed.

## Policy schema

The rendered policy uses Fleetix's camelCase JSON schema:

| Key | Value |
| --- | --- |
| `version` | `1` |
| `target` | Deployment target slug |
| `backend` | `nixos` or `home-manager` |
| `stateRoot` | Absolute private persistent state directory |
| `lockPath` | Absolute shared activation-lock anchor |
| `profilePath` | `/nix/var/nix/profiles/system`, or the Home Manager profile |
| `currentSystemPath` | `/run/current-system`, or the Home Manager profile |
| `nixStore` | Absolute `nix-store` executable |
| `nixEnv` | Absolute `nix-env` executable |
| `admissionCommand` | Absolute trusted verifier argv |
| `healthCommand` | Absolute trusted health argv |
| `commandTimeoutSeconds` | `1..3600` |
| `healthTimeoutSeconds` | `1..3600` |
| `healthIntervalSeconds` | `1..3600` |

Policy has no self-declared approval field. A trusted verifier receipt binds
admission to the plan, target, backend, candidate, observed previous
generations, request digest and expiry. The store policy is world-readable:
keep credentials in verifier- or health-owned files, never in argv.

NixOS fixes `profilePath = /nix/var/nix/profiles/system` and
`currentSystemPath = /run/current-system`. Home Manager fixes both to
`~/.local/state/nix/profiles/home-manager` so the worker observes what it restores.

## NixOS

```nix
services.recoverable-deployment.deployments.atlas = {
  enable = true;
  package = inputs.fleetix.packages.${pkgs.system}.fleetix-deploy;
  requestPath = "/var/lib/fleetix/requests/atlas.json";
  admissionCommand = ["${myAdmissionPackage}/bin/admit"];
  healthCommand = ["${myHealthPackage}/bin/check"];
};
```

Supply qualified `myAdmissionPackage` and `myHealthPackage` packages, not
permissive verifier stubs.

Defaults:

- state root: `/var/lib/fleetix/deployment/<name>`; the worker checks ownership
  and creates it `0700`. The module never garbage-collects, prunes old
  policy/worker roots or removes persistent state;
- lock: `/run/lock/fleetix-deployment.lock`; set `lockPath` to the Canix legacy
  lock if other activation frontends use it;
- command and health timeouts: 30 seconds each; health interval:
  5 seconds.

The target-owned run service is `Type=oneshot`, not a terminal session, with
no automatic service restart. `KillMode=control-group` bounds the entire
activation tree. It keeps the ordinary root environment for NixOS activation
and Home Manager writes, without sandboxing that blocks `/etc`, `/run`, `/nix`
or profile writes. Unit changes don't restart NixOS workers: the transaction
finishes under its retained policy; the next invocation uses the new unit.

`TimeoutStartSec` is

```text
max(7200, 16 * commandTimeoutSeconds + 3 * healthTimeoutSeconds + 180)
```

to allow trial activation, health checks, commit and several restoration
commands. The floor keeps the default two-hour activation budget.

Deployment names are lowercase alphanumeric/hyphen slugs: no leading/trailing
hyphen or reserved `-recover` suffix. Enabled `atlas` units:

- `recoverable-deployment-atlas.service` — run request;
- `recoverable-deployment-atlas-recover.service` — recover unsettled
  transactions;
- `recoverable-deployment-atlas.path` — optional `PathChanged` watch;
- `recoverable-deployment-atlas.timer` — optional queued-request boot trigger;
- `recoverable-deployment-atlas-recover.timer` — bounded periodic recovery.

The default path unit reacts to changes, not continued existence; disable it
with `watchRequest = false`. `ConditionPathExists` gates queued requests at
startup. Write requests atomically with a new attempt ID, never in the Nix
store. You can still start the run service explicitly.

Only activation-lock contention (exit 75) schedules a run retry after 30
seconds. For recovery, 75 defers the scan without failing the unit or certifying
restoration; the timer retries. Other recovery failures fail the unit. Denied,
invalid, unsafe or restored requests do not loop.

Recovery is independent of the terminal. The run service sets
`OnFailure=recoverable-deployment-atlas-recover.service`; the recovery timer
sets `OnBootSec=30s` and `OnUnitInactiveSec=60s`. After boot or `OnFailure`
contention, the next interval retries the same fixed-policy worker. The timer
triggers a bounded oneshot, not a daemon. Recovery skips completed transactions.
For an unsettled transaction, it may reset the system profile and activate the
previous generation.

With `watchRequest` enabled, queued requests get a separate boot-only timer.
`multi-user.target` wants neither NixOS worker: the switcher starts active
targets and would wait on its own activation oneshot.

The worker creates missing private state and lock anchors without changing
existing directory modes or replacing shared anchors. Provision custom lock
parents in their owning configuration. Never remove an anchor to resolve
contention; all host deployment frontends must share it.

## Activation without sudo

On NixOS, name existing users on the same deployment policy:

```nix
services.recoverable-deployment.deployments.atlas.requestUsers = ["can"];
```

With `requestUsers`, omit custom `requestPath` and keep the fixed watcher.
The module provisions `/var/lib/fleetix-requests/atlas/request.json` in a
root-owned, group-writable inbox for exactly those users. Membership changes
apply at next login.

Publish a complete versioned Fleetix request atomically; the watcher starts
the root worker. With `request.json` prepared, run these Nu commands without sudo:

```nu
let inbox = "/var/lib/fleetix-requests/atlas"
let pending = (^mktemp $"($inbox)/request.XXXXXXXX")
^install -m 0600 request.json $pending
^mv -T $pending $"($inbox)/request.json"
```

This grants **nomination**, not approval. The installed verifier must approve
the exact candidate and captured generations; health, retention and recovery
rules are unchanged. Users can't change policy, worker argv or private journal;
outsiders can't write the inbox. The module adds no sudo/polkit rule or general
`systemctl` activation rights. Empty `requestUsers` grants nothing and preserves
administrator-provisioned request paths.

Home Manager runs as its owner without sudo. Publish the same request in the
configured home inbox; its path unit starts the fixed-policy user worker.

## Home Manager

```nix
services.recoverable-deployment.deployments.atlas = {
  enable = true;
  package = inputs.fleetix.packages.${pkgs.system}.fleetix-deploy;
  requestPath = "${config.home.homeDirectory}/.local/state/fleetix-deployment/requests/atlas.json";
  admissionCommand = ["${myAdmissionPackage}/bin/admit"];
  healthCommand = ["${myHealthPackage}/bin/check"];
};
```

State and lock paths default under `~/.local/state/fleetix-deployment/`. The
worker creates missing state directories at `0700` and rejects unsafe ownership
or modes. Activation hooks don't chmod existing paths. The module asserts that
state, lock and request paths stay inside the user's home; user activation
never writes root-owned paths.

User units use the systemd default target, not a graphical target:

- `recoverable-deployment-atlas.service` has
  `OnFailure=recoverable-deployment-atlas-recover.service`;
- `recoverable-deployment-atlas-recover.service` is wanted by `default.target`;
- `recoverable-deployment-atlas-recover.timer` is wanted by `timers.target` and
  uses the same 30-second boot and 60-second inactive interval;
- `recoverable-deployment-atlas.path` is wanted by `paths.target` when
  `watchRequest = true`.

Use this backend for standalone Home Manager profiles at
`~/.local/state/nix/profiles/home-manager`. For integrated Home Manager with a
NixOS-managed per-user live profile, use NixOS or a separately reviewed policy.

## Authority and safe eligibility

The module installs units; it does not decide that a candidate is safe. The consumer's trusted
verifier must inspect the actual candidate and approve only configuration-only
effects compatible with the previous generation. Verify at least:

- the candidate's effects are configuration-only, with no acknowledged write
  loss and no unknown or consequential hooks;
- the schema and rollback path are compatible with the installed worker and
  previous generation;
- the previous version can still use any state the new version leaves behind;
- restoration targets are retained and observable, and the health command
  covers the deployed service and its dependencies.

Rollback restores managed configuration, not arbitrary data. Backups don't
authorize discarding acknowledged writes. The verifier must refuse database
upgrades, destructive migrations, secret rotation and recovery or authorization
substrate changes; use a separate qualified maintenance path. Reject unknown
effects and migrations by default; fail closed if observer or verifier is unavailable.

The module adds no passwordless sudo rule, polkit action, setuid helper,
`User=`/`DynamicUser=` switch or caller-selected command. NixOS activation runs
as root; Home Manager runs as the user. Privilege changes are out of scope.

## Evaluation test

`nixos-tests/recoverable-deployment-eval.nix` only evaluates. Dummy packages and
shell stubs supply command paths; it starts no worker, activates nothing and
writes no host state. It covers:

- disabled default and no units or directories;
- mandatory explicit package, admission verifier and health command;
- fixed policy arguments and backend/profile/current bindings;
- request path watch on and off;
- the fixed lock default, legacy lock customization and anchor preservation;
- root `OnFailure`, boot recover service and periodic timer linkage;
- the Home Manager activation, default-target user units and timer equivalents;
- absence of sudo or polkit escalation.

Pass `{inputs, pkgs}` in consumer checks. This is not live-worker or
live-activation qualification.
