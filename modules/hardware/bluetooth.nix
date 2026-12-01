{
  config,
  lib,
  ...
}: let
  cfg = config.local.hardware.bluetooth;
in {
  options.local.hardware.bluetooth.enable =
    lib.mkEnableOption "Bluetooth and the Blueman applet";

  config = lib.mkIf cfg.enable {
    hardware.bluetooth.enable = true;
    services.blueman.enable = true;

    # btusb suspends the controller after two idle seconds, and SCO does not
    # survive it: the kernel forgets the link while the controller keeps sending
    # packets for it ("SCO packet for unknown connection handle" in dmesg), so a
    # headset microphone dies mid-call and takes the A2DP stream with it when
    # the profile switches back. SCO carries every headset microphone, so this
    # is not specific to one pair of headphones.
    #
    # The cost is a controller that never sleeps, which on a laptop is a little
    # idle power. Remove this and the udev rule below to go back to the default.
    boot.extraModprobeConfig = "options btusb enable_autosuspend=0";

    # The module option alone is not enough: systemd's 60-autosuspend.hwdb tags
    # Intel Bluetooth controllers ID_AUTOSUSPEND=1, and 60-autosuspend.rules
    # then writes power/control=auto on every boot, bypassing btusb. This rule
    # runs later (99-local.rules) and keeps any USB Bluetooth controller
    # (device class e0) awake.
    services.udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{bDeviceClass}=="e0", TEST=="power/control", ATTR{power/control}="on"
    '';
  };
}
