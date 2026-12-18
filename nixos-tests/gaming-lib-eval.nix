{pkgs}: let
  gaming = import ../lib/gaming.nix;
  udevRule = gaming.disableUsbGamepadLeds {
    vendorId = "054c";
    productId = "09cc";
    manufacturer = "Sony Interactive Entertainment";
  };
in
  assert gaming.steam.ds4Evdev.env.SDL_JOYSTICK_HIDAPI_PS4 == "0";
  assert gaming.steam.fnaVulkan.args == ["-gldevice:Vulkan"];
  assert pkgs.lib.hasInfix ''ATTRS{idVendor}=="054c"'' udevRule;
  assert pkgs.lib.hasInfix ''ATTRS{idProduct}=="09cc"'' udevRule;
  assert pkgs.lib.hasInfix ''ATTRS{manufacturer}=="Sony Interactive Entertainment"'' udevRule;
  assert !(builtins.tryEval (gaming.disableUsbGamepadLeds {
    vendorId = "zzzz";
    productId = "09cc";
    manufacturer = "Sony";
  })).success;
    pkgs.runCommand "gaming-lib-eval" {} ''touch "$out"''
