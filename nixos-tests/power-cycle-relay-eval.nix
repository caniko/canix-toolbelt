{pkgs}: let
  inherit (pkgs) lib;
  evaluate = settings:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      pkgs = builtins.removeAttrs pkgs ["canix"];
      system = null;
      modules = [
        ../modules/nixos/services/power-cycle-relay.nix
        {canix-toolbelt.services.power-cycle-relay = settings;}
      ];
    }).config;
  enabled = evaluate {
    enable = true;
    haTokenFile = "/run/secrets/ha";
    targets.desktop.entityId = "switch.desktop";
  };
  override = evaluate {
    enable = true;
    command = "/run/current-system/sw/bin/cycle %n";
    targets.desktop = {};
  };
  service = enabled.systemd.services.power-cycle-desktop.serviceConfig;
  custom = override.systemd.services.power-cycle-desktop.serviceConfig;
in
  assert !((evaluate {}).systemd.services ? power-cycle-desktop);
  assert enabled.canix-toolbelt.services.power-cycle-relay.offDurationSeconds == 10;
  assert service.Type == "oneshot";
  assert service.LoadCredential == ["ha-token:/run/secrets/ha"];
  assert lib.hasSuffix " --variable token@%d/ha-token" service.ExecStart;
  assert !(lib.hasInfix "/bin/canix" service.ExecStart);
  assert custom.ExecStart == "/run/current-system/sw/bin/cycle %n";
  assert !(custom ? LoadCredential);
    pkgs.writeText "power-cycle-relay-eval" service.ExecStart
