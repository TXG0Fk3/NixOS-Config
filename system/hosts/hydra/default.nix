{
  config,
  pkgs,
  system-modules,
  ...
}:

let
  discordAlertScript = pkgs.writeShellScript "hydra-discord-alert" ''
    set -euo pipefail
    unit="''${1:-unknown}"
    webhook=$(<"${config.sops.secrets."discord-webhook".path}")
    payload=$(${pkgs.jq}/bin/jq -n \
      --arg title "Service Failed on ${config.networking.hostName}: $unit" \
      --arg unit "$unit" \
      --arg desc "Check logs with: journalctl -u $unit.service -n 50" \
      '{
        username: "Hydra Alerts",
        embeds: [{
          title: $title[0:256],
          color: 16729440,
          fields: [
            { name: "Service", value: (if $unit == "" then "unknown" else $unit[0:1024] end), inline: true }
          ],
          description: $desc[0:4096]
        }]
      }')
    ${pkgs.curl}/bin/curl -fsSL -H "Content-Type: application/json" -d "$payload" "$webhook"
  '';
in
{
  imports = [
    ./hardware.nix
    ./mounts.nix
    ./sops.nix
    ./caddy.nix
    ./backup.nix
    system-modules
    (system-modules + "/containers/cloudflared.nix")
    (system-modules + "/containers/filebrowser.nix")
    (system-modules + "/containers/syncthing.nix")
    (system-modules + "/containers/forgejo.nix")
    (system-modules + "/containers/qbittorrent.nix")
    (system-modules + "/containers/jellyfin.nix")
    (system-modules + "/containers/crafty.nix")
    (system-modules + "/containers/playit.nix")
  ];

  # Bootloader and Kernel
  boot = {
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    tmp.useTmpfs = true;
    kernelPackages = pkgs.linuxPackages_latest;
    kernelModules = [ "tcp_bbr" ];
    kernel.sysctl = {
      "vm.swappiness" = 10;
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
      "net.core.rmem_max" = 7500000;
      "net.core.wmem_max" = 7500000;
    };
  };

  # Swap
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 12 * 1024;
    }
  ];
  zramSwap = {
    enable = true;
    memoryPercent = 50;
    algorithm = "lz4";
    priority = 100;
  };

  # Network
  networking = {
    hostName = "Hydra";
    useDHCP = false;
    defaultGateway = "192.168.1.1";
    firewall = {
      enable = true;
      allowedTCPPorts = [
        22 # SSH
      ];
      allowedUDPPorts = [
        5520 # Hytale Server

        27015 # Query port for Steam server browser
        7777 # ARK Game client port
        7778 # Raw UDP socket port (always Game client port + 1)
      ];
    };

    # Onboard NIC
    interfaces.enp3s0.ipv4.addresses = [
      {
        address = "192.168.1.112";
        prefixLength = 24;
      }
    ];
  };

  # Hardware
  hardware = {
    graphics = {
      enable = true;
      extraPackages = with pkgs; [
        intel-vaapi-driver
        libva
      ];
    };
    enableRedistributableFirmware = true;
  };

  # Users
  users.users.admin = {
    isNormalUser = true;
    uid = 1000;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBXKNKh0MYpsYUZWPhZXllamP0fR91gwClkcHEyMAkYK orion-to-hydra"
    ];
  };
  nix.settings.trusted-users = [ "admin" ];

  # Shell
  programs.nh.flake = "github:TXG0Fk3/NixOS-Config";
  programs.zsh.shellAliases = {
    nr = "nh os boot";
    rb = "sudo systemctl reboot";
    mc-on = "sudo systemctl start podman-crafty podman-playit";
    mc-off = "sudo systemctl stop podman-crafty podman-playit";
    media-on = "sudo systemctl start podman-jellyfin podman-qbittorrent radarr sonarr prowlarr";
    media-off = "sudo systemctl stop podman-jellyfin podman-qbittorrent radarr sonarr prowlarr";
  };

  # Packages
  environment.systemPackages = with pkgs; [
    # Tools
    git
    curl
    zellij
    superfile
    steamcmd

    # JRE
    javaPackages.compiler.temurin-bin.jre-25

    # Virtualisation
    distrobox

    # Containers
    podman-compose
  ];

  programs.nix-ld = {
    enable = true;
    libraries = with pkgs; [
      stdenv.cc.cc.lib
      openssl
      glibc
      libgcc
      zlib
    ];
  };

  # Containers
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    autoPrune = {
      enable = true;
      dates = "weekly";
    };
  };

  # Services
  services = {
    openssh.enable = true;
    fail2ban.enable = true;
    tailscale = {
      enable = true;
      authKeyFile = config.sops.secrets."ts-key".path;
    };

    homelab = {
      cloudflared = {
        enable = true;
        tunnelTokenFile = config.sops.secrets."cloudflared.env".path;
      };
      filebrowser = {
        enable = true;
        user = "admin";
        storagePath = "/mnt";
      };
      syncthing = {
        enable = true;
        user = "admin";
        cloudPath = "/mnt/cloud";
      };
      forgejo = {
        enable = true;
        user = "admin";
        reposPath = "/mnt/forgejo";
      };
      qbittorrent = {
        enable = true;
        user = "admin";
        storagePath = "/mnt/scratch/torrents";
      };
      jellyfin = {
        enable = true;
        user = "admin";
        mediaPaths = [
          "/mnt/media"
          "/mnt/media2"
        ];
        transcodePath = "/mnt/scratch/jellyfin/transcode";
      };
      crafty = {
        enable = true;
        user = "admin";
      };
      playit = {
        enable = true;
        secretKeyFile = config.sops.secrets."playit.env".path;
      };
      backup = {
        enable = true;
        environmentFile = config.sops.secrets."restic.env".path;
        discordWebhookFile = config.sops.secrets."discord-webhook".path;
      };
    };

    radarr = {
      enable = true;
      user = "admin";
    };
    sonarr = {
      enable = true;
      user = "admin";
    };
    prowlarr = {
      enable = true;
    };
  };

  systemd = {
    oomd = {
      enable = true;
      enableRootSlice = true;
      enableSystemSlice = true;
      enableUserSlices = true;
    };
    services = {
      "hydra-discord-alert@" = {
        description = "Send Discord alert for failed Hydra service (%i)";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${discordAlertScript} %i";
        };
      };
      sshd.serviceConfig.OOMScoreAdjust = -900;
      radarr.unitConfig.RequiresMountsFor = [
        "/mnt/media"
        "/mnt/media2"
        "/mnt/scratch"
      ];
      sonarr.unitConfig.RequiresMountsFor = [
        "/mnt/media"
        "/mnt/media2"
        "/mnt/scratch"
      ];
    };
  };

  system.stateVersion = "26.11";
}
