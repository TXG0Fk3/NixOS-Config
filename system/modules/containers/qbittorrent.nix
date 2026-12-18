{
  config,
  lib,
  ...
}:

let
  cfg = config.services.homelab.qbittorrent;
in
{
  options.services.homelab.qbittorrent = {
    enable = lib.mkEnableOption "Activate the qBittorrent service.";

    user = lib.mkOption {
      type = lib.types.str;
      default = "admin";
      description = "The username that will own the config and downloads.";
    };

    storagePath = lib.mkOption {
      type = lib.types.str;
      description = "The path where downloads will be saved (must be an absolute path string).";
      example = "/mnt/storage/downloads";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules =
      (map (subDir: "d /var/lib/containers/qbittorrent${subDir} 0755 ${cfg.user} users -") [
        ""
        "/config"
      ])
      ++ [
        "d ${cfg.storagePath} 0775 ${cfg.user} users -"
      ];

    systemd.services."podman-qbittorrent".unitConfig.RequiresMountsFor = [ cfg.storagePath ];

    virtualisation.oci-containers.containers.qbittorrent = {
      image = "lscr.io/linuxserver/qbittorrent:5.3.1";
      autoStart = true;
      environment = {
        PUID = toString config.users.users.${cfg.user}.uid;
        PGID = toString config.users.groups.users.gid;
        TZ = config.time.timeZone;
        WEBUI_PORT = "8080";
        TORRENTING_PORT = "50322";
      };
      volumes = [
        "/var/lib/containers/qbittorrent/config:/config"
        "${cfg.storagePath}:${cfg.storagePath}"
      ];
      ports = [
        "127.0.0.1:8080:8080"
        "50322:50322/tcp"
        "50322:50322/udp"
      ];
    };

    networking.firewall.allowedTCPPorts = [ 50322 ];
    networking.firewall.allowedUDPPorts = [ 50322 ];
  };
}
