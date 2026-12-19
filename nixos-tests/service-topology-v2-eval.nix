{
  inputs,
  pkgs,
  ...
}: let
  inherit (pkgs) lib;
  inherit (import ./lib/eval-checks.nix {inherit pkgs;}) mkEvalCheck;

  reauthRoute = {
    match = {
      paths = [
        {
          type = "exact";
          value = "/reauth";
        }
      ];
      absentQueryParams = [];
    };
    action = {
      type = "proxy";
      endpoint = "stream";
    };
    authPolicy = "forward";
  };

  topology = {
    schemaVersion = 2;
    links.wg-home = {
      subnet = "198.51.100.0/24";
      port = 51820;
      endpointSubdomain = "wg";
    };
    hosts = {
      edge1 = {
        deviceType = "server";
        network = {
          lanIp = "192.0.2.11";
          lanInterface = "edge0";
        };
        links = {};
      };
      edge2 = {
        deviceType = "server";
        network = {
          lanIp = "192.0.2.12";
          lanInterface = "edge0";
        };
        links = {};
      };
      backend = {
        deviceType = "server";
        network = {
          lanIp = "192.0.2.30";
          lanInterface = "lan0";
        };
        links = {};
      };
      hub = {
        deviceType = "server";
        network = {
          lanIp = "192.0.2.40";
          lanInterface = "lan0";
        };
        links.wg-home = {
          address = "198.51.100.1";
          role = "server";
          publicKey = "hub-key";
        };
      };
    };
    domains = {
      zones = ["example.test"];
      managedZones = ["example.test"];
    };
    services = {
      endpoints = {
        local = {
          targetHost = "edge1";
          port = 8000;
          transport = "http";
          bind = "loopback";
        };
        app = {
          targetHost = "backend";
          port = 9000;
          transport = "https";
          bind = "loopback";
          remoteVia = "app-relay";
          tlsServerName = "app.internal";
        };
        app-relay = {
          targetHost = "backend";
          port = 9100;
          transport = "http";
          bind = "lan";
        };
        stream = {
          targetHost = "backend";
          port = 9200;
          transport = "h2c";
          bind = "lan";
        };
        auth = {
          targetHost = "hub";
          port = 9500;
          transport = "http";
          bind = "vpn";
        };
        private-cache = {
          targetHost = "hub";
          port = 9300;
          transport = "http";
          bind = "vpn";
        };
        failover-primary = {
          targetHost = "backend";
          port = 9400;
          transport = "http";
          bind = "loopback";
          remoteVia = "failover-relay";
        };
        failover-relay = {
          targetHost = "backend";
          port = 9410;
          transport = "http";
          bind = "lan";
        };
        failover-lan = {
          targetHost = "hub";
          port = 9420;
          transport = "http";
          bind = "lan";
        };
      };
      httpSites = {
        app = {
          hostname = "app.example.test";
          ingress = "public";
          access = "cloudflare";
          dnsPublication = "managed";
          routes = [
            {
              match = {
                paths = [
                  {
                    type = "exact";
                    value = "/api";
                  }
                ];
                absentQueryParams = [];
              };
              action = {
                type = "proxy";
                endpoint = "app";
                stripPrefix = "/api";
              };
              authPolicy = "users";
              responseHeaders.X-Service = ["app"];
            }
            {
              match = {
                paths = [
                  {
                    type = "prefix";
                    value = "/stream";
                  }
                ];
                absentQueryParams = [];
              };
              action = {
                type = "proxy";
                endpoint = "stream";
              };
            }
            {
              match = {
                paths = [
                  {
                    type = "exact";
                    value = "/login";
                  }
                ];
                absentQueryParams = ["return"];
              };
              action = {
                type = "redirect";
                to = "https://auth.example.test/start";
                status = 302;
                preserveUri = false;
              };
            }
            {
              match = {
                paths = [];
                absentQueryParams = [];
              };
              action = {
                type = "respond";
                status = 404;
                body = "missing";
              };
              responseHeaders.Cache-Control = ["no-store"];
            }
            reauthRoute
          ];
        };
        direct = {
          hostname = "direct.example.test";
          ingress = "public";
          access = "direct";
          dnsPublication = "external";
          routes = [
            {
              match = {
                paths = [];
                absentQueryParams = [];
              };
              action = {
                type = "respond";
                status = 200;
                body = "direct";
              };
            }
          ];
        };
        files = let
          action = {
            type = "files";
            rootRef = "docs";
            indexNames = ["index.htm" "index.html"];
          };
        in {
          hostname = "files.example.test";
          ingress = "solo";
          access = "direct";
          dnsPublication = "managed";
          routes = [
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/assets/";
                }
              ];
              inherit action;
              responseHeaders = {
                Cache-Control = ["public, max-age=31536000, immutable"];
                Expires = ["Thu, 31 Dec 2037 23:55:55 GMT"];
                Referrer-Policy = ["strict-origin-when-cross-origin"];
                X-Content-Type-Options = ["nosniff"];
              };
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/downloads/";
                }
              ];
              inherit action;
              responseHeaders.cache-control = ["public, max-age=300"];
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/private/";
                }
              ];
              inherit action;
              responseHeaders = {
                Cache-Control = ["public, max-age=300"];
                cache-control = ["no-store"];
                X-Content-Type-Options = ["nosniff"];
              };
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/revalidated/";
                }
              ];
              inherit action;
              responseHeaders = {
                Cache-Control = ["private, no-cache"];
                X-Content-Type-Options = ["nosniff"];
              };
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/private-cached/";
                }
              ];
              inherit action;
              responseHeaders = {
                Cache-Control = ["private, no-cache, max-age=300"];
                X-Content-Type-Options = ["nosniff"];
              };
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/private-expires/";
                }
              ];
              inherit action;
              responseHeaders = {
                Cache-Control = ["private"];
                Expires = ["Thu, 31 Dec 2037 23:55:55 GMT"];
              };
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/quoted-ext/";
                }
              ];
              inherit action;
              responseHeaders.Cache-Control = [
                ''public, max-age=300, example="a''
                ''no-store''
                ''b"''
              ];
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/stale-smax/";
                }
              ];
              inherit action;
              responseHeaders = {
                Cache-Control = ["max-age=300, s-maxage=0"];
                Expires = ["Sun, 06 Nov 1994 08:49:37 GMT"];
              };
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/dynamic/";
                }
              ];
              inherit action;
              responseHeaders.Cache-Control = ["max-age=300, {env.FILE_CACHE_POLICY}"];
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/no-transform/";
                }
              ];
              inherit action;
              responseHeaders.Cache-Control = ["no-transform, max-age=300"];
            }
            {
              match.paths = [
                {
                  type = "prefix";
                  value = "/must-understand/";
                }
              ];
              inherit action;
              responseHeaders.Cache-Control = ["no-store, must-understand, max-age=300"];
            }
            {
              match = {
                paths = [];
                absentQueryParams = [];
              };
              inherit action;
            }
          ];
        };
        local = {
          hostname = "local.example.test";
          ingress = "solo";
          access = "direct";
          dnsPublication = "none";
          routes = [
            {
              match = {
                paths = [];
                absentQueryParams = [];
              };
              action = {
                type = "proxy";
                endpoint = "local";
              };
            }
          ];
        };
        vpn = {
          hostname = "private.example.test";
          ingress = "vpn";
          access = "vpn";
          dnsPublication = "none";
          routes = [
            {
              match = {
                paths = [
                  {
                    type = "exact";
                    value = "/cache";
                  }
                ];
                absentQueryParams = [];
              };
              action = {
                type = "proxy";
                endpoint = "private-cache";
              };
            }
            {
              match = {
                paths = [];
                absentQueryParams = [];
              };
              action = {
                type = "respond";
                status = 200;
                body = "vpn";
              };
            }
          ];
        };
        failover = {
          hostname = "failover.example.test";
          ingress = "public";
          access = "cloudflare";
          dnsPublication = "none";
          routes = [
            {
              match = {
                paths = [];
                absentQueryParams = [];
              };
              action = {
                type = "proxy";
                endpoint = "failover-primary";
                fallbackEndpoints = ["failover-lan"];
              };
            }
          ];
        };
        lan = {
          hostname = "lan.example.test";
          ingress = "lan";
          access = "lan";
          dnsPublication = "none";
          routes = [
            {
              match = {
                paths = [];
                absentQueryParams = [];
              };
              action = {
                type = "respond";
                status = 200;
                body = "lan";
              };
            }
          ];
        };
      };
    };
    deployment.ingressGroups = {
      public = {
        scope = "public";
        hosts = ["edge1" "edge2"];
      };
      solo = {
        scope = "public";
        hosts = ["edge1"];
      };
      vpn = {
        scope = "vpn";
        hosts = ["hub"];
      };
      lan = {
        scope = "lan";
        hosts = ["edge2"];
      };
    };
  };

  stubs = {lib, ...}: {
    options.assertions = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = [];
    };
    options.services.caddy = lib.mkOption {
      type = lib.types.submodule {
        freeformType = lib.types.attrsOf lib.types.anything;
        options = {
          package = lib.mkOption {
            type = lib.types.package;
            default = pkgs.caddy;
          };
          configFile = lib.mkOption {type = lib.types.path;};
          logDir = lib.mkOption {
            type = lib.types.str;
            default = "/var/log/caddy";
          };
        };
      };
      default = {};
    };
    options.services.dnsmasq = lib.mkOption {
      type = lib.types.submodule {freeformType = lib.types.attrsOf lib.types.anything;};
      default = {};
    };
    options.systemd.services = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {freeformType = lib.types.attrsOf lib.types.anything;});
      default = {};
    };
    options.networking = lib.mkOption {
      type = lib.types.submodule {
        freeformType = lib.types.attrsOf lib.types.anything;
        options = {
          hostName = lib.mkOption {type = lib.types.str;};
          firewall = lib.mkOption {
            type = lib.types.submodule {
              freeformType = lib.types.attrsOf lib.types.anything;
              options = {
                allowedTCPPorts = lib.mkOption {
                  type = lib.types.listOf lib.types.port;
                  default = [];
                };
                extraInputRules = lib.mkOption {
                  type = lib.types.lines;
                  default = "";
                };
                interfaces = lib.mkOption {
                  type = lib.types.attrsOf (lib.types.submodule {
                    freeformType = lib.types.attrsOf lib.types.anything;
                    options.allowedTCPPorts = lib.mkOption {
                      type = lib.types.listOf lib.types.port;
                      default = [];
                    };
                  });
                  default = {};
                };
              };
            };
            default = {};
          };
        };
      };
      default = {};
    };
  };

  streamReauthPlugin = "github.com/caniko/caddy-stream-reauth@v0.1.0";
  caddySecurityPlugin = "github.com/greenpau/caddy-security@v1.1.62";
  securityProvider = {
    driver = "generic";
    client_id = "users";
  };
  forwardAuthProvider = {
    type = "forwardAuth";
    endpoint = "auth";
    uri = "/oauth2/auth";
    copyHeaders = ["Cookie"];
    streamReauth = {
      interval = "7s";
      timeout = "2s";
    };
  };

  mkEvalFor = {
    authProviders,
    plugins ? [],
  }: hostName: overrides:
    lib.evalModules {
      specialArgs = {inherit inputs pkgs;};
      modules = [
        stubs
        ../modules/nixos/registry/hosts.nix
        ../modules/nixos/registry/services.nix
        ../modules/nixos/services/caddy-service-registry.nix
        ../modules/nixos/networking/vpn-dns.nix
        {
          networking.hostName = hostName;
          canix-toolbelt.fleetix = {
            enable = true;
            topology = lib.recursiveUpdate topology overrides;
          };
          canix-toolbelt.services.caddy = {
            enable = true;
            ingressListeners = {
              public = ["192.0.2.240:443"];
              solo = ["192.0.2.241:443"];
              vpn = ["198.51.100.1:443"];
              lan = ["192.0.2.12:443"];
            };
            cloudflareCidrs = ["203.0.113.0/24"];
            staticRoots.docs = ../lib;
            inherit authProviders plugins;
            certificates = [
              {
                certificate = "/var/lib/acme/example/fullchain.pem";
                key = "/var/lib/acme/example/key.pem";
              }
            ];
          };
          canix-toolbelt.services.ingressGroups.public.sourceIps = ["192.0.2.240"];
          canix-toolbelt.networking.vpn-dns = {
            enable = hostName == "hub";
            domain = "example.test";
          };
        }
      ];
    };

  evalFor = mkEvalFor {
    authProviders = {
      users = securityProvider;
      forward = forwardAuthProvider // {stripUpstreamCookies = ["foundry_circle_play" "a.b+c$d^e|f*g"];};
    };
    plugins = [streamReauthPlugin];
  };
  forwardOnlyEval = mkEvalFor {authProviders = {forward = forwardAuthProvider;};};
  forwardOnly = forwardOnlyEval "edge1" {
    services.httpSites.app.routes = [reauthRoute];
  };

  edge1 = evalFor "edge1" {};
  edge2 = evalFor "edge2" {};
  backend = evalFor "backend" {};
  hub = evalFor "hub" {};
  invalid = overrides: message:
    builtins.any (a: !a.assertion && lib.hasPrefix message a.message) (evalFor "edge1" overrides).config.assertions;
  failoverRoutes = overrides: [
    {
      match = {
        paths = [];
        absentQueryParams = [];
      };
      action =
        {
          type = "proxy";
          endpoint = "failover-primary";
        }
        // overrides;
    }
  ];
  edge1Servers = edge1.config.canix-toolbelt.services.caddy.servers;
  publicRoutes = edge1Servers.public.routes;
  routeHosts = routes: lib.concatMap (route: (builtins.head route.match).host or []) routes;
  appRoutes = builtins.filter (route: (builtins.head route.match).host == ["app.example.test"]) publicRoutes;
  soloRoutesFor = hostname: builtins.filter (route: (builtins.head route.match).host == [hostname]) edge1Servers.solo.routes;
  filesRoutes = soloRoutesFor "files.example.test";
  localProxy = handler "reverse_proxy" (builtins.head (soloRoutesFor "local.example.test"));
  exactRoute = builtins.elemAt appRoutes 0;
  prefixRoute = builtins.elemAt appRoutes 1;
  redirectRoute = builtins.elemAt appRoutes 2;
  fallbackRoute = builtins.elemAt appRoutes 3;
  forwardRoute = builtins.elemAt appRoutes 4;
  forwardAuthHandler = builtins.elemAt forwardRoute.handle 0;
  streamReauthHandler = builtins.elemAt forwardRoute.handle 1;
  forwardActionHandler = builtins.elemAt forwardRoute.handle 2;
  forwardInvalid = provider: message:
    builtins.any (a: !a.assertion && lib.hasPrefix message a.message)
    (mkEvalFor {authProviders = {forward = forwardAuthProvider // provider;};} "edge1" {}).config.assertions;
  handler = name: route: lib.findFirst (item: item.handler or "" == name) null route.handle;
  relayRoute = builtins.head backend.config.canix-toolbelt.services.caddy.servers.relay-app-relay.routes;
  dnsAddresses = hub.config.services.dnsmasq.settings.address;
  failoverProxy = handler "reverse_proxy" (lib.findFirst (route: (builtins.head route.match).host == ["failover.example.test"]) null publicRoutes);
in
  mkEvalCheck {
    name = "service-topology-v2-eval";
    resultMessage = "Fleetix service topology v2 registry evaluated expected Caddy, DNS, and firewall behavior";
    nativeBuildInputs = [pkgs.jq];
    runtimeScript = ''
      jq -e '.apps.tls.certificates.load_files == [{"certificate":"/var/lib/acme/example/fullchain.pem","key":"/var/lib/acme/example/key.pem"}]' ${edge1.config.services.caddy.configFile} >/dev/null
      jq -e '.apps.security.config.identity_providers == [{"name":"users","kind":"oauth","params":{"realm":"users","key_verification_disabled":true,"driver":"generic","client_id":"users"}}]' ${edge1.config.services.caddy.configFile} >/dev/null
      jq -e '.apps.security.config.authentication_portals | length == 1 and .[0].name == "users"' ${edge1.config.services.caddy.configFile} >/dev/null
      jq -e '.apps.security.config.authorization_policies | length == 1 and .[0].name == "users"' ${edge1.config.services.caddy.configFile} >/dev/null
      jq -e '.apps.security == null' ${forwardOnly.config.services.caddy.configFile} >/dev/null
      jq -e '.apps.http.servers.public.routes[] | select(.match[0].host == ["app.example.test"] and .match[0].path == ["/reauth"]) | (.handle | map(.handler)) == ["reverse_proxy", "stream_reauth", "reverse_proxy"]' ${edge1.config.services.caddy.configFile} >/dev/null
      jq -e '.apps.http.servers.public.routes[] | select(.match[0].host == ["app.example.test"] and .match[0].path == ["/reauth"]) | .handle[0] | .rewrite == {"method":"GET","uri":"/oauth2/auth"} and .headers.request.set["X-Forwarded-Method"] == ["{http.request.method}"] and .headers.request.set["X-Forwarded-Uri"] == ["{http.request.uri}"] and .handle_response[0].match.status_code == [2] and .upstreams == [{"dial":"198.51.100.1:9500"}]' ${edge1.config.services.caddy.configFile} >/dev/null
      jq -e '.apps.http.servers.public.routes[] | select(.match[0].host == ["app.example.test"] and .match[0].path == ["/reauth"]) | .handle[1] | .handler == "stream_reauth" and .uri == "http://198.51.100.1:9500/oauth2/auth" and .interval == "7s" and .timeout == "2s" and .copy_headers == ["Cookie"]' ${edge1.config.services.caddy.configFile} >/dev/null
    '';
    assertions = [
      {
        name = "fleetix-populates-v2-registry";
        assertion = edge1.config.canix-toolbelt.services.endpoints.app.port == 9000 && hub.config.canix-toolbelt.services.endpoints.private-cache.bind == "vpn" && edge1.config.canix-toolbelt.services.ingressGroups.public.scope == "public";
        message = "expected Fleetix v2 endpoints and ingress groups to populate the registry";
      }
      {
        name = "vpn-endpoint-not-lan-exposed";
        assertion = !(builtins.elem 9300 (hub.config.networking.firewall.interfaces.lan0.allowedTCPPorts or []));
        message = "VPN-bound endpoint ports must not be exposed on the LAN firewall";
      }
      {
        name = "public-vpn-disjoint";
        assertion = builtins.hasAttr "public" edge1Servers && !(builtins.hasAttr "vpn" edge1Servers) && builtins.hasAttr "vpn" hub.config.canix-toolbelt.services.caddy.servers && !(builtins.hasAttr "public" hub.config.canix-toolbelt.services.caddy.servers) && !(builtins.elem "private.example.test" (routeHosts publicRoutes)) && !(builtins.elem "app.example.test" (routeHosts hub.config.canix-toolbelt.services.caddy.servers.vpn.routes));
        message = "public and VPN sites must render on disjoint current-host servers";
      }
      {
        name = "current-host-membership";
        assertion = builtins.hasAttr "solo" edge1Servers && !(builtins.hasAttr "solo" edge2.config.canix-toolbelt.services.caddy.servers);
        message = "an ingress server must render only on declared group hosts";
      }
      {
        name = "public-access-gate";
        assertion = edge1Servers.public.cidrAllowlist == ["203.0.113.0/24"] && edge1Servers.public.cidrExemptHosts == ["direct.example.test"] && hub.config.canix-toolbelt.services.caddy.servers.vpn.cidrAllowlist == [];
        message = "public Cloudflare sites need an edge gate, direct hosts an exemption, and VPN no Cloudflare gate";
      }
      {
        name = "vpn-dial";
        assertion = (handler "reverse_proxy" (builtins.head hub.config.canix-toolbelt.services.caddy.servers.vpn.routes)).upstreams == [{dial = "198.51.100.1:9300";}];
        message = "VPN-bound endpoints must dial their target's wg-home address";
      }
      {
        name = "remote-via-dial";
        assertion = (handler "reverse_proxy" exactRoute).upstreams == [{dial = "192.0.2.30:9100";}];
        message = "remote loopback endpoints must dial their LAN relay";
      }
      {
        name = "local-loopback-dial";
        assertion = localProxy.upstreams == [{dial = "127.0.0.1:8000";}];
        message = "same-host loopback endpoints must dial 127.0.0.1";
      }
      {
        name = "relay-generation";
        assertion = backend.config.canix-toolbelt.services.caddy.servers.relay-app-relay.listen == ["192.0.2.30:9100"] && (handler "reverse_proxy" relayRoute).upstreams == [{dial = "127.0.0.1:9000";}] && (handler "reverse_proxy" relayRoute).transport.tls.server_name == "app.internal" && !backend.config.canix-toolbelt.services.caddy.servers.relay-app-relay.automaticHttps && edge1Servers.public.automaticHttps;
        message = "the endpoint target must serve a host-matched relay to its loopback source, with HTTPS disabled on the relay but enabled on ingress servers";
      }
      {
        name = "h2c-transport";
        assertion = (handler "reverse_proxy" prefixRoute).transport.versions == ["h2c" "2"];
        message = "h2c endpoints must request Caddy h2c and HTTP/2 transport versions";
      }
      {
        name = "ordered-paths-and-fallback";
        assertion = (builtins.head exactRoute.match).path == ["/api"] && (builtins.head prefixRoute.match).path == ["/stream*"] && !(builtins.hasAttr "path" (builtins.head fallbackRoute.match));
        message = "exact, prefix, and empty fallback routes must retain source order and semantics";
      }
      {
        name = "absent-query-redirect";
        assertion = (builtins.head redirectRoute.match).not == [{query.return = ["*"];}] && (handler "static_response" redirectRoute).headers.Location == ["https://auth.example.test/start"];
        message = "redirect routes must render absent-query matching and preserveUri=false";
      }
      {
        name = "files-root-and-indexes";
        assertion = let
          filesRoute = lib.last filesRoutes;
          handlerNames = map (h: h.handler) filesRoute.handle;
          fileServer = handler "file_server" filesRoute;
        in
          (handler "vars" filesRoute).root
          == ../lib
          && fileServer.index_names == ["index.htm" "index.html"]
          && fileServer.precompressed
          == {
            br = {};
            zstd = {};
            gzip = {};
          }
          && fileServer.precompressed_order == ["br" "zstd" "gzip"]
          && fileServer.etag_file_extensions == [".etag"]
          && handlerNames == ["vars" "file_server"];
        message = "files actions must resolve host-local roots, serve precompressed br/zstd/gzip sidecars, and keep ordered index names";
      }
      {
        name = "files-cache-control-statuses";
        assertion = let
          mixed = (builtins.elemAt filesRoutes 0).handle;
          cacheOnly = (builtins.elemAt filesRoutes 1).handle;
          noStoreCombined = (builtins.elemAt filesRoutes 2).handle;
          privateNoCache = (builtins.elemAt filesRoutes 3).handle;
          privateCached = (builtins.elemAt filesRoutes 4).handle;
          privateExpires = (builtins.elemAt filesRoutes 5).handle;
          quotedExt = (builtins.elemAt filesRoutes 6).handle;
          staleSmax = (builtins.elemAt filesRoutes 7).handle;
          dynamicPolicy = (builtins.elemAt filesRoutes 8).handle;
          noTransform = (builtins.elemAt filesRoutes 9).handle;
          mustUnderstand = (builtins.elemAt filesRoutes 10).handle;
          conditionalCache = set: {
            handler = "headers";
            response = {
              require.status_code = [200 206 304];
              inherit set;
            };
          };
        in
          map (h: h.handler) mixed
          == ["headers" "headers" "vars" "file_server"]
          && lib.take 2 mixed
          == [
            {
              handler = "headers";
              response.set = {
                Expires = ["0"];
                Referrer-Policy = ["strict-origin-when-cross-origin"];
                X-Content-Type-Options = ["nosniff"];
              };
            }
            (conditionalCache {
              Cache-Control = ["public, max-age=31536000, immutable"];
              Expires = ["Thu, 31 Dec 2037 23:55:55 GMT"];
            })
          ]
          && map (h: h.handler) cacheOnly == ["headers" "vars" "file_server"]
          && builtins.head cacheOnly == conditionalCache {cache-control = ["public, max-age=300"];}
          && map (h: h.handler) noStoreCombined == ["headers" "vars" "file_server"]
          && builtins.head noStoreCombined
          == {
            handler = "headers";
            response.set = {
              Cache-Control = ["public, max-age=300"];
              cache-control = ["no-store"];
              X-Content-Type-Options = ["nosniff"];
            };
          }
          && map (h: h.handler) privateNoCache == ["headers" "vars" "file_server"]
          && builtins.head privateNoCache
          == {
            handler = "headers";
            response.set = {
              Cache-Control = ["private, no-cache"];
              X-Content-Type-Options = ["nosniff"];
            };
          }
          && map (h: h.handler) privateCached == ["headers" "headers" "vars" "file_server"]
          && lib.take 2 privateCached
          == [
            {
              handler = "headers";
              response.set = {
                Cache-Control = ["private, no-cache"];
                X-Content-Type-Options = ["nosniff"];
              };
            }
            (conditionalCache {Cache-Control = ["private, no-cache, max-age=300"];})
          ]
          && map (h: h.handler) privateExpires == ["headers" "headers" "vars" "file_server"]
          && lib.take 2 privateExpires
          == [
            {
              handler = "headers";
              response.set = {
                Cache-Control = ["private"];
                Expires = ["0"];
              };
            }
            (conditionalCache {Expires = ["Thu, 31 Dec 2037 23:55:55 GMT"];})
          ]
          && map (h: h.handler) quotedExt == ["headers" "vars" "file_server"]
          && builtins.head quotedExt
          == conditionalCache {
            Cache-Control = [
              ''public, max-age=300, example="a''
              ''no-store''
              ''b"''
            ];
          }
          && map (h: h.handler) staleSmax == ["headers" "headers" "vars" "file_server"]
          && lib.take 2 staleSmax
          == [
            {
              handler = "headers";
              response.set = {
                Cache-Control = ["s-maxage=0"];
                Expires = ["0"];
              };
            }
            (conditionalCache {
              Cache-Control = ["max-age=300, s-maxage=0"];
              Expires = ["Sun, 06 Nov 1994 08:49:37 GMT"];
            })
          ]
          && map (h: h.handler) dynamicPolicy == ["headers" "headers" "vars" "file_server"]
          && lib.take 2 dynamicPolicy
          == [
            {
              handler = "headers";
              response.set.Cache-Control = ["no-store"];
            }
            (conditionalCache {Cache-Control = ["max-age=300, {env.FILE_CACHE_POLICY}"];})
          ]
          && map (h: h.handler) noTransform == ["headers" "headers" "vars" "file_server"]
          && lib.take 2 noTransform
          == [
            {
              handler = "headers";
              response.set.Cache-Control = ["no-transform"];
            }
            (conditionalCache {Cache-Control = ["no-transform, max-age=300"];})
          ]
          && map (h: h.handler) mustUnderstand == ["headers" "headers" "vars" "file_server"]
          && lib.take 2 mustUnderstand
          == [
            {
              handler = "headers";
              response.set.Cache-Control = ["no-store"];
            }
            (conditionalCache {Cache-Control = ["no-store, must-understand, max-age=300"];})
          ];
        message = "files actions must preserve restrictive Cache-Control immediately and gate cache-enabling Cache-Control/Expires to 200, 206, and 304";
      }
      {
        name = "auth-and-response-headers";
        assertion = (handler "authenticator" exactRoute).portal_name == "users" && (handler "headers" exactRoute).response.set.X-Service == ["app"] && (handler "headers" fallbackRoute).response.set.Cache-Control == ["no-store"];
        message = "auth policies and route response headers must render";
      }
      {
        name = "forward-auth-handlers";
        assertion =
          forwardAuthHandler.handler
          == "reverse_proxy"
          && forwardAuthHandler.rewrite
          == {
            method = "GET";
            uri = "/oauth2/auth";
          }
          && forwardAuthHandler.headers.request.set
          == {
            "X-Forwarded-Method" = ["{http.request.method}"];
            "X-Forwarded-Uri" = ["{http.request.uri}"];
          }
          && forwardAuthHandler.handle_response
          == [
            {
              match.status_code = [2];
              routes = [
                {handle = [{handler = "vars";}];}
              ];
            }
          ]
          && forwardAuthHandler.upstreams == [{dial = "198.51.100.1:9500";}]
          && !(forwardAuthHandler ? transport)
          && (forwardAuthHandler.headers.request.replace.Cookie or null) == null
          && streamReauthHandler
          == {
            handler = "stream_reauth";
            uri = "http://198.51.100.1:9500/oauth2/auth";
            interval = "7s";
            timeout = "2s";
            copy_headers = ["Cookie"];
          }
          && forwardActionHandler.handler == "reverse_proxy"
          && forwardActionHandler.upstreams == [{dial = "192.0.2.30:9200";}]
          && builtins.length forwardRoute.handle == 3;
        message = "forwardAuth routes must render the auth reverse_proxy, optional stream_reauth, then the original action";
      }
      {
        name = "forward-auth-strips-cookies-only-on-application-proxy";
        assertion =
          (forwardActionHandler.headers.request.replace.Cookie or [])
          == [
            {
              search_regexp = ";[\t ]*foundry_circle_play=[^;]*";
              replace = "";
            }
            {
              search_regexp = "^[\t ]*foundry_circle_play=[^;]*(;[\t ]*|$)";
              replace = "";
            }
            {
              search_regexp = ";[\t ]*a\\.b\\+c\\$d\\^e\\|f\\*g=[^;]*";
              replace = "";
            }
            {
              search_regexp = "^[\t ]*a\\.b\\+c\\$d\\^e\\|f\\*g=[^;]*(;[\t ]*|$)";
              replace = "";
            }
          ]
          && lib.all (item: (item.headers.request.replace.Cookie or null) == null)
          (lib.findFirst (route: route.match == forwardRoute.match) null forwardOnly.config.canix-toolbelt.services.caddy.servers.public.routes).handle;
        message = "cookie stripping must affect only the application proxy and render nothing by default";
      }
      {
        name = "forward-auth-skips-caddy-security";
        assertion =
          forwardOnly.config.canix-toolbelt.services.caddy.plugins
          == []
          && forwardOnly.config.canix-toolbelt.services.caddy.authProviders != {}
          && lib.elem caddySecurityPlugin edge1.config.canix-toolbelt.services.caddy.plugins
          && lib.elem streamReauthPlugin edge1.config.canix-toolbelt.services.caddy.plugins;
        message = "forwardAuth-only configs must not inject caddy-security, while caddy-security configs keep it";
      }
      {
        name = "forward-auth-stream-reauth-plugin-required";
        assertion = builtins.any (a: !a.assertion && lib.hasPrefix "canix-toolbelt Caddy registry: authPolicy `forward` enables streamReauth" a.message) forwardOnly.config.assertions;
        message = "a forwardAuth provider with streamReauth must require the caddy-stream-reauth plugin";
      }
      {
        name = "forward-auth-provider-validation";
        assertion =
          forwardInvalid {endpoint = "missing-endpoint";} "canix-toolbelt Caddy registry: authProviders.`forward` names unknown forwardAuth endpoint"
          && forwardInvalid {uri = "oauth2/auth";} "canix-toolbelt Caddy registry: authProviders.`forward` forwardAuth uri must start with"
          && forwardInvalid {
            streamReauth = {
              interval = "fast";
              timeout = "2s";
            };
          } "canix-toolbelt Caddy registry: authProviders.`forward` streamReauth interval must be a Caddy duration string"
          && forwardInvalid {
            streamReauth = {
              interval = "7s";
              timeout = "slow";
            };
          } "canix-toolbelt Caddy registry: authProviders.`forward` streamReauth timeout must be a Caddy duration string"
          && forwardInvalid {endpoint = "app";} "canix-toolbelt Caddy registry: authProviders.`forward` forwardAuth endpoint `app` must not use remoteVia"
          && forwardInvalid {endpoint = "app";} "canix-toolbelt Caddy registry: authProviders.`forward` streamReauth needs a plain `http` endpoint"
          && forwardInvalid {endpoint = "app-relay";} "canix-toolbelt Caddy registry: authProviders.`forward` forwardAuth endpoint `app-relay` is a remoteVia relay"
          && builtins.any (a: !a.assertion && lib.hasPrefix "canix-toolbelt Caddy registry: authProviders.`forward` forwardAuth endpoint `auth-alias` is a remoteVia relay" a.message)
          (mkEvalFor {authProviders = {forward = forwardAuthProvider // {endpoint = "auth-alias";};};} "edge1" {
            services.endpoints.auth-alias = {
              targetHost = "backend";
              port = 9100;
              transport = "http";
              bind = "lan";
            };
          }).config.assertions;
        message = "invalid forwardAuth provider fields must fail evaluation with a clear message";
      }
      {
        name = "forward-auth-cookie-name-validation";
        assertion =
          lib.all (value:
            forwardInvalid {stripUpstreamCookies = value;}
            "canix-toolbelt Caddy registry: authProviders.`forward` stripUpstreamCookies must be a list of valid cookie names")
          ["not-a-list" null [42] ["bad;name"] ["bad=name"] ["bad name"] [""]];
        message = "stripUpstreamCookies must reject invalid cookie names and non-list values";
      }
      {
        name = "vpn-dns-from-access";
        assertion = builtins.elem "/private.example.test/198.51.100.1" dnsAddresses && !(builtins.elem "/app.example.test/198.51.100.1" dnsAddresses);
        message = "VPN DNS must derive records from site access, not hostname suffix";
      }
      {
        name = "no-global-backend-firewall-leak";
        assertion = backend.config.networking.firewall.allowedTCPPorts == [] && !(lib.elem 9100 backend.config.networking.firewall.interfaces.lan0.allowedTCPPorts);
        message = "backend and relay ports must never enter the global firewall allowlist";
      }
      {
        name = "lan-endpoint-interface-scope";
        assertion = backend.config.networking.firewall.interfaces.lan0.allowedTCPPorts == [9200];
        message = "ordinary LAN endpoints must open only on the target LAN interface";
      }
      {
        name = "relay-firewall-source-scope";
        assertion = lib.hasInfix ''iifname "lan0"'' backend.config.networking.firewall.extraInputRules && lib.hasInfix "ip saddr { 192.0.2.11, 192.0.2.12, 192.0.2.240 }" backend.config.networking.firewall.extraInputRules && lib.hasInfix "tcp dport 9100 accept" backend.config.networking.firewall.extraInputRules;
        message = "relay firewall access must be interface- and ingress-source-scoped, including failover VIPs";
      }
      {
        name = "single-endpoint-proxy-unchanged";
        assertion = builtins.toJSON localProxy == ''{"handler":"reverse_proxy","upstreams":[{"dial":"127.0.0.1:8000"}]}'' && !(handler "reverse_proxy" exactRoute ? load_balancing) && !(handler "reverse_proxy" exactRoute ? health_checks);
        message = "single-endpoint proxy routes must render exactly as before, without failover policy";
      }
      {
        name = "ordered-failover-upstreams";
        assertion = failoverProxy.upstreams == [{dial = "192.0.2.30:9410";} {dial = "192.0.2.40:9420";}] && failoverProxy.load_balancing.selection_policy.policy == "first" && failoverProxy.health_checks.passive.max_fails == 1 && !(failoverProxy ? transport);
        message = "fallback endpoints must render as ordered upstreams with strict first-available failover";
      }
      {
        name = "failover-primary-relay-and-fallback-lan-port";
        assertion = backend.config.canix-toolbelt.services.caddy.servers.relay-failover-relay.listen == ["192.0.2.30:9410"] && lib.hasInfix "tcp dport 9410 accept" backend.config.networking.firewall.extraInputRules && hub.config.networking.firewall.interfaces.lan0.allowedTCPPorts == [9420];
        message = "a remote loopback primary needs its relay and a LAN fallback its LAN port";
      }
      {
        name = "lan-ingress-no-cidr-gate";
        assertion = edge2.config.canix-toolbelt.services.caddy.servers.lan.cidrAllowlist == [] && edge2.config.canix-toolbelt.services.caddy.servers.lan.cidrExemptHosts == [] && routeHosts edge2.config.canix-toolbelt.services.caddy.servers.lan.routes == ["lan.example.test"] && !(builtins.hasAttr "lan" edge1Servers);
        message = "LAN ingress groups must render on their hosts without a Cloudflare CIDR gate";
      }
      {
        name = "vpn-dns-skips-lan-sites";
        assertion = !(builtins.any (lib.hasPrefix "/lan.example.test/") dnsAddresses);
        message = "VPN DNS must not publish LAN-only sites";
      }
      {
        name = "lan-site-on-public-group-rejected";
        assertion = invalid {services.httpSites.lan.ingress = "public";} "canix-toolbelt Caddy registry: site `lan` must reference an ingress group whose scope matches";
        message = "a LAN site on a public ingress group must fail evaluation";
      }
      {
        name = "duplicate-fallback-rejected";
        assertion = invalid {services.httpSites.failover.routes = failoverRoutes {fallbackEndpoints = ["failover-lan" "failover-lan"];};} "canix-toolbelt service-registry: site `failover` fallbackEndpoints must be unique" && invalid {services.httpSites.failover.routes = failoverRoutes {fallbackEndpoints = ["failover-primary"];};} "canix-toolbelt service-registry: site `failover` fallbackEndpoints must be unique";
        message = "duplicate fallbacks and fallbacks equal to the primary must fail evaluation";
      }
      {
        name = "fallback-transport-mismatch-rejected";
        assertion = invalid {services.endpoints.failover-lan.transport = "h2c";} "canix-toolbelt Caddy registry: site `failover` proxy endpoints must share transport";
        message = "fallbacks dialed with a different transport must fail evaluation";
      }
      {
        name = "fallback-default-sni-matches-explicit-hostname";
        assertion = let
          cfg = evalFor "edge1" {
            services.endpoints = {
              failover-lan.transport = "https";
              failover-lan-tls = {
                targetHost = "hub";
                port = 9421;
                transport = "https";
                bind = "lan";
                tlsServerName = "failover.example.test";
              };
            };
            services.httpSites.failover.routes = failoverRoutes {
              endpoint = "failover-lan";
              fallbackEndpoints = ["failover-lan-tls"];
            };
          };
        in
          builtins.all (a: a.assertion || !lib.hasPrefix "canix-toolbelt Caddy registry: site `failover` proxy endpoints must share" a.message) cfg.config.assertions;
        message = "an unset tlsServerName must compare as the site hostname it sends";
      }
      {
        name = "fallback-same-port-different-address-accepted";
        assertion = let
          cfg = evalFor "backend" {
            services.endpoints.failover-local-lan = {
              targetHost = "backend";
              port = 9400;
              transport = "http";
              bind = "lan";
            };
            services.httpSites.failover = {
              ingress = "solo";
              routes = failoverRoutes {fallbackEndpoints = ["failover-local-lan"];};
            };
            deployment.ingressGroups.solo.hosts = ["backend"];
          };
        in
          builtins.all (a: a.assertion || !lib.hasPrefix "canix-toolbelt Caddy registry: site `failover` proxy endpoints must resolve to distinct" a.message) cfg.config.assertions;
        message = "loopback and LAN endpoints sharing a port dial different addresses and must be accepted";
      }
      {
        name = "fallback-sharing-a-relay-rejected";
        assertion = invalid {
          services.endpoints.failover-twin = {
            targetHost = "backend";
            port = 9401;
            transport = "http";
            bind = "loopback";
            remoteVia = "failover-relay";
          };
          services.httpSites.failover.routes = failoverRoutes {fallbackEndpoints = ["failover-twin"];};
        } "canix-toolbelt Caddy registry: site `failover` proxy endpoints must resolve to distinct dial addresses";
        message = "a fallback behind the primary's relay is unreachable and must fail evaluation";
      }
      {
        name = "valid-topology-assertions-pass";
        assertion = builtins.all (a: a.assertion) (edge1.config.assertions ++ edge2.config.assertions ++ backend.config.assertions ++ hub.config.assertions);
        message = "the fixture topology must satisfy every registry assertion";
      }
    ];
  }
