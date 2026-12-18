{
  home-modules,
  ...
}:

{
  home.username = "TXG0Fk3";
  home.homeDirectory = "/home/TXG0Fk3";
  home.stateVersion = "26.11";

  imports = [
    (home-modules + "/superfile.nix")
    (home-modules + "/cli.nix")
    (home-modules + "/nix-index.nix")
    (home-modules + "/btop.nix")
  ];

  # Shell
  programs.zsh = {
    enable = true;
    enableCompletion = false;
  };
}
