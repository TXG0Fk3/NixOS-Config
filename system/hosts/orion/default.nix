{
  inputs,
  lib,
  pkgs,
  system-modules,
  ...
}:

{
  imports = [
    ./audio.nix
    ./hardware.nix
    ./mounts.nix
    ./overlays.nix
    ./sops.nix
    ./split-vpn.nix
    ./systemd.nix
    ./eac
    system-modules
    (system-modules + "/gaming")
    (system-modules + "/keyd.nix")
    (system-modules + "/ui/hypr.nix")
    inputs.lanzaboote.nixosModules.lanzaboote
    inputs.artcraft.nixosModules.default
  ];

  # Bootloader and Kernel
  boot = {
    consoleLogLevel = 3;
    kernelParams = [
      "quiet"
      "rd.systemd.show_status=auto"
      "udev.log_level=3"
      "rd.udev.log_level=3"
      "vt.global_cursor_default=0"
      "nvme_core.io_timeout=60"
      "nvme_core.shutdown_timeout=15"
      "zswap.enabled=0"
    ];
    loader = {
      timeout = 3;
      systemd-boot.enable = lib.mkForce false;
      efi.canTouchEfiVariables = true;
    };
    lanzaboote = {
      enable = true;
      configurationLimit = 5;
      pkiBundle = "/var/lib/sbctl";
    };
    tmp.useTmpfs = true;
    kernelPackages = pkgs.linuxPackages_betelgeuse;
    kernelModules = [
      "rtw89_8852cu"
      "ntsync"
      "tcp_bbr"
      "bfq"
    ];
    kernel.sysctl = {
      # Memory & ZRAM
      "vm.page-cluster" = 0;
      "vm.swappiness" = 150;
      "vm.vfs_cache_pressure" = 50;
      "vm.watermark_boost_factor" = 0;
      "vm.watermark_scale_factor" = 125;

      # Storage writeback
      "vm.dirty_background_bytes" = 33554432;
      "vm.dirty_bytes" = 134217728;

      # Network
      "net.core.default_qdisc" = "fq";
      "net.core.netdev_max_backlog" = 4096;
      "net.core.rmem_max" = 16777216;
      "net.core.wmem_max" = 16777216;
      "net.ipv4.tcp_congestion_control" = "bbr";
      "net.ipv4.tcp_fastopen" = 3;
      "net.ipv4.tcp_mtu_probing" = 1;
      "net.ipv4.tcp_slow_start_after_idle" = 0;
      "net.ipv4.tcp_wmem" = "4096 16384 16777216";
      "net.ipv4.conf.all.accept_redirects" = 0;
      "net.ipv4.conf.default.accept_redirects" = 0;
      "net.ipv6.conf.all.accept_redirects" = 0;
      "net.ipv6.conf.default.accept_redirects" = 0;

      # Kernel
      "kernel.nmi_watchdog" = 0;
    };
    extraModprobeConfig = ''
      options rtw89_core disable_ps_mode=y
    '';
  };

  # Swap
  zramSwap = {
    enable = true;
    memoryPercent = 100;
    algorithm = "lz4";
  };

  # Network
  networking = {
    hostName = "Orion";
    # Single home router; avoid background roam-scan spikes on rtw89 USB
    wireless.iwd.settings.Scan.DisableRoamingScan = true;
    networkmanager = {
      enable = true;
      dns = lib.mkForce "none";
      settings.main.systemd-resolved = false;
      wifi = {
        backend = "iwd";
        powersave = false;
        scanRandMacAddress = true;
        macAddress = "random";
      };
      ethernet.macAddress = "random";
    };
    firewall = {
      enable = true;
      allowedTCPPorts = [
        53317 # LocalSend
      ];
      allowedUDPPorts = [
        53317 # LocalSend
      ];
    };
  };

  # Hardware
  hardware = {
    usb-modeswitch.enable = true;
    amdgpu.overdrive.enable = true;
    graphics = {
      enable = true;
      enable32Bit = true;
      package = pkgs.mesaRigel;
      package32 = pkgs.pkgsi686Linux.mesaRigel;
    };

    # Bluetooth
    bluetooth = {
      enable = true;
      powerOnBoot = true;
      settings.General.Experimental = true;
    };
  };

  # Users
  users.users.TXG0Fk3 = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "libvirtd"
      "gamemode"
      "uinput"
    ];
  };

  # Environment & Packages
  environment = {
    sessionVariables = {
      AMD_VULKAN_ICD = "RADV";
      MESA_SHADER_CACHE_MAX_SIZE = "12G";
    };
    systemPackages = with pkgs; [
      # Virtualisation
      distrobox

      # Other
      sbctl
    ];
  };

  # Virt-Manager
  programs.virt-manager.enable = true;

  # ArtCraft
  programs.artcraft = {
    enable = true;
    apps = [
      "photocraft"
      "filmcraft"
      "figcraft"
    ];
  };

  # GPU Screen Recorder
  programs.gpu-screen-recorder = {
    enable = true;
    ui.enable = true;
  };

  # KDE Connect
  programs.kdeconnect.enable = true;

  # Virtualisation
  virtualisation = {
    spiceUSBRedirection.enable = true;
    libvirtd = {
      enable = true;
      onBoot = "ignore";
      qemu.swtpm.enable = true;
    };
    podman = {
      enable = true;
      dockerCompat = true;
      autoPrune = {
        enable = true;
        dates = "weekly";
      };
    };
  };

  # Services
  services = {
    # Autoclicker (home-manager/modules/hypr/autoclicker.nix) only:
    # grant uinput group read/write access solely to the physical mouse so the daemon
    # can read/grab it without adding the user to the global input group (which would
    # expose keyboards and other devices). extraRules runs after 73-seat-late.rules,
    # so TAG+="uaccess" alone does not apply ACLs here.
    udev.extraRules = ''
      SUBSYSTEM=="input", KERNEL=="event*", ATTRS{idVendor}=="a8a5", ATTRS{idProduct}=="2255", ENV{ID_INPUT_MOUSE}=="1", GROUP="uinput", MODE="0660"
    '';
    lact = {
      enable = true;
      settings = {
        version = 7;
        daemon = {
          log_level = "info";
          admin_group = "wheel";
          disable_clocks_cleanup = false;
        };
        apply_settings_timer = 5;
        gpus."1002:73FF-1043:05D5-0000:03:00.0" = {
          # RX 6600
          fan_control_enabled = false;
          power_cap = 120.0; # W
          performance_level = "manual";
          max_core_clock = 2700; # MHz
          max_memory_clock = 875; # MHz (1750 MHz effective, stock)
          voltage_offset = -40; # mV
          power_profile_mode_index = 1; # 3D_FULL_SCREEN
        };
        current_profile = null;
        auto_switch_profiles = false;
      };
    };
    tailscale = {
      enable = true;
      extraSetFlags = [ "--operator=TXG0Fk3" ];
    };
  };
  systemd = {
    tmpfiles.rules = [
      # Avoid global 2 MiB THP compaction stalls while enabling 64 KiB mTHP for TLB and ZRAM efficiency
      "w /sys/kernel/mm/transparent_hugepage/enabled - - - - madvise"
      "w /sys/kernel/mm/transparent_hugepage/hugepages-64kB/enabled - - - - always"
      # Restore balanced EPP on amd-pstate-epp at boot and rebuild
      "w /sys/devices/system/cpu/cpufreq/policy*/energy_performance_preference - - - - balance_performance"
    ];
    services = {
      NetworkManager-wait-online.enable = false;
      libvirtd.wantedBy = lib.mkForce [ ];
    };
    sockets = {
      libvirtd-ro.wantedBy = [ "sockets.target" ];
      libvirtd-admin.wantedBy = [ "sockets.target" ];
    };
  };

  system.stateVersion = "26.11";
}
