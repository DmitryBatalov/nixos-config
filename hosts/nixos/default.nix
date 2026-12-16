{
  pkgs,
  username,
  ...
}: let
  wgAddress = "10.66.0.4";
  wgTable = "51820";
in {
  imports = [
    ../../modules

    # Include the results of the hardware scan.
    ./hardware-configuration.nix
  ];

  # ============================= What this machine is =============================

  local = {
    # Daily restic snapshot of $HOME to Yandex Disk. The password, the rclone
    # token and any extra excludes live in /var/lib/restic, outside this
    # repository -- see modules/backup.nix.
    backup.enable = true;

    certs.russianTrusted.enable = true;
    overlays.unstable.enable = true;

    networking = {
      networkManager.enable = true;
      bambuDiscovery.enable = true;
      extraHosts = ''
        192.168.1.1 keenetic.local
      '';
    };

    # The local SOCKS5 address stays fixed: Xray, the chromium flag and the
    # nix-daemon environment all derive from it.
    # Its traffic, and only its traffic, leaves through Xray straight to the
    # exit server abroad, a nix cache mirror (the link is in
    # /var/lib/xray-exit, root-only). Before 2026-12-16 it went over wg0 below
    # to gamma, whose uplink now drops connections to hosting abroad.
    proxy = {
      nixDaemon.enable = true;
      exit.enable = true;
    };

    desktop = {
      enable = true;
      sway.enable = true;
      audio.enable = true;
      fonts.enable = true;
    };

    # Privileged cluster access gated on the hardware token. What gets
    # encrypted is not an admin kubeconfig but that of a narrow minter
    # identity, whose only power is issuing short-lived tokens to the two
    # accounts named below. The cluster-side manifest lives with the cluster.
    k8s.access = {
      enable = true;
      # The namespace and the two account names are NOT here: they name a
      # cluster-admin account on a real cluster, and this repository is public.
      # They live in /etc/k8s/clusters/NAME/accounts, root-owned, beside each
      # cluster's credential.

      # Adds the admin's own profile so `sudo nvim` and friends keep resolving.
      # Root-owned store path behind a symlink in /etc, so the user cannot
      # rewrite it. Its twin ~/.nix-profile/bin is a symlink in $HOME and must
      # never appear here.
      sudoSecurePath = [
        "/run/wrappers/bin"
        "/etc/profiles/per-user/dmitry/bin"
        "/run/current-system/sw/bin"
      ];
    };

    # Google Cloud administration behind the same token: `sudo gcp <gcloud
    # args>`. The key and the project live in /etc/gcp, outside this repository.
    gcp.access.enable = true;

    hardware = {
      bluetooth.enable = true;
      fido2.enable = true;
      laptop = {
        enable = true;
        # ThinkBook: a ~60% charge cap, toggled from waybar.
        conservationToggle.enable = true;
      };
      printers.enable = true;
      vialKeyboard.enable = true;
    };

    virtualisation = {
      docker = {
        # Retired, and the docker group went with it -- that was the whole point:
        # membership was root-equivalent with no password. Old images and volumes
        # stay in /var/lib/docker and come back if this is flipped, until that
        # directory is removed by hand.
        enable = false;

        # The only daemon now. Containers run as this user in a user namespace,
        # so "root" inside one is an unprivileged uid outside.
        rootless = true;
      };
      # Off: no VM had run here since the move to qemu:///session, and keeping
      # the module meant keeping the system libvirtd, which an agent prompt
      # turns into root on one wheel authentication. The old domains and disks
      # have been deleted. NixOS VM tests do not need this: they run QEMU on
      # /dev/kvm from the nix build sandbox.
      libvirt.enable = false;
    };
  };

  # Unused by the proxy since it moved to local.proxy.exit (2026-12-16), kept to
  # go back: exit.enable = false and bindAddress = wgAddress above.
  # A split tunnel through gamma and its Xray exit, carrying only what goes
  # through the SOCKS5 proxy. The tunnel's routes live in their own table,
  # not in the default route, and only packets sourced from wgAddress, where
  # the proxy binds its outgoing connections, look that table up. Everything
  # else, DNS included, goes out directly. With wg0 down the address is gone,
  # so the proxy fails closed instead of leaking out directly.
  networking.wg-quick.interfaces.wg0 = {
    address = ["${wgAddress}/32"];
    table = wgTable;
    postUp = "${pkgs.iproute2}/bin/ip rule add from ${wgAddress} lookup ${wgTable}";
    preDown = "${pkgs.iproute2}/bin/ip rule del from ${wgAddress} lookup ${wgTable}";
    # Root-only, outside /home: anything running as the user could otherwise
    # read it and join gamma as this peer.
    privateKeyFile = "/var/lib/wireguard/gamma.key";
    peers = [
      {
        publicKey = "XfjqUXQM7Op4yrQypKNrZK7sKGYxycN9+tVH2+i01kE=";
        endpoint = "2.56.89.98:51820";
        allowedIPs = ["0.0.0.0/0"];
        persistentKeepalive = 25;
      }
    ];
  };

  # ============================= Host specifics =============================

  # Signs every path this store builds, so atlas can import a deploy without
  # its user being a trusted nix user. Root-only and outside this repository;
  # the public half is in hosts/atlas.
  nix.settings.secret-key-files = ["/etc/nix/signing.key"];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "nixos";

  users.users.${username}.description = username;

  time.timeZone = "Europe/Samara";
  console.keyMap = "ru";

  i18n = {
    defaultLocale = "en_US.UTF-8";

    supportedLocales = [
      "en_US.UTF-8/UTF-8"
      "ru_RU.UTF-8/UTF-8"
    ];

    extraLocaleSettings = {
      LC_ADDRESS = "ru_RU.UTF-8";
      LC_IDENTIFICATION = "ru_RU.UTF-8";
      LC_MEASUREMENT = "ru_RU.UTF-8";
      LC_MONETARY = "ru_RU.UTF-8";
      LC_NAME = "ru_RU.UTF-8";
      LC_NUMERIC = "ru_RU.UTF-8";
      LC_PAPER = "ru_RU.UTF-8";
      LC_TELEPHONE = "ru_RU.UTF-8";
      LC_TIME = "ru_RU.UTF-8";
    };
  };

  system.stateVersion = "25.11";
}
