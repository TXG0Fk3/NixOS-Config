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
    path = [ pkgs.inotify-tools ];
    serviceConfig.Restart = "always";
    script = ''
      shopt -s nullglob nocaseglob
      root=/sys/fs/cgroup
      # Reserve 128 MiB of VRAM protection for Hyprland's compositor buffers
      # so games filling 8 GiB VRAM do not evict Wayland scanout buffers.
      hypr_reserve=134217728

      write_entries() {
        local target="$1" entry
        shift
        for entry in "$@"; do
          { printf '%s\n' "$entry" > "$target"; } 2>/dev/null || true
        done
      }

      apply() {
        local dev limit _rest wm scope p
        local -a full_entries=() hypr_entries=()

        [ -r "$root/dmem.capacity" ] || return 0
        while read -r dev limit _rest; do
          [ -n "$dev" ] && [ -n "$limit" ] || continue
          full_entries+=("$dev $limit")
          hypr_entries+=("$dev $hypr_reserve")
        done < "$root/dmem.capacity"
        [ "''${#full_entries[@]}" -gt 0 ] || return 0

        for wm in "$root"/user.slice/user-*.slice/user@*.service/session.slice/wayland-wm@hyprland.desktop.service; do
          [ -d "$wm" ] || continue
          write_entries "$wm/dmem.low" "''${hypr_entries[@]}"
          write_entries "''${wm%/*}/dmem.low" "''${hypr_entries[@]}"
          p=''${wm%/*/*}
          while [ "$p" != "$root" ]; do
            write_entries "$p/dmem.low" "''${full_entries[@]}"
            p=''${p%/*}
          done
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
            write_entries "$p/dmem.low" "''${full_entries[@]}"
            p=''${p%/*}
          done
        done
      }

      prev_watches=""
      while true; do
        apply

        watch_dirs=("$root/user.slice")
        for d in \
          "$root"/user.slice/user-*.slice \
          "$root"/user.slice/user-*.slice/user@*.service \
          "$root"/user.slice/user-*.slice/user@*.service/session.slice \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice \
          "$root"/user.slice/user-*.slice/user@*.service/app.slice/app-*.slice
        do
          [ -d "$d" ] && watch_dirs+=("$d")
        done

        cur_watches="''${watch_dirs[*]}"
        if [ "$cur_watches" != "$prev_watches" ]; then
          prev_watches="$cur_watches"
          # Brief settle pass while login/session slices finish appearing
          sleep 0.5
          continue
        fi

        inotifywait -qq -e create "''${watch_dirs[@]}" || sleep 1
      done
    '';
  };
}
