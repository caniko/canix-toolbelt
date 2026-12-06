# Default-browser connections

`homeModules.browser-connection` gives frameworks browser automation without
Electron. At connection time it finds the user's XDG default and opens an
isolated profile. Firefox/Floorp use geckodriver; Chromium-family browsers use
chromedriver. Unsupported defaults fail without fallback.

For Nix-wrapped Gecko browsers, a temporary launcher beside the selected
package's copied `platform.ini` exposes the actual Gecko version to geckodriver
without parsing Floorp's branded `--version`. It calls the original wrapper,
preserving environment and arguments, and is removed with the profile.
Ambiguous package metadata fails without fallback.

```nix
{
  imports = [inputs.canix-toolbelt.homeModules.browser-connection];
  canix-toolbelt.browserConnection.enable = true;
  # Set this for SSH sessions or hosts without a graphical display.
  canix-toolbelt.browserConnection.headless = true;
}
```

For custom desktop launchers, set an explicit override:

```nix
canix-toolbelt.browserConnection.browser = {
  family = "firefox";
  executable = lib.getExe config.programs.floorp.package;
  arguments = [];
};
```

`lib.browserConnection.mkAdapter { inherit pkgs; }` returns the adapter package,
executable argv and native operation inventory.
`canix-toolbelt.browserConnection.adapters.opencode` exposes that command and
inventory to frameworks. OpenCode's fork supplies the consumer
module `homeModules.browser-connection`, enabled through
`programs.opencode.browserConnection.enable`.

Frameworks can reuse default discovery and WebDriver lifecycle
(`runtime/browser_connection.py`) or write adapters for their own protocols.
OpenCode maps commands and results in `runtime/opencode_browser.py`, using
versioned, bounded JSON lines over private pipes. Frameworks own one process per
session and close it on session move, deletion or plugin unload. No
unauthenticated browser endpoint is published.

The adapter advertises only implemented operations, including tabs, navigation,
semantic DOM snapshots with browser-computed accessible roles/names, input,
frames, evaluation, dialogs, screenshots, uploads/drop and capture retrieval. OpenCode
Desktop's executor handles Chromium profiling, Lighthouse, traffic/console
recording, download capture and desktop Review previews. The browser runs on
the backend: `localhost` reaches that host.

Bounded runtime tests:

```sh
python3 -m unittest discover -s runtime -p test_browser_connection.py -v
```

Flake checks: `browser-connection-eval` (disabled/enabled wiring),
`browser-connection-runtime` (discovery/isolation), `browser-connection-smoke`
(real headless Floorp: form inputs, click/wait, frames, screenshots, capture retrieval).
