{ pkgs, ... }:

{
  imports = [
    ./ly.nix
    ./plymouth.nix
  ];

  programs.hyprland = {
    enable = true;
    withUWSM = true;
  };
  programs.dconf.enable = true;

  services.gvfs.enable = true;
  services.udisks2.enable = true;
  security.polkit.enable = true;

  xdg.portal = {
    extraPortals = with pkgs; [
      xdg-desktop-portal-gtk
      xdg-desktop-portal-gnome
    ];
    config.hyprland = {
      default = [
        "hyprland"
        "gtk"
      ];
      "org.freedesktop.impl.portal.FileChooser" = [ "gnome" ];
    };
  };

  services.gnome.gnome-keyring.enable = true;
  security.pam.services = {
    ly.enableGnomeKeyring = true;
    hyprlock = { };
  };

  environment.sessionVariables = {
    GTK_USE_PORTAL = "1";
    NIXOS_OZONE_WL = "1";
  };
  environment.pathsToLink = [ "share/thumbnailers" ];
}
