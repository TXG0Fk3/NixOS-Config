{ pkgs, ... }:

{
  # Systemd
  systemd.packages = [ pkgs.dmemcg-booster ];
  systemd.services.dmemcg-booster-system.wantedBy = [ "multi-user.target" ];
  systemd.user.services.dmemcg-booster-user.wantedBy = [ "default.target" ];

  systemd.services.dmem-low = {
    description = "Keep dmem.low raised for game launcher scopes and Hyprland compositor";
    wantedBy = [ "multi-user.target" ];
    after = [ "dmemcg-booster-system.service" ];
    unitConfig.ConditionPathExists = "/sys/fs/cgroup/dmem.capacity";
    serviceConfig.Restart = "always";
    script = ''
      shopt -s nullglob nocaseglob
      root=/sys/fs/cgroup
      # Reserve 256 MiB of VRAM protection for Hyprland's compositor buffers
      # so games filling 8 GiB VRAM do not evict Wayland scanout buffers.
      hypr_reserve=268435456

      while true; do
        cap=$(<"$root/dmem.capacity")
        vram_dev=''${cap%% *}
        hypr_low="$vram_dev $hypr_reserve"

        for wm in "$root"/user.slice/user-*.slice/user@*.service/session.slice/wayland-wm@hyprland.desktop.service; do
          [ -d "$wm" ] || continue
          { printf '%s\n' "$hypr_low" > "$wm/dmem.low"; } 2>/dev/null || true
          { printf '%s\n' "$hypr_low" > "''${wm%/*}/dmem.low"; } 2>/dev/null || true
        done

        for scope in \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/app-*steam*.scope \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/*/app-*steam*.scope \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/app-*bottles*.scope \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/*/app-*bottles*.scope \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/app-*epic*.scope \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/*/app-*epic*.scope \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/app-*prism*.scope \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/*/app-*prism*.scope
        do
          [ -d "$scope" ] || continue
          p="$scope"
          while [ "$p" != "$root" ]; do
            { printf '%s\n' "$cap" > "$p/dmem.low"; } 2>/dev/null || true
            p=''${p%/*}
          done
        done
        sleep 5
      done
    '';
  };
}
