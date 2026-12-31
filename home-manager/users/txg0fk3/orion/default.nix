{
  config,
  pkgs,
  inputs,
  secrets,
  home-modules,
  users,
  ...
}:

let
  # Temporary wrapper: nixpkgs zapfast 0.22.1 omits dbus from runtimeLibraries, breaking rfd portal file/folder pickers.
  # Remove once the upstream nixpkgs PR is merged (tracked in NOTES.md).
  zapfastWrapped = pkgs.symlinkJoin {
    name = "zapfast-wrapped-${pkgs.zapfast.version}";
    paths = [ pkgs.zapfast ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm "$out/bin/zapfast"
      makeWrapper "${pkgs.zapfast}/bin/zapfast" "$out/bin/zapfast" \
        --prefix LD_LIBRARY_PATH : "${pkgs.lib.makeLibraryPath [ pkgs.dbus.lib ]}"
    '';
    inherit (pkgs.zapfast) meta;
  };
in
{
  imports = [
    ./gsr.nix
    ./mime.nix
    ./misc.nix
    (users + "/txg0fk3/common.nix")
    (home-modules + "/bottles.nix")
    (home-modules + "/helix.nix")
    (home-modules + "/hypr")
    (home-modules + "/kdeconnect.nix")
    (home-modules + "/librewolf.nix")
    (home-modules + "/prismlauncher.nix")
    (home-modules + "/zathura.nix")
    inputs.sops-nix.homeManagerModules.sops
  ];

  # Sops
  sops = {
    defaultSopsFile = secrets + "/common.yaml";
    age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";

    secrets = {
      "git/userName" = { };
      "git/userEmail" = { };
    };

    templates."git-secrets" = {
      content = ''
        [user]
          name = ${config.sops.placeholder."git/userName"}
          email = ${config.sops.placeholder."git/userEmail"}
      '';
    };
  };

  # Shell Aliases
  programs.zsh.shellAliases = {
    hydra = "kitten ssh admin@192.168.1.112";
    hydra-reboot = "ssh -t admin@192.168.1.112 sudo systemctl reboot";
    nfu = "nix flake update";
    nfu-llm = "nix flake update llm-agents";
    nr = "nh os switch .";
    nr-hydra = "nixos-rebuild boot --flake .#Hydra --target-host admin@192.168.1.112 --sudo --ask-sudo-password";
    nrb = "nh os boot .";
  };

  # User Packages
  home.packages =
    (with pkgs; [
      # Network & Streaming & Sharing
      equibop
      fluxer-bin
      zapfastWrapped
      localsend
      cloudflared

      # Productivity / Knowledge
      gnome-feeds
      markpad

      # Media & Utilities
      gnome-calculator
      gnome-clocks
      eartag
      file-roller
      fragments
      gapless
      loupe
      mousai
      musicpresence
      parabolic
      showtime

      # System Tools
      baobab
      cryptomator
      distroshelf

      # Remote Access
      rustconn
      rustdesk-flutter
      scrcpy
    ])
    ++ (with inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}; [
      # AI Agents
      antigravity-cli
      antigravity-hub
      copilot-cli
      opencode
    ]);

  # Declarative Steam / Bottles Proton tool (from nixTXgs)
  home.file.".local/share/Steam/compatibilitytools.d/Proton-CachyOS-v3-LLVM".source =
    "${pkgs.proton-cachyos-v3-llvm.steamcompattool}";

  # Mocktail (Roblox runtime)
  programs.mocktail = {
    enable = true;
    discordRpc = {
      enable = true;
      showPlaceName = true;
      showElapsedTime = true;
    };
    settings = {
      appearance.theme = "dark";
      graphics.frame_rate_limit = 144;
      performance.gamemode = true;
    };
  };

  # BedrockOnLinux (Minecraft Bedrock GDK runtime)
  programs.bedrock-on-linux = {
    enable = true;
    settings = {
      custom_env = "MANGOHUD=1 LD_PRELOAD=${pkgs.gamemode.lib}/lib/libgamemode.so:${pkgs.gamemode.lib}/lib/libgamemodeauto.so.0";
    };
  };

  # Tinydroid (Android 11 compatibility layer)
  programs.tinydroid = {
    enable = true;
    shareDir = "${config.home.homeDirectory}/Downloads";
    gl = "gpu";
    fps = 120;
    browser = "${pkgs.ungoogled-chromium}/bin/chromium";
  };

  # UI
  hypr = {
    primaryMonitor = "DP-1";
    secondaryMonitor = "HDMI-A-1";
    extraLuaConfig = ./hypr.lua;
  };

  # Git
  programs.git.includes = [
    { path = config.sops.templates."git-secrets".path; }
  ];

  # Services
  services = {
    syncthing.enable = true;
    mpris-proxy.enable = true;
  };

  # Autostart
  systemd.user.services = {
    equibop = {
      Unit = {
        After = [ config.wayland.systemd.target ];
        PartOf = [ config.wayland.systemd.target ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };
      Service = {
        ExecStart = "${pkgs.equibop}/bin/equibop";
        Restart = "on-failure";
        RestartSec = "2s";
      };
      Install.WantedBy = [ config.wayland.systemd.target ];
    };
    musicpresence = {
      Unit = {
        After = [ config.wayland.systemd.target ];
        PartOf = [ config.wayland.systemd.target ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };
      Service = {
        ExecStart = "${pkgs.musicpresence}/bin/musicpresence";
        Restart = "on-failure";
        RestartSec = "2s";
      };
      Install.WantedBy = [ config.wayland.systemd.target ];
    };
    zapfast = {
      Unit = {
        After = [ config.wayland.systemd.target ];
        PartOf = [ config.wayland.systemd.target ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };
      Service = {
        ExecStart = "${zapfastWrapped}/bin/zapfast";
        Restart = "on-failure";
        RestartSec = "2s";
      };
      Install.WantedBy = [ config.wayland.systemd.target ];
    };
  };

  # Distrobox
  xdg.configFile."distrobox/distrobox.conf".text = ''
    container_home_prefix="$HOME/.local/share/distrobox"
    SHELL="/bin/bash"
  '';

  # LibreWolf Backup
  programs.librewolf.backup = {
    enable = true;
    directory = "${config.home.homeDirectory}/Backups/Librewolf";
  };
}
