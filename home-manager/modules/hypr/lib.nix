{ pkgs }:

{
  escapePango = ''
    escape_pango() {
      local s="$1"
      s="''${s//&/\&amp;}"
      s="''${s//</\&lt;}"
      s="''${s//>/\&gt;}"
      printf '%s' "$s"
    }
  '';

  urlDecode = ''
    urldecode() {
      local s="''${1//\\/\\\\}"
      printf '%b' "''${s//%/\\x}"
    }
  '';

  # Single-instance cancellable job wrapper (setsid + pid file + temp dir cleanup)
  singleInstance =
    {
      name,
      envVar,
      notifId,
      title,
    }:
    ''
      pid_file="''${XDG_RUNTIME_DIR:-/tmp}/${name}.pid"

      if [ "''${${envVar}:-}" != "1" ]; then
        if [ -f "$pid_file" ]; then
          old_pid=$(${pkgs.coreutils}/bin/cat "$pid_file" 2>/dev/null || true)
          if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
            kill -TERM -- "-$old_pid" 2>/dev/null || kill -TERM "$old_pid" 2>/dev/null || true
            ${pkgs.coreutils}/bin/rm -f "$pid_file"
            ${pkgs.dunst}/bin/dunstify -C ${toString notifId} 2>/dev/null || true
            ${pkgs.dunst}/bin/dunstify -a "${name}" -u low -t 2000 "${title}" "Cancelled"
            exit 0
          fi
          ${pkgs.coreutils}/bin/rm -f "$pid_file"
        fi
        exec ${pkgs.coreutils}/bin/env ${envVar}=1 ${pkgs.util-linux}/bin/setsid -w "$0" "$@"
      fi

      tmp_dir=$(${pkgs.coreutils}/bin/mktemp -d)
      printf '%s\n' "$$" > "$pid_file"
      cleanup() {
        if [ "$(${pkgs.coreutils}/bin/cat "$pid_file" 2>/dev/null || true)" = "$$" ]; then
          ${pkgs.coreutils}/bin/rm -f "$pid_file"
          ${pkgs.dunst}/bin/dunstify -C ${toString notifId} 2>/dev/null || true
        fi
        ${pkgs.coreutils}/bin/rm -rf "$tmp_dir"
      }
      trap cleanup EXIT
      trap 'exit 143' INT TERM
    '';
}
