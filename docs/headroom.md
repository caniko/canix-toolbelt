# Headroom coding-agent adapters

Import both `infernix.homeModules.headroom` and
`canix-toolbelt.homeModules.headroom`. Infernix owns the package, compression
service and Fleetix MCP registration; toolbelt wires client transports.

Enable `canix-toolbelt.headroom` with Infernix's `package`. For OpenCode,
`opencodeGateways` maps existing Jev gateway names to Infernix `{ url, unit }`
endpoints. `upstream` stays the client route key; `forwardUrl` only changes
Jev's next hop:

```text
OpenCode V2 -> Jev -> Headroom -> existing provider / Meridian
```

IDs, models, OAuth and API-key handling stay with the original provider.
The bundled Headroom V1 OpenCode plugin isn't installed.

`codex.enable` installs a higher-priority Codex launcher using the pinned
Headroom 0.40.0 session adapter at local `codex.port`. It execs `codex.package`
with process-local overrides, preserving provider IDs, custom-provider URLs
and `CODEX_HOME`. This selects embedded sessions without installing Codex,
retagging sessions, rewriting user config or managing the shared background
server. Fleetix owns MCP configuration. Use Infernix's patched 0.40.0 for
transport settings and exact API prefixes: upstream forces custom providers
onto WebSockets and ignores their selected upstream there.

`claude.enable` and `claude.endpoint` set `ANTHROPIC_BASE_URL`, keeping the
user's token and Infernix Claude wrapper. Point Headroom at the Infernix router,
not back at the client.

Disabling restores Jev's original upstreams and unwrapped Codex. New login
shells pick up the restored Claude environment.
