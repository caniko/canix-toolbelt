# Hardware-key pinentry

`homeModules.pinentry` routes GPG/OpenPGP and rage/age-plugin prompts by caller
context. Enable each integration explicitly:

```nix
{
  imports = [inputs.canix-toolbelt.homeModules.pinentry];
  programs.zellij.package = inputs.canix-toolbelt.lib.pinentry.mkZellij {inherit pkgs;};
  canix-toolbelt.pinentry = {
    enable = true;
    gpgIntegration = true;
    rageIntegration = true;
    zellij = config.programs.zellij.package;
  };
}
```

| Request | Prompt |
| --- | --- |
| Zellij, including SSH | Pinned floating `Hardware key PIN` pane near the originating pane |
| Local graphical caller outside Zellij | Qt |
| SSH outside Zellij | Requesting terminal |
| Headless | Terminal; fails when no interactive terminal is usable |
| Desktop or headless with `peers`, local seat locked or absent | The first peer whose seat is in use (below) |

Requires Linux and Zellij 0.45+. Live Zellij coordinates override inherited
desktop markers. Hooks and wrapped `gpg`/`gpg2` classify requests in Rust.
GPG forwards `PINENTRY_USER_DATA`; the shared agent uses only per-request
metadata, not startup SSH or Zellij state. Direct clients keep their display. GnuPG
carries a hex-encoded desktop snapshot: display, Wayland socket, Xauthority,
session type, runtime directory and Qt platform selector. The agent restores
it, clearing stale values. Local requests never use the systemd user manager's
environment in its place.
The GPG wrapper captures open terminals, including virtual consoles and serial
TTYs, checking stderr/stdout if stdin is piped. Hooks honor Home Manager's
per-shell toggles.

### Zellij client and server package

`lib.pinentry.mkZellij {inherit pkgs;}` and
`packages.<system>.canix-toolbelt-zellij` share the cleanup patch used by
standalone pinentry and the Home Manager default. Explicit
`canix-toolbelt.pinentry.zellij` overrides it. Set it to
`config.programs.zellij.package` to match clients and server. Running sessions
keep their server binary until restarted by the owner.

Zellij `0.45.0` and `0.45.1` remove clients twice: in connection-status or
normal CLI-exit handlers, then in the route-loop epilogue. Reusing the lowest
free ID lets delayed cleanup close a newer connection. The patch leaves removal
to the epilogue. The helper rejects unreviewed versions; review cleanup before
adding one, or pass an explicitly verified replacement.

Upstream source:
[connection status](https://github.com/zellij-org/zellij/blob/efd8fd5a89a20c07a111d248ad7fce53848d2c18/zellij-server/src/lib.rs#L1616),
[CLI exit and route epilogue](https://github.com/zellij-org/zellij/blob/efd8fd5a89a20c07a111d248ad7fce53848d2c18/zellij-server/src/route.rs#L2676).

`canix-pinentry-v1:zellij:<pane>:<session>`, `:desktop` and `:tty` stay
compatible. Background clients without live Zellij coordinates can forward
the origin marker. Session names may contain colons. Legacy desktop markers
keep GnuPG's X11 forwarding. Wrapped GnuPG and rage take profile precedence
over raw installations.

## Remote seats

To prompt on another host while using the requesting host's hardware key,
list commands that reach peer routers:

```nix
canix-toolbelt.pinentry.peers = [
  ["ssh" "-o" "BatchMode=yes" "-o" "ConnectTimeout=3" "-o" "ServerAliveInterval=10" "-S" "none" "me@laptop" "--" "canix-toolbelt-pinentry"]
];
```

Home Manager writes `$XDG_CONFIG_HOME/canix-toolbelt/pinentry-peers` and puts
`canix-toolbelt-pinentry` on the login PATH. The router appends `--serve`.
Keep commands in the foreground: decline kills the process group, which SSH
`ControlPersist` escapes. Disable multiplexing with `-S none`
(`ControlPath=none`). `ServerAliveInterval` ends forwarding if a peer suspends;
otherwise the single-prompt agent waits for TCP. Peer authentication must not
need the same key unlocked (e.g. gpg-agent SSH support), or forwarding deadlocks.

Only desktop and `canix-pinentry-v1:headless` (no display or terminal)
requests use peers. Zellij and terminal prompts stay at origin. A seat is in
use if the user's logind display session is local, active and unlocked and,
on Wayland, `wlopm` doesn't report all outputs off. The locker must maintain
`LockedHint`.

| Local seat | Desktop request | Headless request |
| --- | --- | --- |
| In use | Local Qt | Local prompt as a peer would show it |
| Locked, display off, absent or unknown | First peer in use, else local Qt | First peer in use, else terminal |

Peers show Qt over apps on their user manager's display, or float a PIN
pane beside an attached Zellij client's focused pane if no display exists.
Zellij doesn't report client origin, so SSH attachments count. Unreachable,
locked or powered-off peers decline before Assuan `OK`. Any other first line
(e.g. a login banner) declines too. No greeting within 20 seconds stops and
skips the peer. The next peer gets the untouched request. Served requests aren't
forwarded again. All seat prompts stop one second after the requester stream
closes (including agent timeout). Backends die with the router because
gpg-agent signals only the router to cancel.

Forwarded Assuan carries the PIN over the peer command to the requesting agent
and card. The peer replaces `ttyname`, `display`, `xauthority`, `touch-file`,
`parent-wid` and `allow-external-password-cache` with `NOP` to preserve
request/reply pairing, drop requester-only paths and keep the peer keyring out.
The requester prefixes `SETDESC` with `Request from <host>` if the line fits
Assuan's 1000 bytes. Cards can show the same holder; a wrong PIN costs a retry.
Anyone who can run the peer command can show a PIN dialog and receive its
input. Restrict it to the user's own SSH identity.

## Packaged callers

Home Manager alone can't change packaged applications' binaries. Use the
shared helpers for each caller:

```nix
let
  prompts = inputs.canix-toolbelt.lib.pinentry.mkPackages {inherit pkgs;};
in {
  # GPG plus request-context capture, and rage plus both pinentry lookup paths.
  runtimeInputs = [prompts.gpg prompts.rage];
}
```

`lib.pinentry.mkRage {inherit pkgs;}` builds only wrapped rage.
Pass `agePackage = p: inputs.canix-toolbelt.lib.pinentry.mkRage {pkgs = p;};`
to agenix-rekey's `configure`. The wrapper sets `PINENTRY_PROGRAM` for secrets
and puts `pinentry` first on its search path for confirmations, both scoped to
the command. Standalone FIDO2 credential generation uses the plugin's terminal UI.

## Protocol and lifecycle

The private mode-0700 directory/mode-0600 socket carries only the popup's owned
PTY and holds the pane open. The router redirects `OPTION ttyname`, including
rage's `/dev/tty`, to that PTY. PIN-bearing Assuan stdout goes straight to the
caller. PIN input is hidden and never enters the socket, argv, logs or temp files.

Startup has one ten-second deadline. Only Zellij's exact pre-dispatch
`There is no active session!` discovery error permits up to three launch
attempts, 100 ms apart, before any pane helper connects. Never replay other
failures or successes. Startup failure can fall back to the requesting
terminal only before consuming Assuan input. Close or timeout of an active
prompt ends the request without fallback or another prompt. Diagnostics stay
off Assuan stdout in a private mode-0600 file removed with the runtime directory.

## Qualification

Production outputs `canix-toolbelt-pinentry` and `rage-pinentry` run installed
integration tests: disposable GnuPG signing, real Qt/Xvfb and Zellij, SSH and
headless routing, transient discovery recovery, bounded startup fallback,
post-dispatch no-replay, cancellation, timeout, concurrency and cleanup.
Disposable age protocol fixture `age-plugin-fido2-hmac` tests real rage
confirmation and secret callbacks over piped stdin/stdout with test-only
plaintext key stanzas.
`checks.<system>.pinentry-home-eval` covers opt-in Home Manager composition.

Verify physical OpenPGP/FIDO2 with the operator's token after activation.
Consumers own card PIN caching/FORCESIG and secret identity policy.
