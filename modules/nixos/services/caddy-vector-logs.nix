# Parameterized Caddy access/error log socket rewriter for Vector.
#
# Rewrites Caddy's rendered JSON logging writers so access logs stream to
# `accessAddress`, error logs stream to `errorAddress`, and remaining file-based
# loggers either route to stderr or `errorAddress`. Keeps Caddy route/site
# definitions owned by the consuming host or module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  caddyCfg = config.canix-toolbelt.services.caddy;
  cfg = caddyCfg.vectorLogs;
  activation = import ../../../lib/activation.nix {inherit lib;};

  nonAccessWriterJson =
    if cfg.nonAccessFileOutput == "stderr"
    then ''{"output": "stderr"}''
    else ''
      {
        "output": "net",
        "address": $errorAddress,
        "dial_timeout": $dialTimeout,
        "soft_start": $softStart
      }
    '';

  rewrittenConfig = pkgs.runCommand "caddy-config-vector-log-writers" {} ''
    ${pkgs.jq}/bin/jq \
      --arg accessAddress ${lib.escapeShellArg cfg.accessAddress} \
      --arg errorAddress ${lib.escapeShellArg cfg.errorAddress} \
      --arg dialTimeout ${lib.escapeShellArg cfg.dialTimeout} \
      --argjson softStart ${
      if cfg.softStart
      then "true"
      else "false"
    } \
      '
        def access_logger:
          any((.include // [])[]; startswith("http.log.access."));

        .logging.logs |= with_entries(
          if (.value | access_logger) and ((.key | endswith("-error")) or (.value.level == "ERROR")) then
            .value.writer = {
              "output": "net",
              "address": $errorAddress,
              "dial_timeout": $dialTimeout,
              "soft_start": $softStart
            }
          elif (.value | access_logger) then
            .value.writer = {
              "output": "net",
              "address": $accessAddress,
              "dial_timeout": $dialTimeout,
              "soft_start": $softStart
            }
          elif ((.value.writer.output // "") == "file") then
            .value.writer = ${nonAccessWriterJson}
          else
            .
          end
        )
      ' ${config.services.caddy.configFile} > "$out"
  '';

  activationContract = activation.mkContract {
    name = "canix-toolbelt.services.caddy.vectorLogs";
    enabled = caddyCfg.enable && cfg.enable && cfg.activationContract.enable;
    requirements = {
      vector-log-sockets = {
        phase = "runtime";
        satisfied = false;
        summary = "Caddy log forwarding requires the configured Vector access and error log listeners.";
        producer = cfg.vectorUnit;
        recovery = "Start ${cfg.vectorUnit} with the matching log socket configuration, then restart caddy.service.";
        validation = "systemctl is-active ${lib.escapeShellArg cfg.vectorUnit}";
      };
    };
    artifacts = [];
    units = ["caddy.service"];
  };
in {
  imports = [
    ../activation-contracts.nix
    ./caddy-base.nix
  ];

  options.canix-toolbelt.services.caddy.vectorLogs = {
    enable = mkEnableOption "rewriting Caddy access/error JSON log writers to Vector sockets";

    accessAddress = mkOption {
      type = types.str;
      default = "127.0.0.1:15140";
      description = "Network or unix socket address for Caddy access log events streamed to Vector.";
    };

    errorAddress = mkOption {
      type = types.str;
      default = "127.0.0.1:15141";
      description = "Network or unix socket address for Caddy error log events streamed to Vector.";
    };

    dialTimeout = mkOption {
      type = types.str;
      default = "1s";
      description = "Dial timeout configured on rewritten Caddy net log writers.";
    };

    softStart = mkOption {
      type = types.bool;
      default = true;
      description = "Allow Caddy to start even if the Vector socket listener is not yet accepting connections.";
    };

    nonAccessFileOutput = mkOption {
      type = types.enum ["stderr" "errorAddress"];
      default = "stderr";
      description = "Destination for non-access file loggers (such as admin, tls, debug) when rewriting Caddy log writers.";
    };

    vectorUnit = mkOption {
      type = types.str;
      default = "vector.service";
      description = "Systemd unit providing the Vector log listener.";
    };

    activationContract.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Register a runtime activation contract for the Vector log listener dependency.";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.activationContract.enable {
      inherit (activationContract) assertions;
      canix-toolbelt.activation.contracts.caddyVectorLogs =
        lib.removeAttrs activationContract ["name" "assertions" "status" "declaredStatus"];
    })
    (lib.mkIf (caddyCfg.enable && cfg.enable) {
      environment.etc."caddy/caddy_config".source = lib.mkForce rewrittenConfig;

      systemd.services.caddy = {
        wants = [cfg.vectorUnit];
        after = [cfg.vectorUnit];
        restartTriggers = [rewrittenConfig];
      };
    })
  ];
}
