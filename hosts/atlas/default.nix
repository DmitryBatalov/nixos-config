{
  config,
  inputs,
  pkgs,
  username,
  ...
}: {
  imports = [
    ../../modules
    inputs.disko.nixosModules.disko

    ./disk.nix
    # Written by nixos-anywhere --generate-hardware-config on install.
    ./hardware-configuration.nix
  ];

  # ============================= What this machine is =============================

  # A spare laptop as a headless box for containers and long Claude sessions,
  # reached from the workstation over SSH. Deliberately holds no credentials
  # but the proxy's exit link: see local.server in modules/server.nix.

  local = {
    certs.russianTrusted.enable = true;

    networking.networkManager.enable = true;

    # Serves the SOCKS5 proxy to the whole LAN, itself included, in place of
    # the router that used to. The exit link is the one credential on this box:
    # root-only, so the unattended agents cannot read it, and issued to atlas
    # alone, so it can be revoked without touching any other client.
    proxy = {
      nixDaemon.enable = true;
      exit = {
        enable = true;
        listenAddress = "0.0.0.0";
      };
    };

    server = {
      enable = true;
      authorizedKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDaci07bJRxAFOdZIX+INNbEVmXhERlKShpfVoGRPga/"
      ];
      # The workstation's store key (hosts/nixos: nix.settings.secret-key-files).
      trustedSigningKeys = [
        "workstation-1:LXkkvCKzKQeq6Cp7baJJJfA1d+ALK1TO8UrJZwg1DqM="
      ];
    };

    virtualisation.docker.rootless = true;
  };

  # ============================= Host specifics =============================

  environment.systemPackages = [
    pkgs.tmux
    # The workstation's terminal announces itself as xterm-kitty; without its
    # terminfo entry tmux refuses to start over SSH.
    pkgs.kitty.terminfo
    inputs.claude-config.packages.${pkgs.stdenv.hostPlatform.system}.default
    inputs.nixvim-config.packages.${pkgs.stdenv.hostPlatform.system}.default
    # ssh to hosts only reachable through the SOCKS5 proxy, listed in
    # ~/.ssh/config (outside this repository):
    #   ProxyCommand nc -X 5 -x 127.0.0.1:1081 %h %p
    pkgs.netcat-openbsd
  ];

  # The built-in Ethernet is dead (nothing behind its PCIe port), so the box
  # lives on WiFi until a USB adapter arrives -- NetworkManager prefers the
  # cable on its own once there is one. SSID and passphrase are machine
  # details and stay out of this public repository: WIFI_SSID and WIFI_PSK come
  # from a root-only file, delivered on install with --extra-files.
  networking.networkmanager.ensureProfiles = {
    environmentFiles = ["/etc/secrets/wifi.env"];
    profiles.home-wifi = {
      connection = {
        id = "home-wifi";
        type = "wifi";
        autoconnect = true;
      };
      wifi = {
        ssid = "$WIFI_SSID";
        mode = "infrastructure";
      };
      wifi-security = {
        key-mgmt = "wpa-psk";
        psk = "$WIFI_PSK";
      };
      ipv4.method = "auto";
      ipv6.method = "auto";
    };
  };

  # The SOCKS5 proxy, for the LAN (local.proxy.exit above).
  networking.firewall.allowedTCPPorts = [config.local.proxy.socksPort];

  # Plugged in around the clock: holding a ThinkPad battery at 100% wears it
  # out within a year or two. 55-60% ages it least while still leaving hours
  # of runtime through a power cut. thinkpad_acpi exposes the thresholds.
  #
  # On this E14 (BIOS 1.31, EC 1.13) the two files READ BACK SWAPPED: after
  # this runs, sysfs shows start=60 end=55. Writes are correct -- verified by
  # behaviour: with start=78 end=90 written, the battery charged past 78.
  #
  # Not a tmpfiles rule: tmpfiles runs ~2 s before BAT0 appears, and a `w` to a
  # missing path is skipped without a word. The end is widened to 100 first, so
  # neither write can be refused as a start at or above the end, whatever the
  # controller held before.
  systemd.services.battery-charge-thresholds = {
    description = "Hold the battery between 55% and 60%";
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      b=/sys/class/power_supply/BAT0
      for _ in $(seq 30); do
        [ -e "$b/charge_control_end_threshold" ] && break
        sleep 1
      done
      echo 100 > "$b/charge_control_end_threshold"
      echo 55 > "$b/charge_control_start_threshold"
      echo 60 > "$b/charge_control_end_threshold"
    '';
  };

  # Firmware updates from LVFS (`fwupdmgr get-updates`). The BIOS shipped at
  # 1.09 (2020-01), with years of security fixes missing.
  services.fwupd.enable = true;

  # 15 GiB of RAM and no swap partition: compressed swap in memory absorbs the
  # peaks of a few containers plus several agent sessions.
  zramSwap.enable = true;

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "atlas";

  users.users.${username}.description = username;

  time.timeZone = "Europe/Samara";
  i18n.defaultLocale = "en_US.UTF-8";

  system.stateVersion = "26.05";
}
