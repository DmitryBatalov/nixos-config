{
  config,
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

  # WireGuard exit, see "WireGuard exit via euler" below.
  wgNet = "10.66.0";
  wgPort = 51820;
  tproxyPort = 12345;
  socksPort = 1080;
  wgExitLink = "/var/lib/wg-exit/exit.link";

  wgExitConfig = pkgs.writeShellApplication {
    name = "wg-exit-config";
    runtimeInputs = [pkgs.jq pkgs.coreutils config.services.xray.package];
    text = ''
      umask 077
      mkdir -p /run/wg-exit

      # vless://UUID@HOST:PORT?k=v&...#label
      link=$(tr -d '\n' < ${wgExitLink})
      link=''${link#vless://}
      link=''${link%%#*}
      uuid=''${link%%@*}
      rest=''${link#*@}
      hostport=''${rest%%\?*}
      query=''${rest#*\?}
      param() { tr '&' '\n' <<< "$query" | sed -n "s/^$1=//p"; }

      jq -n \
        --arg id "$uuid" \
        --arg host "''${hostport%:*}" \
        --argjson port "''${hostport##*:}" \
        --arg sni "$(param sni)" \
        --arg pbk "$(param pbk)" \
        --arg sid "$(param sid)" \
        --arg fp "$(param fp)" \
        '{
          # No access log: it would record every site each peer visits.
          log: { loglevel: "warning", access: "none" },
          inbounds: [{
            tag: "wg-peers",
            listen: "0.0.0.0",
            port: ${toString tproxyPort},
            protocol: "dokodemo-door",
            settings: { network: "tcp,udp", followRedirect: true },
            streamSettings: { sockopt: { tproxy: "tproxy" } },
            sniffing: { enabled: true, destOverride: [ "http", "tls", "quic" ], routeOnly: true }
          }, {
            # For clients that can only speak SSH: they forward a local port
            # here (ssh -L) and leave through the same exit as the peers.
            tag: "ssh-clients",
            listen: "127.0.0.1",
            port: ${toString socksPort},
            protocol: "socks",
            settings: { auth: "noauth", udp: false }
          }],
          outbounds: [{
            tag: "exit",
            protocol: "vless",
            settings: { vnext: [{ address: $host, port: $port, users: [{ id: $id, encryption: "none" }] }] },
            streamSettings: {
              network: "xhttp",
              xhttpSettings: { path: "/", mode: "auto" },
              security: "reality",
              realitySettings: { serverName: $sni, publicKey: $pbk, shortId: $sid, fingerprint: $fp }
            }
          }]
        }' > /run/wg-exit/xray.new.json
      xray run -test -config /run/wg-exit/xray.new.json >/dev/null
      mv /run/wg-exit/xray.new.json /run/wg-exit/xray.json
    '';
  };
in {
  imports = [
    ../../modules
    "${modulesPath}/profiles/minimal.nix"
    "${modulesPath}/profiles/qemu-guest.nix"
  ];

  # ============================= What this machine is =============================

  # A small rented VPS inside the country (1 vCPU, 1 GB RAM, 15 GB disk) that
  # relays SSH to vega, the tunnel exit abroad. It exists so that clients
  # know one domestic address, and the exit behind it can change in one
  # place. See "Relay to vega" below. Its own sshd, on :443, is for
  # administration and for ProxyJump.
  #
  # Too small to evaluate nixpkgs, let alone build: the closure is built on
  # the workstation and pushed with
  #   nixos-rebuild switch --flake .#gamma --target-host root@<host> (port 443)
  # so this box only ever receives store paths.

  # ============================= SSH =============================

  services.openssh = {
    enable = true;
    ports = [443];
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
    hostName = "gamma";
    usePredictableInterfaceNames = false;
    useDHCP = false;
    interfaces.eth0.ipv4.addresses = [
      {
        address = "2.56.89.98";
        prefixLength = 24;
      }
    ];
    defaultGateway = "2.56.89.1";
    nameservers = ["46.254.22.138" "46.254.23.138"];
  };

  # ============================= Relay to vega =============================

  # TCP :2222 here is vega's sshd. The connection is passed through as is, so
  # a client authenticates to vega and sees vega's host key; nothing about
  # that client has to exist on this machine. To move every client to
  # another exit, change the two addresses below.
  networking.nat = {
    enable = true;
    externalInterface = "eth0";
    forwardPorts = [
      {
        proto = "tcp";
        sourcePort = 2222;
        destination = "45.151.68.245:22";
      }
    ];
    # The relayed connection leaves through the interface it came in on, so
    # without this vega would answer the client directly and the client
    # would drop the reply. The cost: vega sees every client as this host.
    extraCommands = ''
      iptables -w -t nat -A nixos-nat-post -o eth0 -p tcp -d 45.151.68.245 --dport 22 -j MASQUERADE
    '';
  };

  # ============================= WireGuard exit via euler =============================

  # A second way in, for people who should not need an SSH client. WireGuard
  # gets through between domestic addresses (tested 2026-12-03), but not
  # across the border, so it ends here: everything a peer sends is taken by
  # Xray through a transparent proxy and carried abroad as VLESS + Reality
  # over XHTTP, which the border filter lets through at full speed.
  #
  # The exit's credentials are a vless:// client link, kept out of the
  # repository in wgExitLink (root, 0600). Without that file Xray does not
  # start and peers get no traffic; the SSH relay above is unaffected.
  # Peers are named only by address here; who is who is not written down
  # in this public repository.

  networking.wireguard.interfaces.wg0 = {
    ips = ["${wgNet}.1/24"];
    listenPort = wgPort;
    privateKeyFile = "/var/lib/wireguard/wg0.key";
    generatePrivateKeyFile = true;
    peers = [
      {
        publicKey = "/Om10Yp0MlmBZmgQ+mSkTVNy7Zq8WnFIz+3H0I0H7gI=";
        allowedIPs = ["${wgNet}.2/32"];
      }
      {
        publicKey = "PfdnveSCuLCouK61vvA/XpV8dqp6uAZHPYLINvIecTk=";
        allowedIPs = ["${wgNet}.3/32"];
      }
      {
        publicKey = "OtGYecgYDQPMtiGRBFams3NIpv/kGk35T+DmVhjbHEU=";
        allowedIPs = ["${wgNet}.4/32"];
      }
    ];
  };

  networking.firewall = {
    allowedUDPPorts = [wgPort];
    # Tproxied packets still carry their real destination when they reach
    # INPUT, so the firewall has to let everything from peers in.
    trustedInterfaces = ["wg0"];
    # TPROXY hands every TCP and UDP packet from a peer to Xray, unless it is
    # meant for a private address. Only traffic arriving on wg0 is touched,
    # so this host's own connections, the relay and sshd never go near it.
    extraCommands = ''
      ${pkgs.iproute2}/bin/ip rule del fwmark 1 lookup 100 2>/dev/null || true
      ${pkgs.iproute2}/bin/ip rule add fwmark 1 lookup 100
      ${pkgs.iproute2}/bin/ip route replace local 0.0.0.0/0 dev lo table 100

      iptables -w -t mangle -N wg-exit 2>/dev/null || true
      iptables -w -t mangle -F wg-exit
      for net in 0.0.0.0/8 10.0.0.0/8 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 255.255.255.255/32; do
        iptables -w -t mangle -A wg-exit -d "$net" -j RETURN
      done
      iptables -w -t mangle -A wg-exit -p tcp -j TPROXY --on-port ${toString tproxyPort} --tproxy-mark 1
      iptables -w -t mangle -A wg-exit -p udp -j TPROXY --on-port ${toString tproxyPort} --tproxy-mark 1
      iptables -w -t mangle -C PREROUTING -i wg0 -j wg-exit 2>/dev/null \
        || iptables -w -t mangle -A PREROUTING -i wg0 -j wg-exit

      # Everything a peer may reach abroad is delivered locally to Xray, so
      # nothing from wg0 ever needs forwarding. What would be forwarded is
      # the private ranges skipped above: other peers and the provider's
      # internal network. Peers are other people; keep them out of both.
      iptables -w -C FORWARD -i wg0 -j DROP 2>/dev/null \
        || iptables -w -I FORWARD -i wg0 -j DROP
    '';
    extraStopCommands = ''
      iptables -w -D FORWARD -i wg0 -j DROP 2>/dev/null || true
      iptables -w -t mangle -D PREROUTING -i wg0 -j wg-exit 2>/dev/null || true
      iptables -w -t mangle -F wg-exit 2>/dev/null || true
      iptables -w -t mangle -X wg-exit 2>/dev/null || true
      ${pkgs.iproute2}/bin/ip rule del fwmark 1 lookup 100 2>/dev/null || true
    '';
  };

  # Builds Xray's config from the link at start, so the credentials never
  # enter the Nix store.
  systemd.services.wg-exit-config = {
    description = "Generate the Xray client config from the exit link";
    before = ["xray.service"];
    requiredBy = ["xray.service"];
    unitConfig.ConditionPathExists = wgExitLink;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = lib.getExe wgExitConfig;
    };
  };

  services.xray = {
    enable = true;
    settingsFile = "/run/wg-exit/xray.json";
  };
  systemd.services.xray = {
    after = ["wg-exit-config.service"];
    restartTriggers = [wgExitConfig];
    unitConfig.ConditionPathExists = wgExitLink;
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
