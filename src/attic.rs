//! Attic credentials and signing-key diagnostics without a live cache connection.

/// Unverified JWT claims and clock-based diagnostics, never authentication.
pub mod jwt {
    pub use harbor_cache::jwt::{
        JwtPayload, JwtStatus, decode_payload, format_duration, format_timestamp, status,
    };
}

/// Default marker text expected in Attic post-build hooks that guard against
/// publishing zero-byte kernel modules.
pub const DEFAULT_ZERO_BYTE_KMOD_GUARD_MARKER: &str =
    "refusing to publish — zero-byte kernel modules";

/// Parsed server entry from an Attic client `config.toml`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AtticServerConfig {
    /// Server alias selected from `default-server` or caller override.
    pub server: String,
    /// Configured server endpoint URL, if present.
    pub endpoint: Option<String>,
    /// Configured server JWT token, if present.
    pub token: Option<String>,
}

/// Parse an Attic client `config.toml` and select either `server_override` or
/// `default-server`.
///
/// Returns `Ok(None)` when the config has no matching server entry. Parse
/// errors avoid quoting input text so credentials never leak into error output.
pub fn parse_attic_config(
    raw: &str,
    server_override: Option<&str>,
) -> anyhow::Result<Option<AtticServerConfig>> {
    let doc = raw
        .parse::<toml_edit::DocumentMut>()
        .map_err(|_| anyhow::anyhow!("invalid Attic TOML"))?;
    let Some(server) = server_override.map(str::to_owned).or_else(|| {
        doc.get("default-server")
            .and_then(|v| v.as_str())
            .map(str::to_owned)
    }) else {
        return Ok(None);
    };
    let Some(servers) = doc.get("servers").and_then(|v| v.as_table_like()) else {
        return Ok(None);
    };
    let Some(entry) = servers.get(&server).and_then(|v| v.as_table_like()) else {
        return Ok(None);
    };
    let endpoint = entry
        .get("endpoint")
        .and_then(|v| v.as_str())
        .map(str::to_owned);
    let token = entry
        .get("token")
        .and_then(|v| v.as_str())
        .map(str::to_owned);
    Ok(Some(AtticServerConfig {
        server,
        endpoint,
        token,
    }))
}

/// Read and parse an Attic client `config.toml` at `path`.
///
/// Returns `Ok(None)` if `path` does not exist or has no matching server block.
pub fn read_attic_config_at(
    path: &std::path::Path,
    server_override: Option<&str>,
) -> anyhow::Result<Option<AtticServerConfig>> {
    use anyhow::Context;
    let raw = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(err).with_context(|| format!("read {}", path.display())),
    };
    parse_attic_config(&raw, server_override)
        .map_err(|_| anyhow::anyhow!("invalid Attic TOML in {}", path.display()))
}

/// Parse `Key: Value` lines from `attic cache info` output.
pub fn parse_attic_info(stdout: &str) -> std::collections::BTreeMap<String, String> {
    stdout
        .lines()
        .filter_map(|line| line.split_once(':'))
        .map(|(k, v)| (k.trim().to_string(), v.trim().to_string()))
        .collect()
}

/// Extract a standalone JWT-shaped token line (40+ URL-safe characters from
/// `[A-Za-z0-9_.-]`) from arbitrary command output.
pub fn parse_token_line(text: &str) -> Option<String> {
    text.lines().find_map(|line| {
        let trimmed = line.trim();
        let valid_chars = trimmed
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'-'));
        (trimmed.len() >= 40 && valid_chars).then(|| trimmed.to_owned())
    })
}

/// Classification of a Nix `post-build-hook` zero-byte kernel-module guard audit.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PostBuildHookGuardStatus {
    /// No `post-build-hook` is configured in `nix.conf` (explicit publication only).
    NoHookConfigured,
    /// Configured hook exists and contains both the guard marker and the `find` scan.
    Guarded,
    /// Configured hook contains the guard marker, but the `find`/`*.ko`/`-size 0` expression looks altered.
    MarkerOnlyAlteredScan,
    /// Configured hook exists but does not contain the expected guard marker.
    MissingGuard,
    /// `post-build-hook` points to a missing or empty path.
    MissingHookFile,
    /// `nix.conf` or the hook file could not be read.
    ReadError(String),
}

/// Structured inspection result for [`inspect_post_build_hook`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PostBuildHookInspection {
    /// High-level audit status.
    pub status: PostBuildHookGuardStatus,
    /// Raw `post-build-hook = ...` line from `nix.conf`, if present.
    pub hook_line: Option<String>,
    /// Resolved hook path, if configured.
    pub hook_path: Option<std::path::PathBuf>,
    /// Whether the configured guard marker string was present.
    pub has_guard_marker: bool,
    /// Whether the hook invokes `find` over `*.ko` files.
    pub scans_ko_files: bool,
    /// Whether the hook checks `-size 0`.
    pub scans_size_zero: bool,
}

/// Inspect a Nix configuration file's `post-build-hook` for the zero-byte
/// kernel-module guard without running Nix or contacting a cache server.
pub fn inspect_post_build_hook(
    nix_conf: &std::path::Path,
    guard_marker: &str,
) -> PostBuildHookInspection {
    let conf = match std::fs::read_to_string(nix_conf) {
        Ok(s) => s,
        Err(err) => {
            return PostBuildHookInspection {
                status: PostBuildHookGuardStatus::ReadError(format!(
                    "failed to read {}: {err}",
                    nix_conf.display()
                )),
                hook_line: None,
                hook_path: None,
                has_guard_marker: false,
                scans_ko_files: false,
                scans_size_zero: false,
            };
        }
    };
    let hook_line = conf
        .lines()
        .map(str::trim)
        .find(|line| line.starts_with("post-build-hook"))
        .map(str::to_string);
    let Some(hook_line) = hook_line else {
        return PostBuildHookInspection {
            status: PostBuildHookGuardStatus::NoHookConfigured,
            hook_line: None,
            hook_path: None,
            has_guard_marker: false,
            scans_ko_files: false,
            scans_size_zero: false,
        };
    };
    let hook_path: std::path::PathBuf = hook_line
        .split_once('=')
        .map(|(_, value)| value.trim().to_string())
        .unwrap_or_default()
        .into();
    if hook_path.as_os_str().is_empty() || !hook_path.exists() {
        return PostBuildHookInspection {
            status: PostBuildHookGuardStatus::MissingHookFile,
            hook_line: Some(hook_line),
            hook_path: Some(hook_path),
            has_guard_marker: false,
            scans_ko_files: false,
            scans_size_zero: false,
        };
    }
    let body = match std::fs::read_to_string(&hook_path) {
        Ok(s) => s,
        Err(err) => {
            return PostBuildHookInspection {
                status: PostBuildHookGuardStatus::ReadError(format!(
                    "failed to read {}: {err}",
                    hook_path.display()
                )),
                hook_line: Some(hook_line),
                hook_path: Some(hook_path),
                has_guard_marker: false,
                scans_ko_files: false,
                scans_size_zero: false,
            };
        }
    };
    let has_guard_marker = body.contains(guard_marker);
    let scans_ko_files = body.contains("find") && body.contains("*.ko");
    let scans_size_zero = body.contains("-size 0");
    let status = if !has_guard_marker {
        PostBuildHookGuardStatus::MissingGuard
    } else if !scans_ko_files || !scans_size_zero {
        PostBuildHookGuardStatus::MarkerOnlyAlteredScan
    } else {
        PostBuildHookGuardStatus::Guarded
    };
    PostBuildHookInspection {
        status,
        hook_line: Some(hook_line),
        hook_path: Some(hook_path),
        has_guard_marker,
        scans_ko_files,
        scans_size_zero,
    }
}

/// Comparison of the live signing key with the declared keys.
#[derive(Debug, PartialEq, Eq)]
pub struct PublicKeyDrift<'a> {
    /// Whether the exact live key is present.
    pub live_declared: bool,
    /// Nonmatching keys with the same cache prefix.
    pub stale_same_cache: Vec<&'a str>,
    /// Nonmatching keys for other caches.
    pub unrelated: Vec<&'a str>,
}

impl<'a> PublicKeyDrift<'a> {
    /// Compare keys without querying Attic or interpreting unrelated keys as drift.
    pub fn compare(live_key: &str, declared: impl IntoIterator<Item = &'a str>) -> Self {
        let cache = live_key.split_once(':').map(|(cache, _)| cache);
        let mut drift = Self {
            live_declared: false,
            stale_same_cache: Vec::new(),
            unrelated: Vec::new(),
        };
        for key in declared {
            if key == live_key {
                drift.live_declared = true;
            } else if cache.is_none_or(|cache| {
                key.split_once(':')
                    .is_some_and(|(prefix, _)| prefix == cache)
            }) {
                drift.stale_same_cache.push(key);
            } else {
                drift.unrelated.push(key);
            }
        }
        drift
    }

    /// A missing live key takes precedence over stale-key warnings.
    pub fn status(&self) -> PublicKeyStatus {
        if !self.live_declared {
            PublicKeyStatus::Missing
        } else if !self.stale_same_cache.is_empty() {
            PublicKeyStatus::Stale
        } else {
            PublicKeyStatus::Clean
        }
    }
}

/// Result of comparing the declared keys to the live cache key.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PublicKeyStatus {
    /// The live key is declared with no stale keys for this cache.
    Clean,
    /// The live key is declared, but stale keys for this cache remain.
    Stale,
    /// The live key is not declared.
    Missing,
}

/// Write an Attic token atomically with mode `0600`.
///
/// Preserve comments, other servers, the current default, and the existing
/// endpoint. Use `endpoint` when the server has no endpoint yet.
#[cfg(unix)]
pub fn attic_login_at(
    path: &std::path::Path,
    server: &str,
    endpoint: &str,
    token: &str,
) -> anyhow::Result<()> {
    use anyhow::{Context, ensure};
    use std::{fs, io};
    use toml_edit::{DocumentMut, InlineTable, Item, Table, Value, value};

    ensure!(!server.trim().is_empty(), "Attic server name is empty");
    ensure!(
        !token.trim().is_empty(),
        "refusing to write an empty Attic token"
    );
    let raw = match fs::read_to_string(path) {
        Ok(text) => text,
        Err(error) if error.kind() == io::ErrorKind::NotFound => String::new(),
        Err(error) => return Err(error).with_context(|| format!("read {}", path.display())),
    };
    // A TOML parse error can quote the input, including credentials.
    let mut doc = raw
        .parse::<DocumentMut>()
        .map_err(|_| anyhow::anyhow!("invalid Attic TOML in {}", path.display()))?;
    if doc.get("default-server").is_none() {
        doc["default-server"] = value(server);
    }
    let servers = doc.entry("servers").or_insert_with(|| {
        let mut table = Table::new();
        table.set_implicit(true);
        Item::Table(table)
    });
    let inline = servers.is_inline_table();
    let servers = servers
        .as_table_like_mut()
        .context("Attic servers entry is not a table")?;
    let target = servers
        .entry(server)
        .or_insert_with(|| {
            if inline {
                Item::Value(Value::InlineTable(InlineTable::new()))
            } else {
                Item::Table(Table::new())
            }
        })
        .as_table_like_mut()
        .context("Attic server entry is not a table")?;
    if target.get("endpoint").is_none() {
        target.insert("endpoint", value(endpoint));
    }
    if let Some(item) = target.get_mut("token") {
        let old = item
            .as_value()
            .context("Attic token entry is not a value")?;
        let mut new = Value::from(token);
        *new.decor_mut() = old.decor().clone();
        *item = Item::Value(new);
    } else {
        target.insert("token", value(token));
    }
    nix_manager_core::fs::atomic_write_0600(path, doc.to_string().as_bytes())
}

#[cfg(test)]
mod tests {
    use super::{jwt::*, *};
    use std::time::Duration;

    #[test]
    fn jwt_claims_are_only_clock_diagnostics() {
        let jwt = "header.eyJleHAiOjEyMCwibmJmIjo2MCwic3ViIjoiY2FjaGUiLCJodHRwczovL2p3dC5hdHRpYy5ycy92MSI6e319.not-a-signature";
        let claims = decode_payload(jwt).unwrap();
        let minute = Duration::from_secs(60);
        assert_eq!(claims.sub, "cache");
        assert_eq!(status(&claims, 0), JwtStatus::NotYetValid { in_: minute });
        assert_eq!(status(&claims, 60), JwtStatus::Valid { expires_in: minute });
        assert_eq!(status(&claims, 180), JwtStatus::Expired { ago: minute });
        assert_eq!(format_duration(minute), "1 min");
        assert_eq!(format_timestamp(claims.exp), "1970-01-01 00:02:00 UTC");
        assert!(decode_payload("malformed").is_err());
    }

    #[test]
    fn reports_missing_stale_and_unrelated_keys_separately() {
        use PublicKeyStatus::{Clean, Missing, Stale};
        assert_eq!(PublicKeyDrift::compare("x:new", ["x:new"]).status(), Clean);
        let drift = PublicKeyDrift::compare("x:new", ["x:old", "xy:other"]);
        assert_eq!(drift.status(), Missing);
        assert_eq!(drift.stale_same_cache, ["x:old"]);
        assert_eq!(drift.unrelated, ["xy:other"]);
        assert_eq!(
            PublicKeyDrift::compare("x:new", ["x:new", "x:old"]).status(),
            Stale
        );
        assert_eq!(
            PublicKeyDrift::compare("x:new", ["x:new", "xy:other"]).status(),
            Clean
        );
    }

    #[cfg(unix)]
    #[test]
    fn login_creates_a_private_file_and_edits_only_selected_credentials() {
        use std::{fs, os::unix::fs::PermissionsExt};

        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("attic/config.toml");
        attic_login_at(&path, "first.cache", "https://first.example", "first").unwrap();
        assert!(
            fs::read_to_string(&path)
                .unwrap()
                .contains(r#"[servers."first.cache"]"#)
        );
        assert_eq!(
            fs::metadata(&path).unwrap().permissions().mode() & 0o777,
            0o600
        );
        let before = "# file comment\n\
            default-server = 'other'\n\
            [servers.other]\n\
            endpoint = 'https://other.example'\n\
            token = 'keep'\n\
            # selected server\n\
            [servers.local]\n\
            endpoint = 'https://local.example' # keep endpoint\n\
            token  =  'old' # keep token comment\n";
        fs::write(&path, before).unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).unwrap();
        attic_login_at(&path, "local", "https://unused.example", "new").unwrap();
        let after = fs::read_to_string(&path).unwrap();
        assert_eq!(after, before.replace("'old'", "\"new\""));
        assert_eq!(
            fs::metadata(&path).unwrap().permissions().mode() & 0o777,
            0o600
        );
        assert!(attic_login_at(&path, "local", "", " ").is_err());
        assert_eq!(fs::read_to_string(&path).unwrap(), after);
    }

    #[cfg(unix)]
    #[test]
    fn login_inserts_into_inline_servers_and_never_exposes_parse_input() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("config.toml");
        std::fs::write(
            &path,
            "servers = { existing = { token = 'keep' } } # note\n",
        )
        .unwrap();
        attic_login_at(&path, "local", "https://local.example", "new").unwrap();
        let edited = std::fs::read_to_string(&path).unwrap();
        let doc: toml_edit::DocumentMut = edited.parse().unwrap();
        assert_eq!(doc["servers"]["existing"]["token"].as_str(), Some("keep"));
        assert_eq!(doc["servers"]["local"]["token"].as_str(), Some("new"));
        assert!(edited.contains("# note"));
        let invalid = "token = 'private token\n";
        std::fs::write(&path, invalid).unwrap();
        let error = attic_login_at(&path, "local", "", "new").unwrap_err();
        assert!(!format!("{error:#}").contains("private token"));
        assert_eq!(std::fs::read_to_string(&path).unwrap(), invalid);
    }

    #[test]
    fn parses_attic_config_info_tokens_and_post_build_hook_guard() {
        let raw = "default-server = \"main\"\n[servers.main]\nendpoint = \"https://cache.example.test\"\ntoken = \"tok\"\n";
        let parsed = parse_attic_config(raw, None).unwrap().unwrap();
        assert_eq!(parsed.server, "main");
        assert_eq!(
            parsed.endpoint.as_deref(),
            Some("https://cache.example.test")
        );
        assert_eq!(parsed.token.as_deref(), Some("tok"));

        let info = parse_attic_info("Public Key: team:AAA=\nStore Directory: /nix/store\n");
        assert_eq!(
            info.get("Public Key").map(String::as_str),
            Some("team:AAA=")
        );

        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0.signature_payload_here_123456";
        assert_eq!(
            parse_token_line(&format!("info line\n{jwt}\n")).as_deref(),
            Some(jwt)
        );

        let dir = tempfile::tempdir().unwrap();
        let nix_conf = dir.path().join("nix.conf");
        std::fs::write(&nix_conf, "substituters = https://cache.example.test\n").unwrap();
        assert_eq!(
            inspect_post_build_hook(&nix_conf, DEFAULT_ZERO_BYTE_KMOD_GUARD_MARKER).status,
            PostBuildHookGuardStatus::NoHookConfigured
        );

        let hook = dir.path().join("hook.sh");
        std::fs::write(
            &hook,
            format!(
                "#!/bin/sh\nfind \"$p\" -name '*.ko*' -size 0\necho '{DEFAULT_ZERO_BYTE_KMOD_GUARD_MARKER}'\n"
            ),
        )
        .unwrap();
        std::fs::write(&nix_conf, format!("post-build-hook = {}\n", hook.display())).unwrap();
        let inspected = inspect_post_build_hook(&nix_conf, DEFAULT_ZERO_BYTE_KMOD_GUARD_MARKER);
        assert_eq!(inspected.status, PostBuildHookGuardStatus::Guarded);
        assert!(
            inspected.has_guard_marker && inspected.scans_ko_files && inspected.scans_size_zero
        );
    }
}
