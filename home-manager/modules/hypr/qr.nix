{
  pkgs,
  ...
}:

let
  screenQr = pkgs.writeShellScriptBin "screen-qr" ''
    tmp=$(${pkgs.coreutils}/bin/mktemp --suffix=.png)
    tmp_inv=$(${pkgs.coreutils}/bin/mktemp --suffix=.png)
    trap '${pkgs.coreutils}/bin/rm -f "$tmp" "$tmp_inv"' EXIT

    # hyprshot exits non-zero even on success; cancel leaves empty file
    ${pkgs.hyprshot}/bin/hyprshot -m region -z -s --raw 2>/dev/null > "$tmp" || true
    [ -s "$tmp" ] || exit 0

    data=$(${pkgs.zbar}/bin/zbarimg --quiet --raw "$tmp" 2>/dev/null) || data=""
    if [ -z "$data" ]; then
      if ${pkgs.imagemagick}/bin/magick "$tmp" -negate "$tmp_inv" 2>/dev/null; then
        data=$(${pkgs.zbar}/bin/zbarimg --quiet --raw "$tmp_inv" 2>/dev/null) || data=""
      fi
    fi

    if [ -z "$data" ]; then
      ${pkgs.dunst}/bin/dunstify -a "screen-qr" -u low -t 2500 "QR" "No QR code recognized"
      exit 0
    fi

    printf '%s' "$data" | ${pkgs.wl-clipboard}/bin/wl-copy

    preview="''${data//$'\n'/ }"
    if [ "''${#preview}" -gt 80 ]; then
      preview="''${preview:0:77}..."
    fi
    preview="''${preview//&/&amp;}"
    preview="''${preview//</&lt;}"
    preview="''${preview//>/&gt;}"
    ${pkgs.dunst}/bin/dunstify -a "screen-qr" -t 3000 "QR COPIED" "$preview"
  '';

  clipQr = pkgs.writeShellScriptBin "clip-qr" ''
    set -u
    pid_file="''${XDG_RUNTIME_DIR:-/tmp}/clip-qr.pid"

    if [ "''${CLIP_QR_ISOLATED:-}" != "1" ]; then
      if [ -f "$pid_file" ]; then
        old_pid=$(${pkgs.coreutils}/bin/cat "$pid_file" 2>/dev/null || true)
        if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
          kill -TERM -- "-$old_pid" 2>/dev/null || kill -TERM "$old_pid" 2>/dev/null || true
          ${pkgs.coreutils}/bin/rm -f "$pid_file"
          ${pkgs.dunst}/bin/dunstify -C 99123 2>/dev/null || true
          ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u low -t 2000 "QR" "Cancelled"
          exit 0
        fi
        ${pkgs.coreutils}/bin/rm -f "$pid_file"
      fi
      exec ${pkgs.coreutils}/bin/env CLIP_QR_ISOLATED=1 ${pkgs.util-linux}/bin/setsid -w "$0" "$@"
    fi

    max_bytes=$((4000 * 1000 * 1000))
    tmp_dir=$(${pkgs.coreutils}/bin/mktemp -d)
    printf '%s\n' "$$" > "$pid_file"
    cleanup() {
      ${pkgs.coreutils}/bin/rm -f "$pid_file"
      ${pkgs.dunst}/bin/dunstify -C 99123 2>/dev/null || true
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

    upload_file=""
    data=""
    is_upload=0

    urldecode() {
      local s="''${1//\\/\\\\}"
      printf '%b' "''${s//%/\\x}"
    }

    zip_items() {
      local out_name="$1"
      local label="$2"
      shift 2
      upload_file="$tmp_dir/$out_name"
      local safe_label
      safe_label=$(escape_pango "$label")

      local raw_size=0 item_size avail_tmp
      for p in "$@"; do
        [ -e "$p" ] || continue
        item_size=$(${pkgs.coreutils}/bin/du -sb "$p" 2>/dev/null | ${pkgs.gawk}/bin/awk '{print $1}') || item_size=0
        raw_size=$((raw_size + item_size))
      done
      if [ "$raw_size" -gt "$max_bytes" ]; then
        ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u normal -t 3500 "QR" "$safe_label exceeds 4 GB limit"
        exit 0
      fi
      avail_tmp=$(${pkgs.coreutils}/bin/df -B1 --output=avail "$tmp_dir" 2>/dev/null | ${pkgs.coreutils}/bin/tail -n1 | ${pkgs.coreutils}/bin/tr -d ' ') || avail_tmp=0
      if [ "$avail_tmp" -gt 0 ] && [ "$raw_size" -gt "$avail_tmp" ]; then
        ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u normal -t 3500 "QR" "Not enough space in /tmp for $safe_label"
        exit 0
      fi

      local total=0 n
      for p in "$@"; do
        [ -e "$p" ] || continue
        n=$(${pkgs.findutils}/bin/find "$p" 2>/dev/null | ${pkgs.coreutils}/bin/wc -l)
        total=$((total + n))
      done
      [ "$total" -gt 0 ] || total=1

      ${pkgs.dunst}/bin/dunstify -a "clip-qr" -r 99123 -t 0 -h int:value:0 "QR ZIP" "Archiving $safe_label — 0%"

      local count=0 last_pct=-1 pct=0
      {
        for p in "$@"; do
          [ -e "$p" ] || continue
          (cd "$(${pkgs.coreutils}/bin/dirname "$p")" && ${pkgs.zip}/bin/zip -1 -r "$upload_file" "$(${pkgs.coreutils}/bin/basename "$p")" 2>/dev/null) || true
        done
      } | while IFS= read -r line; do
        case "$line" in
          *"adding:"*|*"updating:"*)
            count=$((count + 1))
            pct=$((count * 100 / total))
            [ "$pct" -gt 100 ] && pct=100
            if [ $((pct - last_pct)) -ge 2 ] || [ "$pct" -eq 100 ]; then
              last_pct="$pct"
              ${pkgs.dunst}/bin/dunstify -a "clip-qr" -r 99123 -t 0 -h int:value:"$pct" "QR ZIP" "Archiving $safe_label — ''${pct}%"
            fi
            ;;
        esac
      done

      if [ ! -s "$upload_file" ]; then
        ${pkgs.dunst}/bin/dunstify -C 99123 2>/dev/null || true
        ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u low -t 3000 "QR" "Failed to archive $safe_label"
        exit 1
      fi
    }

    zip_dir() {
      local dir="$1"
      local base
      base=$(${pkgs.coreutils}/bin/basename "$dir")
      zip_items "$base.zip" "$base" "$dir"
    }

    if [ "$#" -gt 0 ] && [ -e "$1" ]; then
      if [ -f "$1" ]; then
        upload_file="$1"
      elif [ -d "$1" ]; then
        zip_dir "$1"
      fi
    else
      types=$(${pkgs.wl-clipboard}/bin/wl-paste --list-types 2>/dev/null) || types=""

      if printf '%s\n' "$types" | ${pkgs.gnugrep}/bin/grep -qx 'text/uri-list'; then
        uris=$(${pkgs.wl-clipboard}/bin/wl-paste --type text/uri-list 2>/dev/null | ${pkgs.gnugrep}/bin/grep '^file://' | ${pkgs.gnused}/bin/sed 's/\r$//') || uris=""
        if [ -n "$uris" ]; then
          mapfile -t paths < <(
            while IFS= read -r uri; do
              urldecode "''${uri#file://}"
              printf '\n'
            done <<< "$uris"
          )
          if [ "''${#paths[@]}" -eq 1 ] && [ -f "''${paths[0]}" ]; then
            upload_file="''${paths[0]}"
          elif [ "''${#paths[@]}" -eq 1 ] && [ -d "''${paths[0]}" ]; then
            zip_dir "''${paths[0]}"
          elif [ "''${#paths[@]}" -ge 1 ]; then
            zip_items "clipboard-files.zip" "''${#paths[@]} items" "''${paths[@]}"
          fi
        fi
      fi

      if [ -z "$upload_file" ] && printf '%s\n' "$types" | ${pkgs.gnugrep}/bin/grep -qiE '^image/'; then
        img_type=$(printf '%s\n' "$types" | ${pkgs.gnugrep}/bin/grep -iE '^image/png$' | ${pkgs.coreutils}/bin/head -n1)
        if [ -z "$img_type" ]; then
          img_type=$(printf '%s\n' "$types" | ${pkgs.gnugrep}/bin/grep -iE '^image/' | ${pkgs.coreutils}/bin/head -n1)
        fi
        ext="''${img_type#image/}"
        ext="''${ext%%;*}"
        [ "$ext" = "jpeg" ] && ext="jpg"
        upload_file="$tmp_dir/clipboard.''${ext:-png}"
        ${pkgs.wl-clipboard}/bin/wl-paste --type "$img_type" > "$upload_file" 2>/dev/null || upload_file=""
      fi

      if [ -z "$upload_file" ]; then
        if ! printf '%s\n' "$types" | ${pkgs.gnugrep}/bin/grep -qiE '^text/|^UTF8_STRING$|^STRING$'; then
          ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u low -t 2500 "QR" "Clipboard is empty or unsupported"
          exit 0
        fi
        data=$(${pkgs.wl-clipboard}/bin/wl-paste --no-newline 2>/dev/null) || data=""
        if [ -z "$data" ]; then
          ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u low -t 2500 "QR" "Clipboard is empty"
          exit 0
        fi
        if [[ "$data" == /* ]] && [ -f "$data" ]; then
          upload_file="$data"
          data=""
        elif [[ "$data" == /* ]] && [ -d "$data" ]; then
          zip_dir "$data"
          data=""
        fi
      fi
    fi

    if [ -n "$upload_file" ]; then
      size=$(${pkgs.coreutils}/bin/stat -c%s "$upload_file" 2>/dev/null || echo 0)
      if [ "$size" -le 0 ]; then
        ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u low -t 2500 "QR" "File is empty"
        exit 0
      fi
      if [ "$size" -gt "$max_bytes" ]; then
        ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u normal -t 3500 "QR" "File exceeds 4 GB limit"
        exit 0
      fi

      fname=$(${pkgs.coreutils}/bin/basename "$upload_file")
      safe_fname=$(escape_pango "$fname")
      human_size=$(${pkgs.coreutils}/bin/numfmt --to=iec-i --suffix=B "$size" 2>/dev/null || printf '%sB' "$size")
      resp_file="$tmp_dir/resp.txt"
      err_file="$tmp_dir/err.txt"
      provider_label="gofile"

      curl_file="$upload_file"
      if [[ "$upload_file" == *[\",\;\\]* ]]; then
        clean_name="''${fname//[\",\;\\]/_}"
        curl_file="$tmp_dir/''${clean_name:-upload}"
        ${pkgs.coreutils}/bin/ln -s "$(${pkgs.coreutils}/bin/realpath "$upload_file")" "$curl_file"
      fi

      upload_with_progress() {
        local host_label="$1"
        local endpoint="$2"
        shift 2
        : > "$resp_file"
        : > "$err_file"
        ${pkgs.dunst}/bin/dunstify -a "clip-qr" -r 99123 -t 0 -h int:value:0 "QR UPLOAD ($host_label)" "Uploading $safe_fname ($human_size) — 0%"

        local last_pct=-1
        {
          ${pkgs.curl}/bin/curl -f -S -# --connect-timeout 15 --retry 2 --retry-delay 1 --retry-all-errors --max-time 1800 \
            "$@" -o "$resp_file" "$endpoint" 2>&1
          printf '\r__RC__=%d\r' "$?"
        } | while IFS= read -r -d $'\r' chunk; do
          if [[ "$chunk" =~ ^__RC__=([0-9]+)$ ]]; then
            exit "''${BASH_REMATCH[1]}"
          elif [[ "$chunk" =~ ([0-9]+)(\.[0-9]+)?% ]]; then
            pct="''${BASH_REMATCH[1]}"
            if [ "$pct" != "$last_pct" ]; then
              last_pct="$pct"
              ${pkgs.dunst}/bin/dunstify -a "clip-qr" -r 99123 -t 0 -h int:value:"$pct" "QR UPLOAD ($host_label)" "Uploading $safe_fname ($human_size) — ''${pct}%"
            fi
          elif [ -n "''${chunk//[$' \t\n']/}" ]; then
            printf '%s\n' "$chunk" >> "$err_file"
          fi
        done
      }

      data=""
      if upload_with_progress "gofile.io" "https://upload.gofile.io/uploadfile" \
        -F "file=@$curl_file"; then
        if [ -s "$resp_file" ]; then
          data=$(${pkgs.jq}/bin/jq -r 'select(.status == "ok") | .data.downloadPage // empty' "$resp_file" 2>/dev/null) || data=""
        fi
      fi

      if [[ "$data" != https://* ]]; then
        provider_label="temp.sh"
        if upload_with_progress "temp.sh" "https://temp.sh/upload" \
          -F "file=@$curl_file"; then
          [ -s "$resp_file" ] && data=$(${pkgs.coreutils}/bin/cat "$resp_file")
        fi
      fi

      ${pkgs.dunst}/bin/dunstify -C 99123 2>/dev/null || true
      data="''${data//$'\r'/}"
      data="''${data%$'\n'}"

      case "$data" in
        https://*)
          is_upload=1
          ;;
        *)
          err_msg=""
          if [ -s "$err_file" ]; then
            err_msg=$(${pkgs.coreutils}/bin/tail -n1 "$err_file")
          elif [ -s "$resp_file" ]; then
            err_msg=$(${pkgs.coreutils}/bin/head -c 120 "$resp_file")
          fi
          safe_err=$(escape_pango "''${err_msg:-Could not upload $fname}")
          ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u normal -t 4500 "QR UPLOAD FAILED" "$safe_err"
          exit 1
          ;;
      esac
    fi

    qr_png="$tmp_dir/qr.png"
    if ! printf '%s' "$data" | ${pkgs.qrencode}/bin/qrencode -o "$qr_png" -s 10 -m 2 -l M 2>/dev/null; then
      ${pkgs.dunst}/bin/dunstify -a "clip-qr" -u low -t 2500 "QR" "Text too large for QR code"
      exit 0
    fi

    preview="''${data//$'\n'/ }"
    if [ "''${#preview}" -gt 40 ]; then
      preview="''${preview:0:37}..."
    fi

    ${pkgs.coreutils}/bin/rm -f "$pid_file"

    ${pkgs.kitty}/bin/kitty --class clip-qr --title "QR Code" -o window_padding_width=12 \
      ${pkgs.bash}/bin/bash -c '
        clear
        cols=$(${pkgs.ncurses}/bin/tput cols)
        lines=$(${pkgs.ncurses}/bin/tput lines)
        img_lines=$((lines - 3))
        [ "$img_lines" -lt 8 ] && img_lines=8
        ${pkgs.kitty}/bin/kitten icat --align=center --place="''${cols}x''${img_lines}@0x0" "$1"
        printf "\033[%d;1H\033[38;2;89;89;89m%s\033[0m\n" "$((img_lines + 2))" "$2"
        if [ "$3" = "1" ]; then
          printf "\033[38;2;0;254;255m[c]\033[0m link ($5)  \033[38;2;0;254;255m[i]\033[0m QR  \033[38;2;0;254;255m[any]\033[0m close"
        else
          printf "\033[38;2;0;254;255m[i]\033[0m copy QR  \033[38;2;0;254;255m[any key]\033[0m close"
        fi
        IFS= read -rsn1 key
        if [ "$3" = "1" ] && { [ "$key" = "c" ] || [ "$key" = "C" ]; }; then
          printf "%s" "$4" | ${pkgs.util-linux}/bin/setsid ${pkgs.wl-clipboard}/bin/wl-copy >/dev/null 2>&1
          ${pkgs.dunst}/bin/dunstify -a "clip-qr" -t 2500 "QR" "Link copied to clipboard"
        elif [ "$key" = "i" ] || [ "$key" = "I" ]; then
          ${pkgs.util-linux}/bin/setsid ${pkgs.wl-clipboard}/bin/wl-copy --type image/png < "$1" >/dev/null 2>&1
          ${pkgs.dunst}/bin/dunstify -a "clip-qr" -t 2500 "QR" "QR image copied to clipboard"
        fi
      ' _ "$qr_png" "$preview" "$is_upload" "$data" "''${provider_label:-}"
  '';
in
{
  home.packages = [
    screenQr
    clipQr
  ];
}
