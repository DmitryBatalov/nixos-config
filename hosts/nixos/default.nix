{username, ...}: {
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

    # Change the tunnel endpoint here and nowhere else: the user service, the
    # chromium flag, Rider's proxychains config and the nix-daemon env all
    # derive from these.
    proxy = {
      nixDaemon.enable = true;
      remote = {
        # Load-bearing. Everything that reaches the network through the proxy
        # depends on it: chromium, Rider, and every nix-daemon fetch including
        # cache.nixos.org, so builds stop working without it.
        #
        # The address is gamma, a relay inside the country; port 2222 there is
        # passed straight through to sshd on vega, the exit abroad. So the
        # login and the host key are vega's, and the public address of the
        # tunnel is vega's too. To change the exit, edit hosts/gamma, not this.
        host = "2.56.89.98";
        user = "dmitry";
        port = 2222;
      };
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
