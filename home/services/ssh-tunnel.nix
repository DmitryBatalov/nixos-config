{
  lib,
  osConfig,
  pkgs,
  ...
}: let
  proxy = osConfig.local.proxy;
in {
  # These used to live in home/sway/, which had nothing to do with them beyond
  # both being things the graphical session starts.

  systemd.user.services.ssh-add-keys = {
    Unit = {
      Description = "Unlock SSH keys via askpass";
      After = ["graphical-session.target"];
    };
    Service = {
      Type = "oneshot";
      Environment = [
        "SSH_AUTH_SOCK=%t/ssh-agent"
        "SSH_ASKPASS=${pkgs.lxqt.lxqt-openssh-askpass}/bin/lxqt-openssh-askpass"
        "SSH_ASKPASS_REQUIRE=prefer"
      ];
      ExecStart = "${pkgs.openssh}/bin/ssh-add %h/.ssh/id_ed25519";
    };
    Install.WantedBy = ["graphical-session.target"];
  };

  # Keep the unit name for the existing Waybar controls. The listener remains
  # compatible with ssh -D, but instead of an SSH server it binds outgoing
  # connections to bindAddress, which the host routes into its tunnel.
  # With local.proxy.exit, the system's Xray listens on the port instead.
  systemd.user.services.ssh-tunnel = lib.mkIf (!proxy.exit.enable) {
    Unit.Description = "Local SOCKS5 proxy over WireGuard";
    Service = {
      ExecStart = lib.concatStringsSep " " ([
          "${pkgs.microsocks}/bin/microsocks"
          "-i ${proxy.socksAddress}"
          "-p ${toString proxy.socksPort}"
        ]
        ++ lib.optional (proxy.bindAddress != null) "-b ${proxy.bindAddress}");
      LimitNOFILE = 65536;
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = ["default.target"];
  };
}
