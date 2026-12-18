{
  config,
  lib,
  ...
}:

let
  cfg = config.services.homelab.playit;
in
{
  options.services.homelab.playit = {
    enable = lib.mkEnableOption "Activate the Playit.gg agent.";

    secretKeyFile = lib.mkOption {
      type = lib.types.path;
      description = "Path to file containing SECRET_KEY environment variable";
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation.oci-containers.containers.playit = {
      image = "ghcr.io/playit-cloud/playit-agent:2.1.1";
      autoStart = false;
      extraOptions = [
        "--network=host"
        "--cap-drop=ALL"
      ];
      environmentFiles = [
        cfg.secretKeyFile
      ];
    };
  };
}
