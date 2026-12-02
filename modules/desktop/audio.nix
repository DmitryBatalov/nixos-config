{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.local.desktop.audio;
in {
  options.local.desktop.audio.enable =
    lib.mkEnableOption "PipeWire, plus the WirePlumber routing rules for this laptop";

  config = lib.mkIf cfg.enable {
    security.rtkit.enable = true;

    environment.systemPackages = with pkgs; [
      sox # audio recording (used by Claude Code /voice)
    ];

    services = {
      pulseaudio.enable = false;

      pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;

        # No quantum override here. There used to be one asking for 32 frames,
        # and it never took effect: written as nested Nix attributes it became
        # nested JSON, while PipeWire wants the flat key "default.clock.quantum".
        # The graph ran at the upstream default of 1024 the whole time. Quoting
        # the keys would have "fixed" it into a graph that wakes up every 0.67 ms
        # -- which is the opposite of what Bluetooth headsets need, and nothing
        # here asks for low latency.

        # module-x11-bell plays a sound when an X11 client rings the bell. Under
        # sway that means only Xwayland, and when Xwayland exits the module's
        # I/O error handler segfaults the whole pipewire daemon. The flat,
        # quoted key is what the stock pipewire.conf condition checks.
        extraConfig.pipewire."10-no-x11-bell" = {
          "context.properties" = {"module.x11.bell" = false;};
        };

        wireplumber.extraConfig = {
          # Every codec except LDAC. With LDAC the FreeBuds went silent while
          # PipeWire reported the stream as running, with no error logged;
          # switching the same connection to AAC brought the sound back. The
          # headset only offers LDAC with its dual connection turned off.
          # This list also gates the HFP (microphone) codecs. Only narrowband
          # cvsd is left: with the wideband ones (msbc, lc3) the SCO link kept
          # failing right after connect on the Intel AX201 ("SCO packet for
          # unknown connection handle"), and the A2DP stream came back silent.
          # Remove the block to go back to all codecs.
          "10-bluetooth-codecs" = {
            "monitor.bluez.properties" = {
              "bluez5.codecs" = ["sbc" "sbc_xq" "aac" "cvsd"];
            };
          };

          # Boost Bluetooth sink priority so it's always preferred
          "10-bluetooth-priority" = {
            "monitor.bluez.rules" = [
              {
                matches = [{"node.name" = "~bluez_output.*";}];
                actions.update-props = {
                  "priority.session" = 2000;
                  "priority.driver" = 2000;
                };
              }
            ];
          };

          # Force Speaker profile instead of Headphones on the laptop sound card
          "10-laptop-speaker-profile" = {
            "monitor.alsa.rules" = [
              {
                matches = [{"device.name" = "alsa_card.pci-0000_00_1f.3-platform-skl_hda_dsp_generic";}];
                actions.update-props = {
                  "api.alsa.use-acp" = true;
                  "api.acp.auto-profile" = false;
                  "device.profile" = "HiFi (HDMI1, HDMI2, HDMI3, Mic1, Mic2, Speaker)";
                };
              }
            ];
          };

          # Headphones (3.5mm jack) preferred over built-in speakers
          "10-laptop-headphones-defaults" = {
            "monitor.alsa.rules" = [
              {
                matches = [{"node.name" = "~alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Headphones__sink";}];
                actions.update-props = {
                  "priority.session" = 800;
                };
              }
            ];
          };

          # Lower laptop speaker priority so BT, headphones, and dock are preferred
          "10-laptop-speaker-defaults" = {
            "monitor.alsa.rules" = [
              {
                matches = [{"node.name" = "~alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Speaker__sink";}];
                actions.update-props = {
                  "priority.session" = 500;
                };
              }
            ];
          };
        };
      };
    };
  };
}
