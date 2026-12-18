{pkgs}: let
  evaluate = vectorLogs:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      inherit pkgs;
      system = null;
      modules = [
        ../modules/nixos/services/caddy-vector-logs.nix
        {
          canix-toolbelt.services.caddy = {
            enable = true;
            servers.public = {
              listen = [":443"];
              routes = [
                {
                  match = [{host = ["app.example.test"];}];
                  handle = [
                    {
                      handler = "static_response";
                      body = "ok";
                    }
                  ];
                }
              ];
            };
            inherit vectorLogs;
          };
        }
      ];
    }).config;

  disabled = evaluate {enable = false;};
  enabledStderr = evaluate {
    enable = true;
    accessAddress = "127.0.0.1:25140";
    errorAddress = "127.0.0.1:25141";
    dialTimeout = "2s";
    nonAccessFileOutput = "stderr";
    vectorUnit = "vector-custom.service";
  };
  enabledErrorAddr = evaluate {
    enable = true;
    accessAddress = "unix//run/vector/caddy-access.sock";
    errorAddress = "unix//run/vector/caddy-error.sock";
    nonAccessFileOutput = "errorAddress";
  };
in
  assert !(builtins.elem "vector.service" (disabled.systemd.services.caddy.wants or []));
  assert builtins.elem "vector-custom.service" enabledStderr.systemd.services.caddy.wants;
  assert builtins.elem "vector-custom.service" enabledStderr.systemd.services.caddy.after;
  assert enabledStderr.canix-toolbelt.activation.contracts.caddyVectorLogs.enabled;
    pkgs.runCommand "caddy-vector-logs-eval" {nativeBuildInputs = [pkgs.jq];} ''
      jq -e '
        .logging.logs.app.writer == {
          output: "net",
          address: "127.0.0.1:25140",
          dial_timeout: "2s",
          soft_start: true
        }
        and .logging.logs["app-error"].writer == {
          output: "net",
          address: "127.0.0.1:25141",
          dial_timeout: "2s",
          soft_start: true
        }
        and .logging.logs.other.writer == {
          output: "net",
          address: "127.0.0.1:25140",
          dial_timeout: "2s",
          soft_start: true
        }
        and .logging.logs.admin.writer == {output: "stderr"}
        and .logging.logs.default.writer == {output: "stderr"}
      ' ${enabledStderr.environment.etc."caddy/caddy_config".source} >/dev/null

      jq -e '
        .logging.logs.app.writer.address == "unix//run/vector/caddy-access.sock"
        and .logging.logs["app-error"].writer.address == "unix//run/vector/caddy-error.sock"
        and .logging.logs.admin.writer == {
          output: "net",
          address: "unix//run/vector/caddy-error.sock",
          dial_timeout: "1s",
          soft_start: true
        }
      ' ${enabledErrorAddr.environment.etc."caddy/caddy_config".source} >/dev/null

      touch "$out"
    ''
