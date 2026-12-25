{
  config,
  lib,
  pkgs,
  username,
  ...
}: let
  cfg = config.local.proxy;
  socks = "socks5h://${cfg.socksAddress}:${toString cfg.socksPort}";

  # Turns the exit link into Xray's client config: a SOCKS5 inbound on the
  # local proxy address, a VLESS + Reality (XHTTP) outbound to the server.
  exitConfig = pkgs.writeShellApplication {
    name = "xray-exit-config";
    runtimeInputs = [pkgs.jq pkgs.coreutils pkgs.gnused config.services.xray.package];
    text = ''
      umask 077
      mkdir -p /run/xray-exit

      # vless://UUID@HOST:PORT?k=v&...#label
      link=$(tr -d '\n' < ${cfg.exit.linkFile})
      link=''${link#vless://}
      link=''${link%%#*}
      uuid=''${link%%@*}
      rest=''${link#*@}
      hostport=''${rest%%\?*}
      query=''${rest#*\?}
      param() { tr '&' '\n' <<< "$query" | sed -n "s/^$1=//p"; }
      path=$(param path | sed 's/%2F/\//g')

      jq -n \
        --arg id "$uuid" \
        --arg host "''${hostport%:*}" \
        --argjson port "''${hostport##*:}" \
        --arg sni "$(param sni)" \
        --arg pbk "$(param pbk)" \
        --arg sid "$(param sid)" \
        --arg fp "$(param fp)" \
        --arg path "''${path:-/}" \
        --arg mode "$(param mode)" \
        '{
          # No access log: it would record every site visited.
          log: { loglevel: "warning", access: "none" },
          inbounds: [{
            listen: "${cfg.exit.listenAddress}",
            port: ${toString cfg.socksPort},
            protocol: "socks",
            settings: { auth: "noauth", udp: false }
          }],
          outbounds: [{
            protocol: "vless",
            settings: { vnext: [{ address: $host, port: $port, users: [{ id: $id, encryption: "none" }] }] },
            streamSettings: {
              network: "xhttp",
              xhttpSettings: {
                path: $path,
                mode: (if $mode == "" then "auto" else $mode end),
                # Several connections of a few minutes each instead of one
                # that lasts all day: the server poses as a package mirror,
                # whose clients fetch in bursts. Ranges are drawn per
                # connection, so there is no fixed rhythm either.
                extra: {
                  xmux: {
                    maxConcurrency: "16-32",
                    hMaxRequestTimes: "300-800",
                    hMaxReusableSecs: "300-900"
                  }
                }
              },
              security: "reality",
              realitySettings: { serverName: $sni, publicKey: $pbk, shortId: $sid, fingerprint: $fp }
            }
          }]
        }' > /run/xray-exit/config.new.json
      xray run -test -config /run/xray-exit/config.new.json >/dev/null
      mv /run/xray-exit/config.new.json /run/xray-exit/config.json
    '';
  };
in {
  # The single source of truth for the local SOCKS5 listener. Its transport
  # can change without touching consumers: the home-manager side reads the
  # address through `osConfig` rather than repeating it.
  options.local.proxy = {
    socksAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Address the local SOCKS5 proxy listens on.";
    };

    socksPort = lib.mkOption {
      type = lib.types.port;
      default = 1081;
      description = "Port the local SOCKS5 proxy listens on.";
    };

    bindAddress = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "10.66.0.4";
      description = ''
        Source address for the proxy's outgoing connections. A policy-routing
        rule on this address can then send proxied traffic, and only that,
        through a tunnel.
      '';
    };

    nixDaemon.enable =
      lib.mkEnableOption "routing every nix-daemon HTTP fetch through the local SOCKS5 proxy";

    exit = {
      enable = lib.mkEnableOption ''
        Xray as the SOCKS5 proxy, leaving through a VLESS + Reality (XHTTP)
        server. It replaces the user's microsocks service (ssh-tunnel)'';

      linkFile = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/xray-exit/exit.link";
        description = ''
          The server's client link (vless://…), one line. Root-only and outside
          this repository: whoever reads it can use the server as this client.
        '';
      };

      listenAddress = lib.mkOption {
        type = lib.types.str;
        default = cfg.socksAddress;
        defaultText = lib.literalExpression "config.local.proxy.socksAddress";
        example = "0.0.0.0";
        description = ''
          Address Xray listens on, when it differs from the one this machine's
          own clients use: 0.0.0.0 serves the proxy to the LAN as well. It has
          no authentication, and the firewall port is left for the host to open.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.exit.enable {
      assertions = [
        {
          assertion = cfg.bindAddress == null;
          message = "local.proxy: bindAddress is microsocks', Xray (exit.enable) does not use it";
        }
      ];

      # A system service, not a user one: only root can read the link, and a
      # file the user can read is readable by anything running as the user.
      systemd.services.xray-exit-config = {
        description = "Generate the Xray client config from the exit link";
        before = ["xray.service"];
        requiredBy = ["xray.service"];
        unitConfig.ConditionPathExists = cfg.exit.linkFile;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe exitConfig;
        };
      };

      services.xray = {
        enable = true;
        settingsFile = "/run/xray-exit/config.json";
      };
      systemd.services.xray = {
        after = ["xray-exit-config.service"];
        restartTriggers = [exitConfig];
        unitConfig.ConditionPathExists = cfg.exit.linkFile;
      };

      # The Waybar switch starts and stops it without a password: only this
      # unit, only these verbs, only for the desktop user.
      security.polkit.extraConfig = ''
        polkit.addRule(function(action, subject) {
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("unit") == "xray.service" &&
              ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0 &&
              subject.user == "${username}") {
            return polkit.Result.YES;
          }
        });
      '';
    })

    (lib.mkIf cfg.nixDaemon.enable {
      # Routes ALL of nix-daemon's HTTP fetches through the tunnel, including
      # cache.nixos.org.
      #
      # cache.nixos.org used to go direct to avoid a SOCKS5 dependency for cached
      # builds. That broke on 2026-08-17: cache.nixos.org is Fastly anycast, and
      # our ISP's routing to 3 of its 4 IPs is blackholed -- TCP connects, then
      # packets are silently dropped. Only 151.101.65.91 answered (the others
      # timed out), so which IP curl picked decided whether a build worked. The
      # daemon opens many parallel connections, most landed on dead POPs, its
      # curl threads wedged and it died with SIGABRT ("Nix daemon disconnected
      # unexpectedly").
      #
      # Through the tunnel: 8/8 requests OK at ~0.35s. Pinning the one good IP
      # via extraHosts would be faster (~0.19s) but throws away anycast failover
      # and breaks silently when Fastly rotates POPs.
      #
      # Trade-off accepted: the tunnel is now a hard dependency for every build.
      # If builds start timing out, check the proxy (xray, or ssh-tunnel and
      # wg0) first -- systemd can report the SOCKS listener active even when the
      # tunnel carries no traffic.
      #
      # Side effect worth knowing: fetchurl lists these in its impureEnvVars, so
      # every fixed-output derivation inherits the proxy from here too.
      systemd.services.nix-daemon.environment = {
        https_proxy = socks;
        http_proxy = socks;
        all_proxy = socks;
        no_proxy = "localhost,127.0.0.1";
      };
    })
  ];
}
