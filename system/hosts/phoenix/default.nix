{
  lib,
  pkgs,
  system-modules,
  ...
}:

{
  imports = [
    ./hardware.nix
    system-modules
    (system-modules + "/ui/gnome.nix")
  ];

  # Bootloader and Kernel
  boot = {
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    kernelPackages = pkgs.linuxPackages;
  };

  # Swap
  zramSwap = {
    enable = true;
    memoryPercent = 50;
    algorithm = "lz4";
  };

  # Network
  networking = {
    hostName = "Phoenix";
    networkmanager = {
      enable = true;
      dns = lib.mkForce "none";
      settings.main.systemd-resolved = false;
    };
    firewall.enable = true;
  };

  # Hardware
  hardware = {
    graphics = {
      enable = true;
      enable32Bit = true;
    };
  };

  # Sound
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa = {
      enable = true;
      support32Bit = true;
    };
  };

  # Users
  users.users.TXG0Fk3 = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
  };

  # Shell
  programs.nh.flake = "github:TXG0Fk3/NixOS-Config";
  programs.zsh.shellAliases = {
    nr = "nh os switch";
    nrb = "nh os boot";
  };

  # Flatpaks
  services.flatpak.enable = true;

  system.stateVersion = "26.11";
}
