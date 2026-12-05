{
  config,
  lib,
  pkgs,
  username,
  ...
}: let
  cfg = config.local.desktop.sway;
in {
  options.local.desktop.sway.enable =
    lib.mkEnableOption "the Sway session, its portal, and the greetd greeter";

  config = lib.mkIf cfg.enable {
    environment.pathsToLink = ["/libexec"];

    programs.sway = {
      enable = true;
      wrapperFeatures.gtk = true;
      extraPackages = with pkgs; [
        swaylock-effects
        swayidle
        waybar
        rofi
        dunst
        libnotify # notify-send, which the brightness keys in sway/config call
        wl-clipboard
        wl-clip-persist
        grim # flameshot's Wayland capture backend (useGrimAdapter=true)
        brightnessctl
        kanshi
        wdisplays
        sysstat
        acpi
        file-roller
        playerctl
        swaykbdd
      ];
      extraSessionCommands = ''
        export MOZ_ENABLE_WAYLAND=1
        export QT_QPA_PLATFORM=wayland
        export QT_WAYLAND_DISABLE_WINDOWDECORATION=1
        export _JAVA_AWT_WM_NONREPARENTING=1
        export SDL_VIDEODRIVER=wayland
        export XDG_SESSION_TYPE=wayland
      '';
    };

    xdg.portal = {
      enable = true;
      wlr.enable = true;
      extraPortals = [pkgs.xdg-desktop-portal-gtk];
    };

    services = {
      greetd = {
        enable = true;
        settings = {
          default_session = {
            command = "${pkgs.tuigreet}/bin/tuigreet --time --remember --cmd sway";
            user = "greeter";
          };
        };
      };
      gvfs.enable = true;
      tumbler.enable = true;
    };

    # home-manager's activation runs at boot, before any login, and its dconf
    # step starts a throwaway D-Bus session. With gvfs installed that session
    # also starts gvfsd-fuse, which has no XDG_RUNTIME_DIR to mount under and
    # falls back to ~/.gvfs; the bus then goes away and leaves a dead FUSE
    # mount that root cannot stat, which fails the nightly backup. dconf needs
    # no virtual filesystems.
    systemd.services."home-manager-${username}".environment.GIO_USE_VFS = "local";
  };
}
