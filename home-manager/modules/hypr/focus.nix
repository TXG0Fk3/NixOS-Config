{ lib, pkgs, ... }:

let
  focusDuration = 1500;
  breakDuration = 300;
  longBreakDuration = 900;
  chime = "${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/complete.oga";

  # Window classes hidden while a focus/break session is active (case-insensitive regex).
  # To add an app, run `hyprctl clients | grep class:` and append its class name below.
  blockedClasses = [
    "equibop"
    "discord"
    "vesktop"
    "steam"
    "steam_app_.*"
    "epicgameslauncher"
    "zapfast"
  ];
  blockedClassRegex = "^(${lib.concatStringsSep "|" blockedClasses})$";

  focusMode = pkgs.writeShellScriptBin "focus-mode" ''
    state_dir="''${XDG_RUNTIME_DIR:-/tmp}/focus-mode"
    state_file="$state_dir/state"
    pid_file="$state_dir/pid"
    blocker_pid_file="$state_dir/blocker.pid"
    saved_ws_file="$state_dir/workspaces"

    refresh_waybar() {
      ${pkgs.procps}/bin/pkill -RTMIN+10 waybar 2>/dev/null || true
      ${pkgs.procps}/bin/pkill -RTMIN+8 waybar 2>/dev/null || true
    }

    is_blocked_class() {
      local lower="''${1,,}"
      [[ "$lower" =~ ${blockedClassRegex} ]]
    }

    hide_window() {
      local addr="$1" orig_ws="''${2:-}"
      if [ -n "$orig_ws" ] && [[ "$orig_ws" != special:* ]]; then
        ${pkgs.coreutils}/bin/mkdir -p "$state_dir"
        if ! ${pkgs.gnugrep}/bin/grep -qxF "$addr $orig_ws" "$saved_ws_file" 2>/dev/null &&
           ! ${pkgs.gnugrep}/bin/grep -q "^$addr " "$saved_ws_file" 2>/dev/null; then
          printf '%s %s\n' "$addr" "$orig_ws" >> "$saved_ws_file"
        fi
      fi
      hyprctl eval "hl.dispatch(hl.dsp.window.move({ window = \"address:$addr\", workspace = \"special:blocked\", follow = false }))" >/dev/null 2>&1 || true
    }

    sweep_blocked() {
      local addr ws_id cls
      while IFS=$'\t' read -r addr ws_id cls; do
        [ -n "$addr" ] || continue
        if is_blocked_class "$cls"; then
          hide_window "$addr" "$ws_id"
        fi
      done < <(hyprctl clients -j 2>/dev/null | ${pkgs.jq}/bin/jq -r '.[] | select(.workspace.name != "special:blocked") | "\(.address)\t\(.workspace.id)\t\(.class)"' 2>/dev/null || true)
    }

    restore_blocked() {
      local active_ws addr target_ws ws_expr
      local -A orig_ws=()
      if hyprctl monitors -j 2>/dev/null | ${pkgs.jq}/bin/jq -e 'any(.[]; .specialWorkspace.name == "special:blocked")' >/dev/null 2>&1; then
        hyprctl eval 'hl.dispatch(hl.dsp.workspace.toggle_special("blocked"))' >/dev/null 2>&1 || true
      fi
      if [ -r "$saved_ws_file" ]; then
        while read -r addr target_ws; do
          [ -n "$addr" ] && [ -n "$target_ws" ] && orig_ws["$addr"]="$target_ws"
        done < "$saved_ws_file"
      fi
      active_ws=$(hyprctl activeworkspace -j 2>/dev/null | ${pkgs.jq}/bin/jq -r '.id // 1' 2>/dev/null || echo 1)
      while IFS= read -r addr; do
        [ -n "$addr" ] || continue
        target_ws="''${orig_ws[$addr]:-$active_ws}"
        if [[ "$target_ws" =~ ^[0-9]+$ ]]; then
          ws_expr="$target_ws"
        else
          ws_expr="\"$target_ws\""
        fi
        hyprctl eval "hl.dispatch(hl.dsp.window.move({ window = \"address:$addr\", workspace = $ws_expr, follow = false }))" >/dev/null 2>&1 || true
      done < <(hyprctl clients -j 2>/dev/null | ${pkgs.jq}/bin/jq -r '.[] | select(.workspace.name == "special:blocked") | .address' 2>/dev/null || true)
      ${pkgs.coreutils}/bin/rm -f "$saved_ws_file"
    }

    kill_pid_file() {
      local file="$1" pid=""
      if [ -r "$file" ]; then
        read -r pid < "$file" || true
        if [ -n "''${pid:-}" ]; then
          kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
        fi
        ${pkgs.coreutils}/bin/rm -f "$file"
      fi
    }

    kill_watcher() {
      kill_pid_file "$pid_file"
    }

    kill_blocker() {
      kill_pid_file "$blocker_pid_file"
    }

    start_blocker() {
      local sock="''${XDG_RUNTIME_DIR:-/run/user/$UID}/hypr/''${HYPRLAND_INSTANCE_SIGNATURE:-}/.socket2.sock"
      kill_blocker
      sweep_blocked
      [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -S "$sock" ] || return 0
      ${pkgs.util-linux}/bin/setsid "$0" _watch </dev/null >/dev/null 2>&1 &
      echo "$!" > "$blocker_pid_file"
    }

    start_phase() {
      local phase="$1"
      local duration="$2"
      local prev_pause="$3"
      local token end

      kill_watcher
      token="$(${pkgs.coreutils}/bin/date +%s%N)-$$"
      end=$(( $(${pkgs.coreutils}/bin/date +%s) + duration ))
      printf '%s %s %s %s\n' "$phase" "$end" "$prev_pause" "$token" > "$state_file"

      if [ "$phase" = "focus" ]; then
        ${pkgs.dunst}/bin/dunstctl set-pause-level 60
      fi

      ${pkgs.util-linux}/bin/setsid ${pkgs.bash}/bin/bash -c \
        '${pkgs.coreutils}/bin/sleep "$1" && exec "$2" _advance "$3"' _ "$duration" "$0" "$token" \
        </dev/null >/dev/null 2>&1 &
      echo "$!" > "$pid_file"

      start_blocker
      refresh_waybar
    }

    stop_session() {
      local prev_pause=0
      if [ -r "$state_file" ]; then
        read -r _ _ prev_pause _ < "$state_file" || true
      fi
      kill_watcher
      kill_blocker
      restore_blocked
      ${pkgs.coreutils}/bin/rm -f "$state_file"
      ${pkgs.dunst}/bin/dunstctl set-pause-level "''${prev_pause:-0}"
      refresh_waybar
    }

    start_focus_new() {
      local prev_pause
      ${pkgs.coreutils}/bin/mkdir -p "$state_dir"
      prev_pause=$(${pkgs.dunst}/bin/dunstctl get-pause-level 2>/dev/null || echo 0)
      start_phase focus ${toString focusDuration} "$prev_pause"
      ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u normal -t 3000 "FOCUS" "25:00 (DND + app blocker enabled)"
    }

    case "''${1:-}" in
      toggle)
        if [ -f "$state_file" ]; then
          stop_session
          ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u low -t 2500 "FOCUS" "Session ended"
        else
          start_focus_new
        fi
        ;;
      pause)
        if [ ! -f "$state_file" ]; then
          ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u low -t 2000 "FOCUS" "No active session"
          exit 0
        fi
        read -r phase val prev_pause extra < "$state_file"
        if [ "$phase" = "paused" ]; then
          timer=$(printf '%02d:%02d' $(( val / 60 )) $(( val % 60 )))
          start_phase "$extra" "$val" "$prev_pause"
          ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u normal -t 2500 "FOCUS" "Resumed ($timer)"
        else
          now=$(${pkgs.coreutils}/bin/date +%s)
          rem=$(( val - now ))
          [ "$rem" -lt 1 ] && rem=1
          kill_watcher
          kill_blocker
          restore_blocked
          ${pkgs.dunst}/bin/dunstctl set-pause-level "''${prev_pause:-0}"
          printf 'paused %s %s %s\n' "$rem" "$prev_pause" "$phase" > "$state_file"
          refresh_waybar
          timer=$(printf '%02d:%02d' $(( rem / 60 )) $(( rem % 60 )))
          ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u low -t 2500 "FOCUS" "Paused ($timer remaining)"
        fi
        ;;
      next)
        if [ ! -f "$state_file" ]; then
          start_focus_new
        else
          read -r phase _ prev_pause extra < "$state_file"
          [ "$phase" = "paused" ] && phase="$extra"
          if [ "$phase" = "focus" ]; then
            start_phase break ${toString breakDuration} "$prev_pause"
            ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u normal -t 3000 "BREAK" "05:00"
          else
            start_phase focus ${toString focusDuration} "$prev_pause"
            ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u normal -t 3000 "FOCUS" "25:00 (DND + app blocker enabled)"
          fi
        fi
        ;;
      long-break)
        ${pkgs.coreutils}/bin/mkdir -p "$state_dir"
        if [ -r "$state_file" ]; then
          read -r _ _ prev_pause _ < "$state_file" || true
        else
          prev_pause=$(${pkgs.dunst}/bin/dunstctl get-pause-level 2>/dev/null || echo 0)
        fi
        start_phase break ${toString longBreakDuration} "''${prev_pause:-0}"
        ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u normal -t 3000 "LONG BREAK" "15:00"
        ;;
      _watch)
        sock="''${XDG_RUNTIME_DIR:-/run/user/$UID}/hypr/''${HYPRLAND_INSTANCE_SIGNATURE:-}/.socket2.sock"
        [ -S "$sock" ] || exit 0
        ${pkgs.socat}/bin/socat -U - "UNIX-CONNECT:$sock" 2>/dev/null | while IFS= read -r event; do
          case "$event" in
            openwindow\>\>*)
              payload="''${event#openwindow>>}"
              addr="''${payload%%,*}"
              rest="''${payload#*,}"
              ws="''${rest%%,*}"
              rest="''${rest#*,}"
              cls="''${rest%%,*}"
              if [ "$ws" != "special:blocked" ] && is_blocked_class "$cls"; then
                hide_window "0x$addr" "$ws"
                ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2595 -u low -t 2000 "FOCUS" "Blocked during session: $cls"
              fi
              ;;
            activewindow\>\>*)
              payload="''${event#activewindow>>}"
              cls="''${payload%%,*}"
              if is_blocked_class "$cls"; then
                sweep_blocked
                ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2595 -u low -t 2000 "FOCUS" "Blocked during session: $cls"
              fi
              ;;
            activespecial\>\>special:blocked,*)
              hyprctl eval 'hl.dispatch(hl.dsp.workspace.toggle_special("blocked"))' >/dev/null 2>&1 || true
              ;;
          esac
        done
        ;;
      _advance)
        expected="''${2:-}"
        [ -f "$state_file" ] || exit 0
        read -r phase _ prev_pause token < "$state_file"
        [ "$token" = "$expected" ] || exit 0

        ${pkgs.pipewire}/bin/pw-play "${chime}" >/dev/null 2>&1 &

        if [ "$phase" = "focus" ]; then
          start_phase break ${toString breakDuration} "$prev_pause"
          ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u critical "FOCUS COMPLETE" "Break time: 05:00"
        else
          stop_session
          ${pkgs.dunst}/bin/dunstify -a "focus-mode" -r 2596 -u critical "BREAK OVER" "Ready for next focus block"
        fi
        ;;
      status)
        [ -f "$state_file" ] || exit 0
        read -r phase val _ _ < "$state_file"
        if [ "$phase" = "paused" ]; then
          rem="$val"
        else
          now=$(${pkgs.coreutils}/bin/date +%s)
          rem=$(( val - now ))
        fi
        [ "$rem" -lt 0 ] && rem=0
        timer=$(printf '%02d:%02d' $(( rem / 60 )) $(( rem % 60 )))
        if [ "$phase" = "focus" ]; then
          printf '{"text":"FOC %s","class":"focus"}\n' "$timer"
        elif [ "$phase" = "paused" ]; then
          printf '{"text":"PAU %s","class":"paused"}\n' "$timer"
        else
          printf '{"text":"BRK %s","class":"break"}\n' "$timer"
        fi
        ;;
    esac
  '';
in
{
  home.packages = [ focusMode ];
}
