{ pkgs, ... }:

let
  clipShrink = pkgs.writeShellScriptBin "clip-shrink" ''
    set -u
    pid_file="''${XDG_RUNTIME_DIR:-/tmp}/clip-shrink.pid"

    if [ "''${CLIP_SHRINK_ISOLATED:-}" != "1" ]; then
      if [ -f "$pid_file" ]; then
        old_pid=$(${pkgs.coreutils}/bin/cat "$pid_file" 2>/dev/null || true)
        if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
          kill -TERM -- "-$old_pid" 2>/dev/null || kill -TERM "$old_pid" 2>/dev/null || true
          ${pkgs.coreutils}/bin/rm -f "$pid_file"
          ${pkgs.dunst}/bin/dunstify -C 99124 2>/dev/null || true
          ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -u low -t 2000 "SHRINK" "Cancelled"
          exit 0
        fi
        ${pkgs.coreutils}/bin/rm -f "$pid_file"
      fi
      exec ${pkgs.coreutils}/bin/env CLIP_SHRINK_ISOLATED=1 ${pkgs.util-linux}/bin/setsid -w "$0" "$@"
    fi

    tmp_dir=$(${pkgs.coreutils}/bin/mktemp -d)
    printf '%s\n' "$$" > "$pid_file"
    cleanup() {
      ${pkgs.coreutils}/bin/rm -f "$pid_file"
      ${pkgs.dunst}/bin/dunstify -C 99124 2>/dev/null || true
      ${pkgs.coreutils}/bin/rm -rf "$tmp_dir"
    }
    trap cleanup EXIT
    trap 'exit 143' INT TERM

    escape_pango() {
      local s="$1"
      s="''${s//&/&amp;}"
      s="''${s//</&lt;}"
      s="''${s//>/&gt;}"
      printf '%s' "$s"
    }

    urldecode() {
      local s="''${1//\\/\\\\}"
      printf '%b' "''${s//%/\\x}"
    }

    src=""
    if [ "$#" -gt 0 ] && [ -f "$1" ]; then
      src="$1"
    else
      types=$(${pkgs.wl-clipboard}/bin/wl-paste --list-types 2>/dev/null) || types=""
      if printf '%s\n' "$types" | ${pkgs.gnugrep}/bin/grep -qx 'text/uri-list'; then
        uri=$(${pkgs.wl-clipboard}/bin/wl-paste --type text/uri-list 2>/dev/null | ${pkgs.gnugrep}/bin/grep '^file://' | ${pkgs.coreutils}/bin/head -n1 | ${pkgs.gnused}/bin/sed 's/\r$//') || uri=""
        if [ -n "$uri" ]; then
          path=$(urldecode "''${uri#file://}")
          [ -f "$path" ] && src="$path"
        fi
      elif printf '%s\n' "$types" | ${pkgs.gnugrep}/bin/grep -qiE '^text/|^UTF8_STRING$|^STRING$'; then
        data=$(${pkgs.wl-clipboard}/bin/wl-paste --no-newline 2>/dev/null) || data=""
        if [[ "$data" == /* ]] && [ -f "$data" ]; then
          src="$data"
        fi
      fi
    fi

    if [ -z "$src" ]; then
      ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -u low -t 2500 "SHRINK" "No video file in clipboard"
      exit 0
    fi

    duration=$(${pkgs.ffmpeg}/bin/ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$src" 2>/dev/null) || duration=""
    height=$(${pkgs.ffmpeg}/bin/ffprobe -v error -select_streams v:0 -show_entries stream=height -of default=nw=1:nk=1 "$src" 2>/dev/null) || height=""

    if [ -z "$duration" ] || [ -z "$height" ] || ! ${pkgs.gawk}/bin/awk -v d="$duration" 'BEGIN { exit !(d > 0) }'; then
      ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -u low -t 2500 "SHRINK" "Not a valid video file"
      exit 0
    fi

    size=$(${pkgs.coreutils}/bin/stat -c%s "$src" 2>/dev/null || echo 0)
    target_cap=$((20 * 1024 * 1024))
    if [ "$size" -le "$target_cap" ]; then
      human_size=$(${pkgs.coreutils}/bin/numfmt --to=iec-i --suffix=B "$size" 2>/dev/null || printf '%sB' "$size")
      ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -u low -t 2500 "SHRINK" "Already under 20 MiB ($human_size)"
      exit 0
    fi

    read -r v_kbps gpu_v_kbps a_kbps dur_us <<< "$(${pkgs.gawk}/bin/awk -v d="$duration" 'BEGIN {
      total = int(159383552 / d / 1000);
      gpu_total = int(146800640 / d / 1000);
      a = (total > 1000) ? 128 : ((total > 400) ? 96 : 64);
      v = total - a;
      gv = gpu_total - a;
      printf "%d %d %d %.0f\n", v, gv, a, d * 1000000;
    }')"

    if [ "$v_kbps" -lt 100 ]; then
      ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -u normal -t 3500 "SHRINK" "Video too long to fit in 20 MiB"
      exit 0
    fi

    vf_cpu=()
    vaapi_vf="format=nv12,hwupload"
    if [ "$height" -gt 720 ] && [ "$v_kbps" -lt 1400 ]; then
      vf_cpu=(-vf "scale=-2:720")
      vaapi_vf="format=nv12,hwupload,scale_vaapi=-2:720"
    fi

    fname=$(${pkgs.coreutils}/bin/basename "$src")
    safe_fname=$(escape_pango "$fname")
    stem="''${fname%.*}"
    cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/clip-shrink"
    ${pkgs.coreutils}/bin/mkdir -p "$cache_dir"
    out="$cache_dir/''${stem}-20mb.mp4"
    tmp_out="$tmp_dir/out.mp4"
    passlog="$tmp_dir/ffmpeg2pass"

    run_ffmpeg() {
      local label="$1" base_pct="$2" span="$3"
      shift 3
      local last_pct=-1 pct
      ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -r 99124 -t 0 -h int:value:"$base_pct" \
        "$label" "$safe_fname: ''${base_pct}%"
      ${pkgs.ffmpeg}/bin/ffmpeg -y -hide_banner -loglevel error -nostats -progress pipe:1 \
        "$@" 2>"$tmp_dir/err.log" | while IFS='=' read -r k v; do
          if [ "$k" = "out_time_us" ] && [ "$v" -ge 0 ] 2>/dev/null; then
            pct=$((base_pct + (v * span / dur_us)))
            [ "$pct" -gt $((base_pct + span)) ] && pct=$((base_pct + span))
            if [ $((pct - last_pct)) -ge 2 ] || [ "$pct" -eq $((base_pct + span)) ]; then
              last_pct="$pct"
              ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -r 99124 -t 0 -h int:value:"$pct" \
                "$label" "$safe_fname: ''${pct}%"
            fi
          fi
        done
      return "''${PIPESTATUS[0]}"
    }

    gpu_ok=0
    if [ -r /dev/dri/renderD128 ] && [ "$gpu_v_kbps" -ge 100 ]; then
      if run_ffmpeg "SHRINK (GPU)" 0 100 \
        -vaapi_device /dev/dri/renderD128 -i "$src" \
        -vf "$vaapi_vf" -c:v h264_vaapi -rc_mode CBR \
        -b:v "''${gpu_v_kbps}k" -maxrate "''${gpu_v_kbps}k" -bufsize "''${gpu_v_kbps}k" \
        -c:a aac -b:a "''${a_kbps}k" -movflags +faststart "$tmp_out"; then
        out_size=$(${pkgs.coreutils}/bin/stat -c%s "$tmp_out" 2>/dev/null || echo 0)
        if [ "$out_size" -gt 0 ] && [ "$out_size" -le "$target_cap" ] && [ "$out_size" -lt "$size" ]; then
          gpu_ok=1
        fi
      fi
    fi

    if [ "$gpu_ok" -eq 0 ]; then
      if ! run_ffmpeg "SHRINK (CPU 1/2)" 0 50 \
        -i "$src" -c:v libx264 -preset fast -b:v "''${v_kbps}k" -pix_fmt yuv420p "''${vf_cpu[@]}" \
        -pass 1 -passlogfile "$passlog" -an -f mp4 /dev/null; then
        err=$(escape_pango "$(${pkgs.coreutils}/bin/tail -n1 "$tmp_dir/err.log" 2>/dev/null || echo "Pass 1 failed")")
        ${pkgs.dunst}/bin/dunstify -C 99124 2>/dev/null || true
        ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -u normal -t 4000 "SHRINK FAILED" "$err"
        exit 1
      fi

      if ! run_ffmpeg "SHRINK (CPU 2/2)" 50 50 \
        -i "$src" -c:v libx264 -preset fast -b:v "''${v_kbps}k" -pix_fmt yuv420p "''${vf_cpu[@]}" \
        -pass 2 -passlogfile "$passlog" -c:a aac -b:a "''${a_kbps}k" -movflags +faststart "$tmp_out"; then
        err=$(escape_pango "$(${pkgs.coreutils}/bin/tail -n1 "$tmp_dir/err.log" 2>/dev/null || echo "Pass 2 failed")")
        ${pkgs.dunst}/bin/dunstify -C 99124 2>/dev/null || true
        ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -u normal -t 4000 "SHRINK FAILED" "$err"
        exit 1
      fi
    fi

    ${pkgs.coreutils}/bin/mv -f "$tmp_out" "$out"

    (cd "$cache_dir" && ${pkgs.coreutils}/bin/ls -1t -- *.mp4 2>/dev/null | ${pkgs.coreutils}/bin/tail -n +3 | ${pkgs.findutils}/bin/xargs -d '\n' -r ${pkgs.coreutils}/bin/rm -f) >/dev/null 2>&1 || true

    uri="file://$(printf '%s' "$out" | ${pkgs.jq}/bin/jq -sRr '@uri' | ${pkgs.gnused}/bin/sed 's|%2F|/|g')"
    printf '%s\r\n' "$uri" | ${pkgs.util-linux}/bin/setsid ${pkgs.wl-clipboard}/bin/wl-copy --type text/uri-list >/dev/null 2>&1

    new_size=$(${pkgs.coreutils}/bin/stat -c%s "$out" 2>/dev/null || echo 0)
    old_human=$(${pkgs.coreutils}/bin/numfmt --to=iec-i --suffix=B "$size" 2>/dev/null || printf '%sB' "$size")
    new_human=$(${pkgs.coreutils}/bin/numfmt --to=iec-i --suffix=B "$new_size" 2>/dev/null || printf '%sB' "$new_size")
    safe_out=$(escape_pango "$(${pkgs.coreutils}/bin/basename "$out")")

    ${pkgs.dunst}/bin/dunstify -C 99124 2>/dev/null || true
    ${pkgs.dunst}/bin/dunstify -a "clip-shrink" -t 3500 "SHRINK DONE" "$safe_out ($old_human -> $new_human) copied"
  '';
in
{
  home.packages = [ clipShrink ];
}
