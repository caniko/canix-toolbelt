{lib}: let
  pathValue = path:
    if path.type == "prefix"
    then "${path.value}*"
    else path.value;

  requestMatch = hostname: match:
    {
      host = [hostname];
    }
    // lib.optionalAttrs (match.paths != []) {
      path = map pathValue match.paths;
    }
    // lib.optionalAttrs (match.absentQueryParams != []) {
      not = map (name: {query.${name} = ["*"];}) match.absentQueryParams;
    };

  # Fallbacks share the primary endpoint's transport and TLS server name.
  proxyHandler = {
    endpoint,
    fallbacks ? [],
    hostname,
    stripUpstreamCookies,
  }:
    if endpoint.transport == "tcp"
    then throw "canix-toolbelt Caddy registry: TCP endpoint `${endpoint.name}` cannot back an HTTP proxy action"
    else
      {
        handler = "reverse_proxy";
        upstreams = map (upstream: {dial = "${upstream.address}:${toString upstream.port}";}) ([endpoint] ++ fallbacks);
      }
      // lib.optionalAttrs (fallbacks != []) {
        # Strict ordered failover: always prefer the first healthy upstream.
        # A refused or failed connection retries the next upstream within the
        # same request. Caddy does not retry completed responses: a listed
        # unhealthy status is returned once and marks the upstream down for
        # fail_duration, so later requests fail over.
        load_balancing = {
          selection_policy.policy = "first";
          try_duration = "5s";
          try_interval = "250ms";
        };
        health_checks.passive = {
          fail_duration = "30s";
          max_fails = 1;
          unhealthy_status = [502 503 504];
        };
      }
      // lib.optionalAttrs (endpoint.transport == "https") {
        transport = {
          protocol = "http";
          tls.server_name =
            if endpoint.tlsServerName != null
            then endpoint.tlsServerName
            else hostname;
        };
      }
      // lib.optionalAttrs (endpoint.transport == "h2c") {
        transport = {
          protocol = "http";
          versions = ["h2c" "2"];
        };
      }
      // lib.optionalAttrs (stripUpstreamCookies != []) {
        # Remove later occurrences first, then the leading pair and its separator.
        headers.request.replace.Cookie =
          lib.concatMap (cookie: let
            escaped = lib.escapeRegex cookie;
          in [
            {
              search_regexp = ";[\t ]*${escaped}=[^;]*";
              replace = "";
            }
            {
              search_regexp = "^[\t ]*${escaped}=[^;]*(;[\t ]*|$)";
              replace = "";
            }
          ])
          stripUpstreamCookies;
      };

  # Mirrors the forward_auth Caddyfile adapter (Caddy v2.11.7,
  # modules/caddyhttp/reverseproxy/forwardauth/caddyfile.go): a reverse_proxy
  # to the provider that rewrites to GET + provider uri, forwards the original
  # method and uri, and lets 2xx responses fall through to the route's real
  # handlers. Other statuses are returned to the client unchanged (fail closed).
  forwardAuthHandler = provider: let
    inherit (provider) endpoint;
  in
    if endpoint.transport == "tcp"
    then throw "canix-toolbelt Caddy registry: TCP endpoint `${endpoint.name}` cannot back a forwardAuth provider"
    else
      {
        handler = "reverse_proxy";
        headers.request.set = {
          "X-Forwarded-Method" = ["{http.request.method}"];
          "X-Forwarded-Uri" = ["{http.request.uri}"];
        };
        rewrite = {
          method = "GET";
          inherit (provider) uri;
        };
        handle_response = [
          {
            # Status class 2, as the adapter's `@good status 2xx` match.
            match.status_code = [2];
            # A no-op handler keeps the fall-through path: an empty route list
            # makes reverse_proxy write the auth response instead.
            routes = [
              {handle = [{handler = "vars";}];}
            ];
          }
        ];
        upstreams = [
          {dial = "${endpoint.address}:${toString endpoint.port}";}
        ];
      }
      // lib.optionalAttrs (endpoint.transport == "https") {
        transport = {
          protocol = "http";
          # An empty tls block enables TLS; SNI defaults to the dial host.
          tls = lib.optionalAttrs (endpoint.tlsServerName != null) {server_name = endpoint.tlsServerName;};
        };
      }
      // lib.optionalAttrs (endpoint.transport == "h2c") {
        transport = {
          protocol = "http";
          versions = ["h2c" "2"];
        };
      };

  # http.handlers.stream_reauth (github.com/caniko/caddy-stream-reauth) polls
  # the same auth endpoint for the lifetime of a hijacked WebSocket stream.
  streamReauthHandler = provider: let
    inherit (provider) endpoint;
    reauth = provider.streamReauth;
    scheme =
      if endpoint.transport == "https"
      then "https"
      else "http";
  in
    {
      handler = "stream_reauth";
      uri = "${scheme}://${endpoint.address}:${toString endpoint.port}${provider.uri}";
    }
    // lib.optionalAttrs ((reauth.interval or null) != null) {inherit (reauth) interval;}
    // lib.optionalAttrs ((reauth.timeout or null) != null) {inherit (reauth) timeout;}
    // lib.optionalAttrs ((provider.copyHeaders or []) != []) {
      copy_headers = provider.copyHeaders;
    };

  actionHandlers = {
    action,
    endpoint ? null,
    fallbacks ? [],
    hostname,
    staticRoots,
    stripUpstreamCookies,
  }:
    if action.type == "proxy"
    then
      lib.optional (action.stripPrefix != null) {
        handler = "rewrite";
        strip_path_prefix = action.stripPrefix;
      }
      ++ [
        (proxyHandler {inherit endpoint fallbacks hostname stripUpstreamCookies;})
      ]
    else if action.type == "files"
    then let
      root = staticRoots.${action.rootRef} or (throw "canix-toolbelt Caddy registry: static root `${action.rootRef}` required by `${hostname}` is not configured");
    in [
      {
        handler = "vars";
        inherit root;
      }
      {
        handler = "file_server";
        index_names = action.indexNames;
        precompressed = {
          br = {};
          zstd = {};
          gzip = {};
        };
        precompressed_order = ["br" "zstd" "gzip"];
        etag_file_extensions = [".etag"];
      }
    ]
    else if action.type == "redirect"
    then [
      {
        handler = "static_response";
        status_code = action.status;
        headers.Location = [
          (
            if action.preserveUri
            then "${action.to}{http.request.uri}"
            else action.to
          )
        ];
      }
    ]
    else if action.type == "respond"
    then [
      ({
          handler = "static_response";
          status_code = action.status;
        }
        // lib.optionalAttrs (action.body != null) {inherit (action) body;})
    ]
    else throw "canix-toolbelt Caddy registry: unsupported HTTP action `${action.type}`";
in rec {
  mkHttpRoute = {
    hostname,
    route,
    endpoint ? null,
    fallbacks ? [],
    staticRoots ? {},
    # Resolved forwardAuth provider; null for caddy-security policies.
    authProvider ? null,
  }: let
    isCacheControl = name: lib.toLower name == "cache-control";
    isExpires = name: lib.toLower name == "expires";
    rawCacheControlHeaders =
      if route.action.type == "files"
      then lib.filterAttrs (name: _: isCacheControl name) route.responseHeaders
      else {};
    rawExpiresHeaders =
      if route.action.type == "files"
      then lib.filterAttrs (name: _: isExpires name) route.responseHeaders
      else {};
    # Parse RFC 9111 Cache-Control directives across the combined header value without splitting inside quotes.
    parseDirectives = value:
      map builtins.head (
        builtins.filter builtins.isList (
          builtins.split ''([^,"[:space:]=]+(=([^,"[:space:]]+|"([^"\\]|\\.)*"))?)'' value
        )
      );
    hasPlaceholderText = text: builtins.match ''.*[{][^}]+[}].*'' text != null;
    combinedCacheControl = lib.concatStringsSep "," (lib.concatLists (builtins.attrValues rawCacheControlHeaders));
    hasPlaceholder = hasPlaceholderText combinedCacheControl;
    cacheControlDirectives = parseDirectives combinedCacheControl;
    directiveName = directive: builtins.head (lib.splitString "=" (lib.toLower directive));
    isDeltaMatching = pattern: prefix: directive: let
      lower = lib.toLower directive;
    in
      lib.hasPrefix "${prefix}=" lower
      && builtins.match pattern (lib.removePrefix "${prefix}=" lower) != null;
    isPositiveDelta = isDeltaMatching ''"?0*([1-9][0-9]*)"?'';
    isZeroDelta = isDeltaMatching ''"?0+"?'';
    isCacheEnabling = directive: let
      name = directiveName directive;
    in
      name
      == "public"
      || name == "immutable"
      || isPositiveDelta "max-age" directive
      || isPositiveDelta "s-maxage" directive;
    isRestrictiveDirective = directive:
      !(hasPlaceholderText directive)
      && (
        builtins.elem (directiveName directive) ["private" "no-cache" "no-transform" "must-revalidate" "proxy-revalidate"]
        || isZeroDelta "max-age" directive
        || isZeroDelta "s-maxage" directive
      );
    hasNoStore = builtins.any (d: directiveName d == "no-store") cacheControlDirectives;
    hasMustUnderstand = builtins.any (d: directiveName d == "must-understand") cacheControlDirectives;
    hasCacheEnabling = builtins.any isCacheEnabling cacheControlDirectives;
    # Keep static no-store (without must-understand) and non-cache-enabling Cache-Control
    # immediate so 404 and canonical 308 redirects preserve them. Gate dynamic Caddy
    # placeholder policies, must-understand+no-store combinations, and cache-enabling policies
    # to 200/206/304 via `require` (which implies deferred execution), keeping conservative
    # fallback directives on the immediate handler. For any FilesAction Expires, emit an
    # immediate `Expires: 0` fallback and overwrite with the configured value on 200/206/304 so
    # 404/308 never inherit fresh dates or lose explicit past-date staleness.
    gateCacheControl =
      rawCacheControlHeaders
      != {}
      && (hasPlaceholder || (hasCacheEnabling && (!hasNoStore || hasMustUnderstand)));
    gateExpires = rawExpiresHeaders != {};
    fallbackDirectives = lib.unique (
      lib.optional (hasPlaceholder || (hasNoStore && hasMustUnderstand)) "no-store"
      ++ builtins.filter isRestrictiveDirective cacheControlDirectives
    );
    gatedCacheHeaders =
      (lib.optionalAttrs gateCacheControl rawCacheControlHeaders)
      // rawExpiresHeaders;
    isGatedHeader = name:
      (gateCacheControl && isCacheControl name) || (gateExpires && isExpires name);
    baseOtherHeaders =
      if gatedCacheHeaders == {}
      then route.responseHeaders
      else lib.filterAttrs (name: _: !isGatedHeader name) route.responseHeaders;
    otherHeaders =
      baseOtherHeaders
      // lib.optionalAttrs (gateCacheControl && fallbackDirectives != []) {
        "Cache-Control" = [(lib.concatStringsSep ", " fallbackDirectives)];
      }
      // lib.optionalAttrs gateExpires {
        Expires = ["0"];
      };
  in {
    match = [(requestMatch hostname route.match)];
    handle =
      (
        if route.authPolicy == null
        then []
        else if authProvider == null
        then [
          {
            handler = "authenticator";
            portal_name = route.authPolicy;
            route_matcher = "*";
          }
        ]
        else [(forwardAuthHandler authProvider)] ++ lib.optional ((authProvider.streamReauth or null) != null) (streamReauthHandler authProvider)
      )
      ++ lib.optional (otherHeaders != {}) {
        handler = "headers";
        response.set = otherHeaders;
      }
      ++ lib.optional (gatedCacheHeaders != {}) {
        handler = "headers";
        response = {
          require.status_code = [200 206 304];
          set = gatedCacheHeaders;
        };
      }
      ++ actionHandlers {
        inherit (route) action;
        inherit endpoint fallbacks hostname staticRoots;
        stripUpstreamCookies = authProvider.stripUpstreamCookies or [];
      };
  };

  mkRelayRoute = {
    endpoint,
    hostname,
  }:
    mkHttpRoute {
      inherit endpoint hostname;
      route = {
        match = {
          paths = [];
          absentQueryParams = [];
        };
        action = {
          type = "proxy";
          endpoint = endpoint.name;
          stripPrefix = null;
        };
        authPolicy = null;
        responseHeaders = {};
      };
    };

  mkRedirectRoute = {
    from,
    to,
    status ? 301,
    preservePath ? true,
  }:
    mkHttpRoute {
      hostname = from;
      route = {
        match = {
          paths = [];
          absentQueryParams = [];
        };
        action = {
          type = "redirect";
          inherit to status;
          preserveUri = preservePath;
        };
        authPolicy = null;
        responseHeaders = {};
      };
    };
}
