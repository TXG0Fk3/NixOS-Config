{
  config,
  colors,
  pkgs,
  ...
}:

let
  c = colors;
  hyprLib = import ./lib.nix { inherit pkgs; };

  volumeOsd = pkgs.writeShellScriptBin "volume-osd" ''
    case "$1" in
      up)   ${pkgs.wireplumber}/bin/wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+ ;;
      down) ${pkgs.wireplumber}/bin/wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- ;;
      mute) ${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
    esac

    out=$(${pkgs.wireplumber}/bin/wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null || true)
    if [[ "$out" == *"[MUTED]"* ]]; then
      ${pkgs.dunst}/bin/dunstify -a "volume-osd" -r 2593 -u low -t 1500 "VOLUME" "MUTED"
    elif [[ "$out" == "Volume: "* ]]; then
      raw="''${out#Volume: }"
      raw="''${raw//./}"
      vol=$((10#$raw))
      ${pkgs.dunst}/bin/dunstify -a "volume-osd" -r 2593 -u normal -t 1500 \
        -h int:value:"$vol" "VOLUME" "''${vol}%"
    fi
  '';

  micOsd = pkgs.writeShellScriptBin "mic-osd" ''
    ${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle
    ${pkgs.procps}/bin/pkill -RTMIN+13 waybar 2>/dev/null || true

    out=$(${pkgs.wireplumber}/bin/wpctl get-volume @DEFAULT_AUDIO_SOURCE@)
    if [[ "$out" == *"[MUTED]"* ]]; then
      ${pkgs.dunst}/bin/dunstify -a "mic-osd" -r 2594 -u low -t 1500 "MICROPHONE" "MUTED"
    else
      ${pkgs.dunst}/bin/dunstify -a "mic-osd" -r 2594 -u normal -t 1500 "MICROPHONE" "LIVE"
    fi
  '';

  appMuteOsd = pkgs.writeShellScriptBin "app-mute-osd" ''
    set -uo pipefail
    mode="''${1:-toggle}"

    win_json=$(hyprctl activewindow -j 2>/dev/null) || exit 0
    win_pid=$(printf '%s' "$win_json" | ${pkgs.jq}/bin/jq -r '.pid // 0')
    win_class=$(printf '%s' "$win_json" | ${pkgs.jq}/bin/jq -r '.class // .initialClass // ""')
    [ "$win_pid" -gt 0 ] 2>/dev/null || exit 0

    label="''${win_class:-Window}"
    ${hyprLib.escapePango}
    safe_label=$(escape_pango "$label")

    get_cgroup() {
      local cg
      cg=$(${pkgs.coreutils}/bin/cat "/proc/$1/cgroup" 2>/dev/null | ${pkgs.coreutils}/bin/head -n1) || return 0
      cg="''${cg##*/}"
      case "$cg" in
        ""|init.scope|app.slice|session.slice|user@*.service) ;;
        *) printf '%s' "$cg" ;;
      esac
    }

    is_ancestor() {
      local cur="$1" target="$2" ppid
      while [ "$cur" -gt 1 ] 2>/dev/null; do
        [ "$cur" -eq "$target" ] && return 0
        ppid=$(${pkgs.gawk}/bin/awk '/^PPid:/ {print $2}' "/proc/$cur/status" 2>/dev/null) || break
        [ -n "$ppid" ] && [ "$ppid" -ne "$cur" ] || break
        cur="$ppid"
      done
      return 1
    }

    is_related_pid() {
      [ "$1" -eq "$2" ] 2>/dev/null && return 0
      is_ancestor "$1" "$2" || is_ancestor "$2" "$1"
    }

    win_cg=$(get_cgroup "$win_pid")
    streams=$(${pkgs.pipewire}/bin/pw-dump 2>/dev/null \
      | ${pkgs.jq}/bin/jq -r '
        (map(select(.type == "PipeWire:Interface:Client") | {key: (.id | tostring), value: .info.props}) | from_entries) as $clients
        | .[]
        | select(.type == "PipeWire:Interface:Node" and .info.props["media.class"] == "Stream/Output/Audio")
        | ($clients[(.info.props["client.id"] // "" | tostring)] // {}) as $client
        | "\(.id)\t\(.info.props["application.process.id"] // $client["application.process.id"] // 0)\t\(.info.props["application.name"] // $client["application.name"] // "")\t\(.info.props["node.name"] // "")"
      ' 2>/dev/null) || streams=""

    ids=()
    fallback_ids=()
    lc_class=$(printf '%s' "$win_class" | ${pkgs.coreutils}/bin/tr '[:upper:]' '[:lower:]')

    while IFS=$'\t' read -r id spid app_name node_name; do
      [ -n "$id" ] || continue
      matched=0
      if [ "$spid" -gt 0 ] 2>/dev/null; then
        if is_related_pid "$spid" "$win_pid"; then
          matched=1
        elif [ -n "$win_cg" ]; then
          stream_cg=$(get_cgroup "$spid")
          [ -n "$stream_cg" ] && [ "$stream_cg" = "$win_cg" ] && matched=1
        fi
      fi
      if [ "$matched" -eq 1 ]; then
        ids+=("$id")
      elif [ "''${#lc_class}" -ge 3 ]; then
        lc_app=$(printf '%s' "$app_name" | ${pkgs.coreutils}/bin/tr '[:upper:]' '[:lower:]')
        lc_node=$(printf '%s' "$node_name" | ${pkgs.coreutils}/bin/tr '[:upper:]' '[:lower:]')
        case "$lc_app $lc_node" in
          *"$lc_class"*) fallback_ids+=("$id") ;;
        esac
      fi
    done <<< "$streams"

    if [ "''${#ids[@]}" -eq 0 ] && [ "''${#fallback_ids[@]}" -gt 0 ]; then
      ids=("''${fallback_ids[@]}")
    fi

    if [ "''${#ids[@]}" -eq 0 ]; then
      if [ "$mode" != "--status" ]; then
        ${pkgs.dunst}/bin/dunstify -a "app-mute-osd" -r 2595 -u low -t 1500 "APP AUDIO" "No active audio ($safe_label)"
      fi
      exit 0
    fi

    target=0
    for id in "''${ids[@]}"; do
      out=$(${pkgs.wireplumber}/bin/wpctl get-volume "$id" 2>/dev/null || true)
      if [[ "$out" != *"[MUTED]"* ]]; then
        target=1
        break
      fi
    done

    if [ "$mode" = "--status" ]; then
      if [ "$target" -eq 0 ]; then
        ${pkgs.jq}/bin/jq -nc --arg app "$label" '{
          text: "󰖁",
          class: "muted",
          tooltip: "\($app) audio muted\nClick to unmute (Ctrl+Alt+F)"
        }'
      fi
      exit 0
    fi

    for id in "''${ids[@]}"; do
      ${pkgs.wireplumber}/bin/wpctl set-mute "$id" "$target" 2>/dev/null || true
    done

    ${pkgs.procps}/bin/pkill -RTMIN+15 waybar 2>/dev/null || true

    if [ "$target" -eq 1 ]; then
      ${pkgs.dunst}/bin/dunstify -a "app-mute-osd" -r 2595 -u low -t 1500 "APP AUDIO" "$safe_label: MUTED"
    else
      ${pkgs.dunst}/bin/dunstify -a "app-mute-osd" -r 2595 -u normal -t 1500 "APP AUDIO" "$safe_label: LIVE"
    fi
  '';

  mediaOsd = pkgs.writeShellScriptBin "media-osd" ''
    case "''${1:-}" in
      play-pause|next|previous) ${pkgs.playerctl}/bin/playerctl "$1" 2>/dev/null || exit 0 ;;
      *) exit 0 ;;
    esac

    # Give MPRIS players a moment to update status/metadata after track or state change
    ${pkgs.coreutils}/bin/sleep 0.15

    status=$(${pkgs.playerctl}/bin/playerctl status 2>/dev/null || true)
    [ -n "$status" ] || exit 0

    title=$(${pkgs.playerctl}/bin/playerctl metadata title 2>/dev/null || true)
    artist=$(${pkgs.playerctl}/bin/playerctl metadata artist 2>/dev/null || true)
    art_url=$(${pkgs.playerctl}/bin/playerctl metadata mpris:artUrl 2>/dev/null || true)

    ${hyprLib.urlDecode}

    icon_args=()
    case "$art_url" in
      file://*)
        local_art=$(urldecode "''${art_url#file://}")
        [ -s "$local_art" ] && icon_args=(-i "$local_art")
        ;;
      http://*|https://*)
        cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/media-osd"
        ${pkgs.coreutils}/bin/mkdir -p "$cache_dir"
        hash=$(printf '%s' "$art_url" | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.gawk}/bin/awk '{print $1}')
        cached="$cache_dir/$hash"
        if [ ! -s "$cached" ]; then
          tmp="$cache_dir/.$hash.$$.tmp"
          if ${pkgs.curl}/bin/curl -fsSL --max-time 2 -o "$tmp" "$art_url" 2>/dev/null && [ -s "$tmp" ]; then
            ${pkgs.coreutils}/bin/mv -f "$tmp" "$cached"
          else
            ${pkgs.coreutils}/bin/rm -f "$tmp"
          fi
        fi
        if [ -s "$cached" ]; then
          icon_args=(-i "$cached")
          # Keep only the 30 most recent cached covers
          (cd "$cache_dir" && ${pkgs.coreutils}/bin/ls -t 2>/dev/null | ${pkgs.coreutils}/bin/tail -n +31 | ${pkgs.findutils}/bin/xargs -r ${pkgs.coreutils}/bin/rm -f) >/dev/null 2>&1 || true
        fi
        ;;
    esac

    ${hyprLib.escapePango}

    title=$(escape_pango "''${title:-Unknown}")
    artist=$(escape_pango "$artist")

    if [ -n "$artist" ]; then
      body="$title"$'\n'"$artist"
    else
      body="$title"
    fi

    if [ "$status" = "Playing" ]; then
      ${pkgs.dunst}/bin/dunstify -a "media-osd" -r 2599 -u normal -t 2000 "''${icon_args[@]}" "󰐊 PLAYING" "$body"
    else
      ${pkgs.dunst}/bin/dunstify -a "media-osd" -r 2599 -u low -t 2000 "''${icon_args[@]}" "󰏤 PAUSED" "$body"
    fi
  '';

  systemdFailedNotify = pkgs.writeShellScriptBin "systemd-failed-notify" ''
    state_file="''${XDG_RUNTIME_DIR:-/tmp}/systemd-failed-notify.state"
    force=0
    [ "''${1:-}" = "--force" ] && force=1

    failed_sys=$(
      ${pkgs.systemd}/bin/systemctl --failed --no-legend --plain 2>/dev/null \
        | ${pkgs.gawk}/bin/awk 'NF { print "[sys] " $1 }' \
        || true
    )
    failed_usr=$(
      ${pkgs.systemd}/bin/systemctl --user --failed --no-legend --plain 2>/dev/null \
        | ${pkgs.gawk}/bin/awk 'NF { print "[user] " $1 }' \
        || true
    )

    combined=$(printf '%s\n%s\n' "$failed_sys" "$failed_usr" | ${pkgs.gnugrep}/bin/grep -v '^$' | ${pkgs.coreutils}/bin/sort -u || true)

    if [ -z "$combined" ]; then
      ${pkgs.coreutils}/bin/rm -f "$state_file"
      exit 0
    fi

    prev=""
    [ -r "$state_file" ] && prev=$(<"$state_file")
    if [ "$force" -eq 0 ] && [ "$combined" = "$prev" ]; then
      exit 0
    fi

    total=$(printf '%s\n' "$combined" | ${pkgs.coreutils}/bin/wc -l)
    body=$(printf '%s\n' "$combined" | ${pkgs.coreutils}/bin/head -n 10)
    if [ "$total" -gt 10 ]; then
      body="$body"$'\n'"...and $(( total - 10 )) more"
    fi

    # Critical urgency + timeout 0 keeps the notification pinned until dismissed manually
    if ${pkgs.dunst}/bin/dunstify \
      -a "systemd-failed-notify" \
      -r 2598 \
      -u critical \
      -t 0 \
      "SYSTEMD FAILED ($total)" \
      "$body"; then
      printf '%s' "$combined" > "$state_file"
    fi
  '';
in
{
  home.packages = [
    volumeOsd
    micOsd
    appMuteOsd
    mediaOsd
    systemdFailedNotify
  ];

  systemd.user = {
    services.systemd-failed-notify = {
      Unit = {
        Description = "Notify on failed systemd system/user units";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${systemdFailedNotify}/bin/systemd-failed-notify";
      };
    };

    timers.systemd-failed-notify = {
      Unit.Description = "Periodically check for failed systemd units";
      Timer = {
        OnActiveSec = "10s";
        OnUnitActiveSec = "5m";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };

  services.dunst = {
    enable = true;

    settings = {
      global = {
        monitor = config.hypr.primaryMonitor;
        font = "JetBrainsMono Nerd Font 10";
        markup = "full";
        format = "<b>%s</b>\\n%b";
        sort = true;
        indicate_hidden = true;
        alignment = "left";
        show_age_threshold = 60;
        word_wrap = true;
        ignore_newline = false;
        stack_duplicates = true;
        hide_duplicate_count = false;

        width = "(300, 380)";
        height = "(0, 150)";
        offset = "(10, 10)";
        origin = "top-right";
        notification_limit = 5;

        corner_radius = 0;
        padding = 12;
        horizontal_padding = 16;
        text_icon_padding = 10;
        frame_width = 1;

        gap_size = 6;

        icon_position = "left";
        max_icon_size = 32;

        progress_bar = true;
        progress_bar_height = 8;
        progress_bar_frame_width = 1;
        progress_bar_min_width = 150;
        progress_bar_max_width = 300;
        progress_bar_corner_radius = 0;
        highlight = c.accent;
      };

      urgency_low = {
        background = c.bg;
        foreground = c.fg;
        frame_color = c.dim;
        timeout = 4;
      };

      urgency_normal = {
        background = c.bg;
        foreground = c.fg;
        frame_color = c.fg;
        timeout = 6;
      };

      urgency_critical = {
        background = c.fg;
        foreground = c.bg;
        frame_color = c.fg;
        timeout = 0;
      };

      focus_mode = {
        appname = "focus-mode";
        override_pause_level = 100;
      };

      zen_mode = {
        appname = "zen-mode";
        override_pause_level = 100;
      };

      systemd_failed = {
        appname = "systemd-failed-notify";
        override_pause_level = 100;
      };

      smartd_notify = {
        appname = "smartd-notify";
        override_pause_level = 100;
      };

      media_osd = {
        appname = "media-osd";
        max_icon_size = 64;
      };
    };
  };
}
