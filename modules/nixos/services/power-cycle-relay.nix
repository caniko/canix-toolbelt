{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.canix-toolbelt.services.power-cycle-relay;
  inherit (lib) mapAttrs' mkEnableOption mkIf mkOption types;

  mkPowerCycleScript = name: target: let
    # curl resolves variables as it parses each --expand-header.
    curl = ''${lib.getExe pkgs.curl} --disable "$@"'';
    switch = action:
      lib.escapeShellArgs [
        "--fail"
        "--silent"
        "--show-error"
        "--max-time"
        "30"
        "--expand-header"
        "Authorization: Bearer {{token:trim}}"
        "--json"
        (builtins.toJSON {entity_id = target.entityId;})
        "--globoff"
        "--url"
        "${lib.removeSuffix "/" cfg.haUrl}/api/services/switch/${action}"
      ];
  in
    pkgs.writeShellScript "power-cycle-${name}" ''
      set -eu
      ${curl} ${switch "turn_off"}
      ${lib.getExe' pkgs.coreutils "sleep"} ${toString cfg.offDurationSeconds}
      exec ${curl} ${switch "turn_on"}
    '';
in {
  options.canix-toolbelt.services.power-cycle-relay = {
    enable = mkEnableOption "remote power cycling via Home Assistant smart plugs";

    targets = mkOption {
      type = types.attrsOf (types.submodule {
        options.entityId = mkOption {
          type = types.str;
          description = "Home Assistant switch entity ID (e.g. switch.atlas_power)";
        };
      });
      default = {};
    };

    offDurationSeconds = mkOption {
      type = types.ints.positive;
      default = 10;
      description = "Seconds to leave the switch off before restoring power.";
    };

    command = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Override systemd ExecStart for each target instead of using Home Assistant. No HA credential is loaded.";
    };

    haUrl = mkOption {
      type = types.str;
      default = "http://127.0.0.1:8123";
      description = "Home Assistant API URL";
    };

    haTokenFile = mkOption {
      type = types.str;
      description = "Path to file containing HA long-lived access token";
    };
  };

  config = mkIf (cfg.enable && cfg.targets != {}) {
    systemd.services =
      mapAttrs' (name: target: {
        name = "power-cycle-${name}";
        value = {
          description = "Power cycle ${name}";
          serviceConfig = {
            Type = "oneshot";
            ExecStart =
              if cfg.command != null
              then cfg.command
              # Only systemd expands %d, not the shell script.
              else "${mkPowerCycleScript name target} --variable token@%d/ha-token";
            LoadCredential = mkIf (cfg.command == null) ["ha-token:${cfg.haTokenFile}"];
          };
        };
      })
      cfg.targets;
  };
}
