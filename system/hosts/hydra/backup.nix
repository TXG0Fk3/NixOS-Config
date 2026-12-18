{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.homelab.backup;
  btrfsRoot = "/var/lib/btrfs-cloud-wd";
  stagingDir = "/run/hydra-backup";

  sqliteBackup = pkgs.writers.writePython3 "hydra-sqlite-backup" { } ''
    import os
    import shutil
    import sqlite3
    import sys
    import tempfile

    SQLITE_MAGIC = b"SQLite format 3\x00"
    SQLITE_EXTS = (".db", ".sqlite", ".sqlite3")


    def is_sqlite(path):
        try:
            with open(path, "rb") as f:
                return f.read(16) == SQLITE_MAGIC
        except OSError:
            return False


    def backup_one(db_path, dst_path, tmp_root):
        st = os.stat(db_path)
        tmp_dir = tempfile.mkdtemp(dir=tmp_root)
        try:
            os.chown(tmp_dir, st.st_uid, st.st_gid)
            os.chmod(tmp_dir, 0o700)
            tmp_out = os.path.join(tmp_dir, "backup.db")

            pid = os.fork()
            if pid == 0:
                code = 1
                try:
                    os.chdir(os.path.dirname(db_path))
                    if os.geteuid() == 0:
                        os.setgroups([])
                        os.setgid(st.st_gid)
                        os.setuid(st.st_uid)
                    src = sqlite3.connect(
                        os.path.basename(db_path), timeout=5.0
                    )
                    try:
                        dst = sqlite3.connect(tmp_out)
                        try:
                            src.backup(dst)
                        finally:
                            dst.close()
                    finally:
                        src.close()
                    code = 0
                except Exception as err:
                    sys.stderr.write(
                        f"sqlite backup failed for {db_path}: {err}\n"
                    )
                finally:
                    os._exit(code)

            _, status = os.waitpid(pid, 0)
            if not os.WIFEXITED(status) or os.WEXITSTATUS(status) != 0:
                raise RuntimeError(
                    f"sqlite backup child failed for {db_path}"
                )

            os.makedirs(os.path.dirname(dst_path), exist_ok=True)
            os.replace(tmp_out, dst_path)
        finally:
            shutil.rmtree(tmp_dir, ignore_errors=True)


    def main():
        src_dir, dst_dir, tmp_root = sys.argv[1], sys.argv[2], sys.argv[3]
        if not os.path.isdir(src_dir):
            return
        os.makedirs(dst_dir, exist_ok=True)
        os.makedirs(tmp_root, mode=0o755, exist_ok=True)
        os.chmod(tmp_root, 0o755)

        for root, _, files in os.walk(src_dir):
            for name in files:
                if not name.endswith(SQLITE_EXTS):
                    continue
                db_path = os.path.join(root, name)
                if not os.path.isfile(db_path) or not is_sqlite(db_path):
                    continue
                rel = os.path.relpath(db_path, src_dir)
                backup_one(db_path, os.path.join(dst_dir, rel), tmp_root)


    if __name__ == "__main__":
        main()
  '';

  prepareScript = pkgs.writeShellScript "hydra-backup-prepare" ''
    set -euo pipefail

    if [ -e "${btrfsRoot}/@snap-cloud" ]; then
      ${pkgs.btrfs-progs}/bin/btrfs subvolume delete "${btrfsRoot}/@snap-cloud"
    fi
    if [ -e "${btrfsRoot}/@snap-forgejo" ]; then
      ${pkgs.btrfs-progs}/bin/btrfs subvolume delete "${btrfsRoot}/@snap-forgejo"
    fi

    ${pkgs.btrfs-progs}/bin/btrfs subvolume snapshot -r "${btrfsRoot}/@cloud" "${btrfsRoot}/@snap-cloud"
    ${pkgs.btrfs-progs}/bin/btrfs subvolume snapshot -r "${btrfsRoot}/@forgejo" "${btrfsRoot}/@snap-forgejo"

    mkdir -p "${stagingDir}"
    chmod 0755 "${stagingDir}"
    rm -rf "${stagingDir}/db" "${stagingDir}/tmp"
    ${sqliteBackup} "/mnt/forgejo" "${stagingDir}/db/forgejo" "${stagingDir}/tmp"
    ${sqliteBackup} "/var/lib/containers/filebrowser/data" "${stagingDir}/db/filebrowser" "${stagingDir}/tmp"
    ${sqliteBackup} "/var/lib/containers/jellyfin/config/data" "${stagingDir}/db/jellyfin" "${stagingDir}/tmp"
    ${sqliteBackup} "/var/lib/containers/crafty/config" "${stagingDir}/db/crafty" "${stagingDir}/tmp"
    ${sqliteBackup} "/var/lib/radarr/.config/Radarr" "${stagingDir}/db/radarr" "${stagingDir}/tmp"
    ${sqliteBackup} "/var/lib/sonarr/.config/NzbDrone" "${stagingDir}/db/sonarr" "${stagingDir}/tmp"
  '';

  cleanupScript = pkgs.writeShellScript "hydra-backup-cleanup" ''
    set -u

    ${pkgs.btrfs-progs}/bin/btrfs subvolume delete "${btrfsRoot}/@snap-cloud" 2>/dev/null || true
    ${pkgs.btrfs-progs}/bin/btrfs subvolume delete "${btrfsRoot}/@snap-forgejo" 2>/dev/null || true

    rm -rf "${stagingDir}/db" "${stagingDir}/tmp"
  '';

  notifyScript = pkgs.writeShellScript "hydra-backup-notify" ''
    set -euo pipefail
    status="''${1:-failure}"
    webhook=$(<"${cfg.discordWebhookFile}")

    if [ "$status" = "success" ]; then
      title="Backup Succeeded on ${config.networking.hostName}"
      color=3800968
      desc="Snapshot created, pruned, and verified successfully."
    else
      title="Backup Failed on ${config.networking.hostName}"
      color=16729440
      desc="Check logs with: journalctl -u restic-backups-hydra.service -n 50"
    fi

    payload=$(${pkgs.jq}/bin/jq -n \
      --arg title "$title" \
      --argjson color "$color" \
      --arg repo "${cfg.repository}" \
      --arg unit "restic-backups-hydra.service" \
      --arg desc "$desc" \
      '{
        username: "Hydra Backup",
        embeds: [{
          title: $title,
          color: $color,
          fields: [
            { name: "Service", value: $unit, inline: true },
            { name: "Repository", value: $repo, inline: true }
          ],
          description: $desc
        }]
      }')
    ${pkgs.curl}/bin/curl -fsSL -H "Content-Type: application/json" -d "$payload" "$webhook"
  '';

  backupNow = pkgs.writeShellScriptBin "hydra-backup" ''
    set -euo pipefail
    echo "Starting Hydra backup (restic-backups-hydra.service)..."
    if [ "''${EUID:-$(id -u)}" -eq 0 ]; then
      exec systemctl start restic-backups-hydra.service
    fi
    exec sudo systemctl start restic-backups-hydra.service
  '';
in
{
  options.services.homelab.backup = {
    enable = lib.mkEnableOption "automated encrypted backups to Google Drive via Restic and Rclone";

    environmentFile = lib.mkOption {
      type = lib.types.path;
      description = "Path to environment file containing RESTIC_PASSWORD and RCLONE_CONFIG_GDRIVE_* secrets.";
    };

    discordWebhookFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Optional path to Discord webhook URL file for backup notifications.";
    };

    repository = lib.mkOption {
      type = lib.types.str;
      default = "rclone:gdrive:/04_Backups/Hydra";
      description = "Restic repository location.";
    };
  };

  config = lib.mkIf cfg.enable {
    fileSystems.${btrfsRoot} = {
      device = "/dev/disk/by-label/CLOUD-WD";
      fsType = "btrfs";
      options = [
        "subvolid=5"
        "noatime"
        "nofail"
        "x-systemd.automount"
        "x-systemd.idle-timeout=60"
      ];
    };

    services.restic.backups.hydra = {
      inherit (cfg) repository environmentFile;
      initialize = true;

      rcloneConfig = {
        type = "drive";
        scope = "drive.file";
      };

      rcloneOptions = {
        tpslimit = "10";
        drive-chunk-size = "32M";
        drive-use-trash = false;
        fast-list = true;
      };

      timerConfig = {
        OnCalendar = "*-*-1/2 04:00:00";
        RandomizedDelaySec = "30m";
        Persistent = true;
      };

      extraBackupArgs = [ "--pack-size=64" ];

      pruneOpts = [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];

      checkOpts = [ "--read-data-subset=1%" ];

      backupPrepareCommand = "${prepareScript}";
      backupCleanupCommand = "${cleanupScript}";

      paths = [
        "${btrfsRoot}/@snap-cloud"
        "${btrfsRoot}/@snap-forgejo"
        "${stagingDir}/db"
        "/var/lib/containers/crafty/servers"
        "/var/lib/containers/crafty/config"
        "/var/lib/containers/filebrowser/data"
        "/var/lib/containers/jellyfin/config"
        "/var/lib/containers/syncthing"
        "/var/lib/containers/qbittorrent"
        "/var/lib/radarr/.config/Radarr"
        "/var/lib/sonarr/.config/NzbDrone"
      ];

      exclude = [
        "${btrfsRoot}/@snap-forgejo/**/*.db*"
        "${btrfsRoot}/@snap-forgejo/**/*.sqlite*"
        "/var/lib/containers/filebrowser/data/database.sqlite*"
        "/var/lib/containers/jellyfin/config/data/**/*.db*"
        "/var/lib/containers/jellyfin/config/transcodes"
        "/var/lib/containers/crafty/config/**/*.sqlite*"
        "/var/lib/containers/syncthing/**/index-v2*"
        "/var/lib/radarr/.config/Radarr/*.db*"
        "/var/lib/radarr/.config/Radarr/logs"
        "/var/lib/radarr/.config/Radarr/Sentry"
        "/var/lib/sonarr/.config/NzbDrone/*.db*"
        "/var/lib/sonarr/.config/NzbDrone/logs"
        "/var/lib/sonarr/.config/NzbDrone/Sentry"
      ];
    };

    environment.systemPackages = [ backupNow ];

    systemd.services.restic-backups-hydra = {
      path = [ pkgs.rclone ];
      environment = {
        GOGC = "25";
        GOMEMLIMIT = "2GiB";
      };
      unitConfig = {
        RequiresMountsFor = [
          "/mnt/cloud"
          "/mnt/forgejo"
          btrfsRoot
        ];
        OnSuccess = lib.optional (cfg.discordWebhookFile != null) "restic-backup-notify@success.service";
        OnFailure = lib.optional (cfg.discordWebhookFile != null) "restic-backup-notify@failure.service";
      };
    };

    systemd.services."restic-backup-notify@" = lib.mkIf (cfg.discordWebhookFile != null) {
      description = "Send Discord notification for Hydra backup (%i)";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${notifyScript} %i";
      };
    };
  };
}
