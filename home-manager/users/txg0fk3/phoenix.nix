{
  pkgs,
  home-modules,
  ...
}:

{
  imports = [
    ./common.nix
    (home-modules + "/flatpak.nix")
  ];

  # User Packages
  home.packages = with pkgs; [
    # Network
    firefox

    # Media & Utilities
    gnome-calculator
    gnome-text-editor
    decibels
    loupe
    showtime

    # System Tools
    baobab
  ];

  # Themes
  gtk = {
    enable = true;
    theme = {
      name = "adw-gtk3-dark";
      package = pkgs.adw-gtk3;
    };
  };
  qt = {
    enable = true;
    style.name = "adwaita-dark";
  };
}
