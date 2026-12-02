{
  lib,
  modulesPath,
  pkgs,
  username,
  ...
}: let
  laptopKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDaci07bJRxAFOdZIX+INNbEVmXhERlKShpfVoGRPga/";

  # Keys that may only open forwardings: no shell, no pty, no agent or X11.
  # Each lives on a device that is easier to lose than the laptop.
  tunnelOnly = key: ''restrict,port-forwarding,command="${pkgs.shadow}/bin/nologin" ${key}'';

  # What a tunnel-only login gets instead of a shell. `ssh -N` never asks for
  # one, so this is only reached by clients that open a session to keep the
  # connection alive: they get a quiet, open channel rather than a disconnect.
  tunnelSession = pkgs.writeShellScript "tunnel-session" ''
    echo "This account only carries SSH tunnels." >&2
    exec ${pkgs.coreutils}/bin/sleep infinity
  '';
in {
  imports = [
    ../../modules
    "${modulesPath}/profiles/minimal.nix"
    "${modulesPath}/profiles/qemu-guest.nix"
  ];

  # ============================= What this machine is =============================

  # A small rented VPS abroad (1 vCPU, 1 GB RAM, 15 GB disk) whose only job is
  # to terminate SSH tunnels. The workstation's ssh-tunnel, the LAN router
  # and a phone all dial in here, so every proxied fetch depends on it.
  #
  # sshd listens on :22, not :443. Since 2026-12 inbound TCP 80 and 443 to
  # this address are dropped somewhere on the way in: a capture on the box
  # showed those SYNs never arriving, while other ports got through. Do not
  # move sshd back to 443 without probing it first -- the firewall opens only
  # sshd's port, so a wrong one locks the machine out.
  #
  # Too small to evaluate nixpkgs, let alone build: the closure is built on
  # the workstation and pushed with
  #   nixos-rebuild switch --flake .#vega --target-host root@<host>
  # so this box only ever receives store paths.

  # ============================= SSH =============================

  services.openssh = {
    enable = true;
    ports = [22];
    # All three, so the fingerprint every client already trusts survives the
    # move from Debian: the keys themselves were carried over on install.
    hostKeys = [
      {
        type = "ed25519";
        path = "/etc/ssh/ssh_host_ed25519_key";
      }
      {
        type = "ecdsa";
        path = "/etc/ssh/ssh_host_ecdsa_key";
      }
      {
        type = "rsa";
        bits = 4096;
        path = "/etc/ssh/ssh_host_rsa_key";
      }
    ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # Deploys land as root, with the laptop key only.
      PermitRootLogin = "prohibit-password";
      X11Forwarding = false;
      # Groups rather than names: the people using this box are not named in a
      # public repository.
      AllowGroups = ["root" "wheel" "tunnel"];
    };
    # Tunnel users: forwarding and nothing else.
    extraConfig = ''
      Match Group tunnel
        AllowTcpForwarding yes
        AllowAgentForwarding no
        AllowStreamLocalForwarding no
        PermitTunnel no
        PermitTTY no
        X11Forwarding no
        ForceCommand ${tunnelSession}
    '';
  };

  users.users.root.openssh.authorizedKeys.keys = [laptopKey];

  users.users.${username}.openssh.authorizedKeys.keys = [
    laptopKey
    # The LAN router's autossh tunnel.
    (tunnelOnly "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL3aYDl9eaH+XWtIb249xeRmJDu/RQO77Myl5YIS/Lfv")
    # The phone.
    (tunnelOnly "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINL7vRSKovX4Rawb+LdF4+jhKAVUwDbIT5xvz0URKwjj")
  ];

  # Other people's tunnel accounts are not declared here, to keep them out of
  # this public repository. They are created by hand into this group --
  #   useradd -u UID -U -G tunnel -M -d /home/NAME NAME
  # -- and sshd reads their keys from ~/.ssh/authorized_keys. mutableUsers
  # (the default) is what keeps such accounts across rebuilds.
  users.groups.tunnel = {};
  users.mutableUsers = true;

  # ============================= Host specifics =============================

  # The provider boots BIOS from a single ext4 partition.
  boot.loader.grub = {
    enable = true;
    device = "/dev/sda";
    # /boot sits on the 15 GB root, so old kernels are not free.
    configurationLimit = 5;
  };

  fileSystems."/" = {
    device = "/dev/disk/by-uuid/151c4b9d-5374-434f-aa92-6e11ac69cd80";
    fsType = "ext4";
  };

  # 1 GB of RAM: swap is what keeps an activation from being OOM-killed.
  # With a size, NixOS creates the file itself if it is missing.
  swapDevices = [
    {
      device = "/swapfile";
      size = 1024;
    }
  ];

  # The provider gives a static address and no DHCP. eth0 rather than a
  # predictable name: Debian ran with net.ifnames=0, and keeping the name
  # avoids guessing what the virtio NIC would be called otherwise.
  networking = {
    hostName = "vega";
    usePredictableInterfaceNames = false;
    useDHCP = false;
    interfaces.eth0.ipv4.addresses = [
      {
        address = "45.151.68.245";
        prefixLength = 24;
      }
    ];
    defaultGateway = "45.151.68.1";
    nameservers = ["46.254.22.138" "46.254.23.138"];
  };

  # The provider's panel resets the root password through the guest agent.
  services.qemuGuest.enable = true;

  # Every deploy is a full closure push; keep a few generations, not a week.
  nix.gc.options = "--delete-older-than 3d";

  # Nothing interactive runs here.
  documentation.enable = lib.mkForce false;

  time.timeZone = "UTC";
  i18n.defaultLocale = "en_US.UTF-8";

  system.stateVersion = "26.05";
}
