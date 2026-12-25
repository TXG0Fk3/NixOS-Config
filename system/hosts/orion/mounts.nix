{ pkgs, ... }:

let
  smartdNotify = pkgs.writeShellScript "smartd-dunst-notify" ''
    user="TXG0Fk3"
    uid=$(${pkgs.coreutils}/bin/id -u "$user" 2>/dev/null) || exit 0
    bus="/run/user/$uid/bus"
    [ -S "$bus" ] || exit 0

    device="''${SMARTD_DEVICESTRING:-''${SMARTD_DEVICE:-disk}}"
    message="''${SMARTD_MESSAGE:-SMART warning detected}"

    # Send directly to the active Wayland session bus; critical + timeout 0 stays pinned
    ${pkgs.util-linux}/bin/runuser -u "$user" -- \
      ${pkgs.coreutils}/bin/env DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" \
      ${pkgs.dunst}/bin/dunstify \
      -a "smartd-notify" \
      -u critical \
      -t 0 \
      "DISK SMART ALERT ($device)" \
      "$message" || true
  '';
in
{
  # FileSystems
  fileSystems."/mnt/ssd" = {
    device = "/dev/disk/by-label/SSD";
    fsType = "f2fs";
    options = [
      "noatime"
      "lazytime"
      "nofail"
      "x-gvfs-show"
      "x-systemd.device-timeout=5s"
    ];
  };

  fileSystems."/mnt/hdd" = {
    device = "/dev/disk/by-label/HDD";
    fsType = "ext4";
    options = [
      "noatime"
      "lazytime"
      "nofail"
      "x-gvfs-show"
      "x-systemd.device-timeout=5s"
    ];
  };

  services = {
    fstrim.enable = true;
    smartd = {
      enable = true;
      defaults.monitored = "-a -o on";
      notifications = {
        wall.enable = false;
        mail = {
          enable = true;
          mailer = "${smartdNotify}";
          recipient = "root";
        };
      };
    };
    udev.extraRules = ''
      # NVMe SSDs
      ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="nvme[0-9]n[0-9]", ATTR{queue/rotational}=="0", ATTR{queue/scheduler}="adios"
      # SATA/SAS SSDs
      ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="0", ATTR{queue/scheduler}="adios"
      # Rotational HDDs
      ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="1", ATTR{queue/scheduler}="bfq"
      # Hide Windows SSD from Nautilus / udisks2
      SUBSYSTEM=="block", ENV{ID_SERIAL_SHORT}=="50026B7784F18F1B", ENV{UDISKS_IGNORE}="1"
    '';
  };
}
