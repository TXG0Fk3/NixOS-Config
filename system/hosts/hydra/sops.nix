{ secrets, ... }:

{
  sops = {
    defaultSopsFile = secrets + "/hydra.yaml";
    age = {
      sshKeyPaths = [
        "/etc/ssh/ssh_host_ed25519_key"
      ];
    };

    secrets = {
      "playit.env" = { };
      "cloudflared.env" = { };
      "cloudflare.env" = { };
      "discord-webhook" = { };
      "ts-key" = { };
      "restic.env" = { };
    };
  };
}
