{
  # Independent steam-config-nix app fragments. Import only the quirks a game
  # needs: disabling SDL2's PS4 HIDAPI path also hides its raw motion sensors.
  steam = {
    ds4Evdev.env.SDL_JOYSTICK_HIDAPI_PS4 = "0";
    fnaVulkan.args = ["-gldevice:Vulkan"];
  };

  # Receivers emulating a DualShock can share Sony's IDs. Match all three
  # attributes on the same USB parent, never a volatile input or hidraw index.
  disableUsbGamepadLeds = {
    vendorId,
    productId,
    manufacturer,
  }:
    assert builtins.match "[0-9a-f]{4}" vendorId != null;
    assert builtins.match "[0-9a-f]{4}" productId != null;
    assert builtins.match "[A-Za-z0-9][A-Za-z0-9 .,()&_-]*" manufacturer != null; ''
      ACTION=="add|change", SUBSYSTEM=="leds", KERNEL=="input[0-9]*:global|input[0-9]*:red|input[0-9]*:green|input[0-9]*:blue", ATTRS{idVendor}=="${vendorId}", ATTRS{idProduct}=="${productId}", ATTRS{manufacturer}=="${manufacturer}", ATTR{brightness}="0"
    '';
}
