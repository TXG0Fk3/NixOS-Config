{ lib, secrets, ... }:

let
  orionSecrets = secrets + "/orion.yaml";
in
{
  sops = lib.mkIf (builtins.pathExists orionSecrets) {
    defaultSopsFile = orionSecrets;
    age.keyFile = "/home/TXG0Fk3/.config/sops/age/keys.txt";

    secrets."proton-wg-conf" = {
      mode = "0400";
      owner = "root";
    };
  };
}
