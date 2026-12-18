{ inputs, ... }:

{
  imports = [ inputs.nix-flatpak.homeManagerModules.nix-flatpak ];

  services.flatpak = {
    update.auto = {
      enable = true;
      onCalendar = "daily";
    };
  };
}
