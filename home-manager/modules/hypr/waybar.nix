{
  config,
  colors,
  lib,
  pkgs,
  ...
}:

let
  c = colors;

  floatTerm =
    cmd: w: h:
    "hyprctl dispatch \"hl.dsp.exec_cmd('kitty ${cmd}', { float = true, size = {${toString w}, ${toString h}} })\"";

  tailscaleView = pkgs.writeShellScriptBin "tailscale-view" ''
    ${pkgs.tailscale}/bin/tailscale status
    echo ""
    read -n 1 -s -r -p "Press any key to close..."
  '';

  tailscaleToggle = pkgs.writeShellScript "waybar-tailscale-toggle" ''
    lock="/run/user/$(${pkgs.coreutils}/bin/id -u)/waybar-tailscale.lock"
    exec 9>"$lock"
    ${pkgs.util-linux}/bin/flock -n 9 || exit 0

    state=$(${pkgs.tailscale}/bin/tailscale status --json --peers=false 2>/dev/null | ${pkgs.jq}/bin/jq -r '.BackendState // empty' 2>/dev/null)

    case "$state" in
      Running)
        if ! err=$(${pkgs.coreutils}/bin/timeout 10 ${pkgs.tailscale}/bin/tailscale down 2>&1); then
          ${pkgs.dunst}/bin/dunstify -a "tailscale" -u normal -t 4000 "TAILSCALE" "Failed to disconnect: ''${err:-timed out}"
        fi
        ;;
      Stopped)
        if ! err=$(${pkgs.coreutils}/bin/timeout 15 ${pkgs.tailscale}/bin/tailscale up 2>&1); then
          ${pkgs.dunst}/bin/dunstify -a "tailscale" -u normal -t 4000 "TAILSCALE" "Failed to connect: ''${err:-timed out}"
        fi
        ;;
      *)
        ${pkgs.dunst}/bin/dunstify -a "tailscale" -u normal -t 3000 "TAILSCALE" "Cannot toggle (state: ''${state:-unavailable})"
        ;;
    esac

    ${pkgs.procps}/bin/pkill -RTMIN+12 waybar 2>/dev/null || true
  '';
in
{
  systemd.user.services.waybar.Unit.StartLimitIntervalSec = 0;

  services.xembed-sni-proxy.enable = true;

  programs.waybar = {
    enable = true;
    systemd.enable = true;

    settings = [
      {
        output = config.hypr.primaryMonitor;
        layer = "top";
        position = "top";
        height = 42;
        spacing = 0;

        modules-left = [
          "custom/nixos"
          "hyprland/workspaces"
          "network"
          "custom/eac"
          "custom/split-vpn"
          "custom/focus"
          "custom/gamemode"
          "custom/autoclicker"
          "hyprland/submap"
        ];
        modules-center = [
          "hyprland/window"
        ];
        modules-right = [
          "mpris"
          "tray"
          "privacy"
          "custom/mic-privacy"
          "custom/app-mute"
          "wireplumber"
          "battery"
        ]
        ++ lib.optionals config.services.syncthing.enable [ "custom/syncthing" ]
        ++ [
          "custom/hyprsunset"
          "custom/dunst"
          "clock"
        ];

        "custom/nixos" = {
          format = "";
          tooltip = false;
          on-click = "${pkgs.rofi}/bin/rofi -show drun";
          on-click-right = "power-menu";
        };

        "custom/eac" = {
          return-type = "json";
          interval = "once";
          exec-if = "${pkgs.coreutils}/bin/uname -r | ${pkgs.gnugrep}/bin/grep -q -- '-cachyos-eac$'";
          exec = ''printf '{"text":"EAC","tooltip":"Booted into CachyOS EAC kernel (lockdown=integrity)"}\n' '';
        };

        "custom/autoclicker" = {
          return-type = "json";
          signal = 16;
          exec = pkgs.writeShellScript "waybar-autoclicker" ''
            pid_file="''${XDG_RUNTIME_DIR:-/tmp}/autoclicker.pid"
            [ -f "$pid_file" ] || exit 0
            pid=$(<"$pid_file")
            if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
              printf '{"text":"AUTOCLICKER","tooltip":"Autoclicker armed (hold Back + LMB/RMB)\\nClick to disarm (CTRL+ALT+C)"}\n'
            fi
          '';
          on-click = "autoclicker";
        };

        "custom/split-vpn" = {
          return-type = "json";
          signal = 17;
          interval = 5;
          exec = pkgs.writeShellScript "waybar-split-vpn" ''
            state="/run/split-vpn/cgroups.json"
            [ -s "$state" ] || exit 0

            live=$(${pkgs.jq}/bin/jq -r '.[].cgroup' "$state" 2>/dev/null | while IFS= read -r cg; do
              [ -d "/sys/fs/cgroup/$cg" ] && printf '%s\n' "$cg"
            done)

            if [ -z "$live" ]; then
              split-vpn prune >/dev/null 2>&1 &
              exit 0
            fi

            labels=$(${pkgs.jq}/bin/jq -r --arg live "$live" '
              ($live | split("\n") | map(select(. != ""))) as $ok |
              [ .[] | select(.cgroup as $c | $ok | index($c)) | .label ] |
              join(", ")
            ' "$state" 2>/dev/null)
            count=$(printf '%s\n' "$live" | ${pkgs.coreutils}/bin/wc -l)

            if [ "$count" -gt 1 ]; then
              text="VPN ($count)"
            else
              text="VPN"
            fi

            ${pkgs.jq}/bin/jq -cn \
              --arg text "$text" \
              --arg tooltip "Split VPN: $labels"$'\n'"Click to disconnect all (CTRL+ALT+SHIFT+V)" \
              '{ text: $text, tooltip: $tooltip }'
          '';
          on-click = "split-vpn clear";
        };

        "custom/gamemode" = {
          exec = pkgs.writeShellScript "waybar-gamemode" ''
            out=$(${pkgs.systemd}/bin/busctl --user get-property \
              com.feralinteractive.GameMode \
              /com/feralinteractive/GameMode \
              com.feralinteractive.GameMode \
              ClientCount 2>/dev/null) || out=""
            count=''${out##* }
            [ -n "''${count:-}" ] || count=0

            gamescope_active=0
            ${pkgs.procps}/bin/pgrep -u "$UID" -f '/(\.gamescope-wrapped|gamescope)([[:space:]]|$)' >/dev/null 2>&1 && gamescope_active=1

            if [ "$count" -le 0 ] 2>/dev/null && [ "$gamescope_active" -eq 0 ]; then
              exit 0
            fi

            cls=""
            if [ "$gamescope_active" -eq 1 ]; then
              text="GAMESCOPE"
              tooltip="Gamescope: Active"
              if [ "$count" -gt 0 ] 2>/dev/null; then
                tooltip="$tooltip"$'\n'"GameMode: Active ($count)"
              else
                cls="gamescope-only"
              fi
            else
              text="GAME"
              tooltip="GameMode: Active ($count)"
            fi

            if [ "$count" -gt 0 ] 2>/dev/null; then
              sched=$(/run/current-system/sw/bin/scxctl get 2>/dev/null || true)
              gov=""
              [ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor ] && gov=$(</sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)
              [ -n "$sched" ] && tooltip="$tooltip"$'\n'"Scheduler: $sched"
              [ -n "$gov" ] && tooltip="$tooltip"$'\n'"Governor: $gov"
            fi

            ${pkgs.jq}/bin/jq -nc --arg text "$text" --arg tooltip "$tooltip" --arg class "$cls" '
              { text: $text, tooltip: $tooltip } + (if $class != "" then { class: $class } else {} end)
            '
          '';
          return-type = "json";
          interval = 5;
          signal = 14;
          tooltip = true;
        };

        "hyprland/workspaces" = {
          format = "{name}";
          tooltip = false;
          on-scroll-up = "hyprctl dispatch \"hl.dsp.focus({ workspace = 'm-1' })\"";
          on-scroll-down = "hyprctl dispatch \"hl.dsp.focus({ workspace = 'm+1' })\"";
        };

        network = {
          format-wifi = "Down: {bandwidthDownBits} | Up: {bandwidthUpBits}";
          format-ethernet = "Down: {bandwidthDownBits} | Up: {bandwidthUpBits}";
          format-disconnected = "OFFLINE";
          tooltip-format-ethernet = "{ifname}: {ipaddr}/{cidr}\nGateway: {gwaddr}";
          tooltip-format-wifi = "{essid} ({signalStrength}%)\n{ifname}: {ipaddr}/{cidr}\nGateway: {gwaddr}";
          tooltip-format-disconnected = "Disconnected";
          interval = 2;
          tooltip = true;
          on-click = floatTerm "wifitui" 720 520;
        };

        "hyprland/submap" = {
          format = "{}";
          tooltip = false;
        };

        "hyprland/window" = {
          format = "{title}";
          max-length = 40;
          separate-outputs = true;
        };

        mpris = {
          format = "{player_icon} {title} - {artist}";
          format-paused = "{status_icon} {title} - {artist}";
          player-icons = {
            default = "󰐊";
          };
          status-icons = {
            paused = "󰏤";
          };
          max-length = 30;
          tooltip = true;
          tooltip-format = "{player}: {title} - {artist}";
        };

        tray = {
          icon-size = 14;
          spacing = 8;
        };

        privacy = {
          icon-spacing = 4;
          icon-size = 12;
          transition-duration = 250;
          modules = [
            {
              type = "screenshare";
              tooltip = true;
              tooltip-icon-size = 14;
            }
          ];
        };

        "custom/mic-privacy" = {
          exec = pkgs.writeShellScript "waybar-mic-privacy" ''
            apps=$(${pkgs.pipewire}/bin/pw-dump 2>/dev/null | ${pkgs.jq}/bin/jq -r '
              (map(select(.type == "PipeWire:Interface:Node") | {(.id | tostring): .}) | add // {}) as $nodes |
              (map(select(.type == "PipeWire:Interface:Link" and .info.state == "active"))) as $links |
              [
                $nodes[] |
                select(.info.state == "running") |
                select((.info.props."media.class" // "") | startswith("Stream/Input/Audio") and (endswith("/Internal") | not)) |
                select((.info.props."stream.monitor" // false | tostring) != "true") |
                select((.info.props."stream.capture.sink" // false | tostring) != "true") |
                . as $n |
                ([$links[] | select(.info."input-node-id" == $n.id) | $nodes[.info."output-node-id" | tostring]] | map(select(. != null))) as $srcs |
                select(($srcs | length) == 0 or any($srcs[]; ((.info.props."media.class" // "") | startswith("Audio/Sink")) | not)) |
                (.info.props."application.name" // .info.props."node.name" // "Unknown")
              ] | unique | join(", ")
            ' 2>/dev/null) || exit 0

            [ -n "$apps" ] || exit 0

            vol=$(${pkgs.wireplumber}/bin/wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null || true)
            if [[ "$vol" == *"[MUTED]"* ]]; then
              ${pkgs.jq}/bin/jq -nc --arg apps "$apps" '{
                text: "󰍭",
                class: "muted",
                tooltip: "Microphone muted\nIn use by: \($apps)\nClick to unmute"
              }'
            else
              ${pkgs.jq}/bin/jq -nc --arg apps "$apps" '{
                text: "󰍬",
                class: "active",
                tooltip: "Microphone live\nIn use by: \($apps)\nClick to mute"
              }'
            fi
          '';
          return-type = "json";
          interval = 2;
          signal = 13;
          tooltip = true;
          on-click = "mic-osd";
        };

        "custom/app-mute" = {
          exec = "app-mute-osd --status";
          return-type = "json";
          interval = 2;
          signal = 15;
          tooltip = true;
          on-click = "app-mute-osd";
        };

        wireplumber = {
          format = "VOL {volume}%";
          format-muted = "MUTED";
          tooltip = true;
          tooltip-format = "{node_name}";
          scroll-step = 5;
          on-click = "${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle";
          on-click-right = floatTerm "wiremix" 1000 600;
        };

        battery = {
          format = "BAT {capacity}%";
          format-charging = "CHG {capacity}%";
          interval = 5;
          tooltip = false;
          states = {
            warning = 30;
            critical = 15;
          };
        };

        "custom/focus" = {
          exec = "focus-mode status";
          return-type = "json";
          interval = 1;
          signal = 10;
          tooltip = false;
          on-click = "focus-mode toggle";
          on-click-middle = "focus-mode pause";
          on-click-right = "focus-mode next";
        };

        "custom/syncthing" = {
          exec = "if ! ${pkgs.systemd}/bin/systemctl --user is-active --quiet syncthing.service; then echo 'SYNC OFF'; fi";
          interval = 5;
          signal = 11;
          tooltip = false;
          on-click = "${pkgs.systemd}/bin/systemctl --user start syncthing.service && ${pkgs.procps}/bin/pkill -RTMIN+11 waybar";
        };

        "custom/hyprsunset" = {
          exec = "if ${pkgs.procps}/bin/pgrep -x hyprsunset >/dev/null; then echo SHD; fi";
          interval = 5;
          signal = 9;
          tooltip = false;
        };

        "custom/dunst" = {
          exec = "if [ \"$(${pkgs.dunst}/bin/dunstctl is-paused)\" = true ]; then echo DND; fi";
          interval = 5;
          signal = 8;
          tooltip = false;
        };

        clock = {
          format = "{:%d/%m/%Y  %H:%M}";
          on-click = "${pkgs.dunst}/bin/dunstctl set-paused toggle && ${pkgs.procps}/bin/pkill -RTMIN+8 waybar";
          on-click-middle = "hyprsunset-toggle";
          tooltip-format = "<span color='${c.fg}'><b>{:%A, %d %B %Y}</b></span>\n<tt>{calendar}</tt>";
          calendar = {
            mode = "month";
            mode-mon-col = 3;
            weeks-pos = "right";
            on-scroll = 1;
            format = {
              months = "<span color='${c.fg}'><b>{}</b></span>";
              days = "<span color='${c.mid}'>{}</span>";
              weeks = "<span color='${c.dim}'><b>W{}</b></span>";
              weekdays = "<span color='${c.accent}'><b>{}</b></span>";
              today = "<span bgcolor='${c.accent}' color='${c.bg}'><b>{}</b></span>";
            };
          };

          actions = {
            on-click-right = "mode";
            on-scroll-up = "shift_up";
            on-scroll-down = "shift_down";
          };
        };
      }
    ]
    ++ lib.optional (config.hypr.secondaryMonitor != null) {
      output = config.hypr.secondaryMonitor;
      layer = "top";
      position = "bottom";
      height = 42;
      spacing = 0;

      modules-left = [
        "custom/fps"
        "custom/cpu"
        "custom/gpu"
        "custom/vram"
        "memory"
      ];
      modules-center = [ ];
      modules-right = [
        "custom/tailscale"
        "custom/hydra"
      ];

      "custom/fps" = {
        exec = pkgs.writeShellScript "waybar-fps" ''
          dir="${config.xdg.cacheHome}/mangohud"
          [ -d "$dir" ] || exit 0
          now=$(${pkgs.coreutils}/bin/date +%s)
          latest_fps=""
          latest_mtime=0

          for f in "$dir"/*.csv; do
            [ -f "$f" ] || continue
            case "$f" in *_summary.csv) ${pkgs.coreutils}/bin/rm -f "$f"; continue ;; esac
            mtime=$(${pkgs.coreutils}/bin/stat -c %Y "$f" 2>/dev/null || echo 0)
            age=$(( now - mtime ))
            if [ "$age" -gt 5 ]; then
              [ "$age" -gt 60 ] && ${pkgs.coreutils}/bin/rm -f "$f"
              continue
            fi
            if [ "$mtime" -ge "$latest_mtime" ]; then
              line=$(${pkgs.coreutils}/bin/tail -n 1 "$f" 2>/dev/null)
              fps=''${line%%,*}
              case "$fps" in
                [0-9]*)
                  latest_mtime=$mtime
                  latest_fps=''${fps%%.*}
                  ;;
              esac
            fi
          done

          if [ -n "$latest_fps" ]; then
            echo "FPS $latest_fps"
          fi
        '';
        interval = 2;
        tooltip = false;
      };

      "custom/cpu" = {
        exec = pkgs.writeShellScript "waybar-cpu" ''
          prev_file="/run/user/$UID/waybar-cpu-prev"
          read -r _ u n s i w q sq _ < /proc/stat
          total=$(( u + n + s + i + w + q + sq ))
          idle=$(( i + w ))

          if [ -r "$prev_file" ]; then
            read -r p_total p_idle < "$prev_file"
            diff_total=$(( total - p_total ))
            diff_idle=$(( idle - p_idle ))
            if [ "$diff_total" -gt 0 ]; then
              usage=$(( (diff_total - diff_idle) * 100 / diff_total ))
            else
              usage=0
            fi
          else
            usage=0
          fi
          echo "$total $idle" > "$prev_file"

          temp=""
          for h in /sys/class/hwmon/hwmon*; do
            [ -r "$h/name" ] || continue
            name=$(<"$h/name")
            if [ "$name" = "k10temp" ] || [ "$name" = "coretemp" ]; then
              [ -r "$h/temp1_input" ] && t=$(<"$h/temp1_input") || t=""
              [ -n "$t" ] && temp=" $(( t / 1000 ))°C"
              break
            fi
          done

          echo "CPU $usage%$temp"
        '';
        interval = 2;
        tooltip = false;
        on-click = floatTerm "btop" 1000 600;
      };

      "custom/gpu" = {
        exec = pkgs.writeShellScript "waybar-gpu" ''
          usage=0
          for f in /sys/class/drm/card*/device/gpu_busy_percent; do
            [ -r "$f" ] && { usage=$(<"$f"); break; }
          done
          temp=""
          for f in /sys/class/drm/card*/device/hwmon/hwmon*/temp1_input; do
            [ -r "$f" ] && { t=$(<"$f"); [ -n "$t" ] && temp=" $(( t / 1000 ))°C"; break; }
          done
          echo "GPU $usage%$temp"
        '';
        interval = 2;
        tooltip = false;
        on-click = floatTerm "btop" 1000 600;
      };

      "custom/vram" = {
        exec = pkgs.writeShellScript "waybar-vram" ''
          for d in /sys/class/drm/card*/device; do
            [ -r "$d/mem_info_vram_used" ] && [ -r "$d/mem_info_vram_total" ] || continue
            used=$(<"$d/mem_info_vram_used")
            total=$(<"$d/mem_info_vram_total")
            gtt="GTT: N/A"
            if [ -r "$d/mem_info_gtt_used" ] && [ -r "$d/mem_info_gtt_total" ]; then
              g_used=$(<"$d/mem_info_gtt_used")
              g_total=$(<"$d/mem_info_gtt_total")
              gtt="GTT: $(( g_used / 1048576 ))/$(( g_total / 1048576 )) MB"
            fi
            printf '{"text":"VRAM %s/%s MB","tooltip":"%s"}\n' \
              "$(( used / 1048576 ))" "$(( total / 1048576 ))" "$gtt"
            exit 0
          done
          echo '{"text":"VRAM N/A","tooltip":"GTT: N/A"}'
        '';
        return-type = "json";
        interval = 2;
        tooltip = true;
        on-click = floatTerm "btop" 1000 600;
      };

      memory = {
        format = "RAM {used:0.1f}/{total:0.0f} GB";
        interval = 2;
        tooltip = false;
        on-click = floatTerm "btop" 1000 600;
      };

      "custom/tailscale" = {
        exec = pkgs.writeShellScript "waybar-tailscale" ''
          status=$(${pkgs.tailscale}/bin/tailscale status --json --peers=false 2>/dev/null) || status=""
          if [ -n "$status" ] && out=$(printf '%s\n' "$status" | ${pkgs.jq}/bin/jq -c '
            (.BackendState // "Unknown") as $state |
            (first((.Self.TailscaleIPs // [])[] | select(test("^[0-9.]+$"))) // "") as $ip |
            if $state == "Running" then
              {
                text: (if $ip != "" then "TS: \($ip)" else "TS: UP" end),
                class: "connected",
                tooltip: (if $ip != "" then "Tailscale: Up (\($ip))\nLeft-click: status | Right-click: disconnect" else "Tailscale: Up\nLeft-click: status | Right-click: disconnect" end)
              }
            elif $state == "Stopped" then
              {
                text: "TS: OFF",
                class: "disconnected",
                tooltip: "Tailscale: Stopped\nLeft-click: status | Right-click: connect"
              }
            else
              {
                text: "TS: OFF",
                class: "disconnected",
                tooltip: "Tailscale: \($state)"
              }
            end
          ' 2>/dev/null) && [ -n "$out" ]; then
            printf '%s\n' "$out"
          else
            echo '{"text":"TS: OFF","class":"disconnected","tooltip":"Tailscale: Unavailable"}'
          fi
        '';
        return-type = "json";
        interval = 10;
        signal = 12;
        tooltip = true;
        on-click = floatTerm "${tailscaleView}/bin/tailscale-view" 800 500;
        on-click-right = "${tailscaleToggle}";
      };

      "custom/hydra" = {
        exec = pkgs.writeShellScript "waybar-hydra" ''
          code=$(${pkgs.curl}/bin/curl -s -o /dev/null -w "%{http_code}" --connect-timeout 2 --max-time 3 https://hydra.txgfk.xyz || echo "000")
          if [ "$code" = "200" ]; then
            lat=$(${pkgs.iputils}/bin/ping -c 1 -W 1 hydra.txgfk.xyz 2>/dev/null | ${pkgs.gawk}/bin/gawk -F'/' '/rtt/{ printf "%.0fms", $5 }')
            [ -n "$lat" ] || lat="UP"
            echo "{\"text\":\"HYDRA: $lat\",\"class\":\"online\",\"tooltip\":\"Hydra: Online ($lat) - https://hydra.txgfk.xyz\"}"
          else
            echo '{"text":"HYDRA: DOWN","class":"offline","tooltip":"Hydra: Offline or HTTP Error"}'
          fi
        '';
        return-type = "json";
        interval = 15;
        tooltip = true;
        on-click = "uwsm app -- librewolf https://hydra.txgfk.xyz";
      };
    };

    style = ''
      * {
          border: none;
          border-radius: 0;
          box-shadow: none;
          text-shadow: none;
          transition: none;
          font-family: "JetBrainsMono Nerd Font", "Courier New", monospace;
          font-size: 12px;
          font-weight: bold;
          min-height: 0;
      }

      window#waybar {
          background-color: ${c.bg};
          color: ${c.fg};
          padding: 0;
      }

      window#waybar.top {
          border-bottom: 1px solid ${c.fg};
      }

      .modules-left,
      .modules-center,
      .modules-right {
          padding: 4px 2px;
      }

      #custom-nixos {
          background-color: ${c.bg};
          color: ${c.fg};
          padding: 0 8px;
          font-size: 16px;
          padding-right: 14px;
          margin-right: 6px;
          border: 1px solid ${c.fg};
      }

      #workspaces {
          padding: 0;
          margin-right: 6px;
      }

      #workspaces button {
          background-color: ${c.bg};
          background-image: none;
          color: ${c.fg};
          border: 1px solid ${c.fg};
          margin: 0 2px;
          padding: 2px 8px;
          min-width: 16px;
      }

      #workspaces button.focused,
      #workspaces button.active {
          background-color: ${c.fg};
          background-image: none;
          color: ${c.bg};
          border: 1px solid ${c.fg};
      }

      #workspaces button.urgent {
          color: ${c.accent};
          border: 1px solid ${c.accent};
      }

      #workspaces button:hover {
          background-color: ${c.fg};
          background-image: none;
          color: ${c.bg};
          border: 1px solid ${c.fg};
      }

      #network {
          background-color: ${c.bg};
          color: ${c.fg};
          border: 1px solid ${c.fg};
          padding: 2px 10px;
          margin-right: 6px;
      }

      #network.disconnected {
          color: ${c.dim};
          border-color: ${c.dim};
      }

      #network:hover {
          background-color: ${c.fg};
          color: ${c.bg};
          border-color: ${c.fg};
      }

      #custom-eac {
          background-color: ${c.bg};
          color: ${c.accent};
          border: 1px solid ${c.accent};
          padding: 2px 10px;
          margin-right: 6px;
      }

      #submap {
          background-color: ${c.bg};
          color: ${c.orange};
          border: 1px solid ${c.orange};
          padding: 2px 10px;
          margin-right: 6px;
      }

      #custom-gamemode {
          background-color: ${c.bg};
          color: ${c.green};
          border: 1px solid ${c.green};
          padding: 2px 10px;
          margin-right: 6px;
      }

      #custom-autoclicker {
          background-color: ${c.bg};
          color: ${c.yellow};
          border: 1px solid ${c.yellow};
          padding: 2px 10px;
          margin-right: 6px;
      }

      #custom-autoclicker:hover {
          background-color: ${c.yellow};
          color: ${c.bg};
      }

      #custom-split-vpn {
          background-color: ${c.bg};
          color: ${c.accent};
          border: 1px solid ${c.accent};
          padding: 2px 10px;
          margin-right: 6px;
      }

      #custom-split-vpn:hover {
          background-color: ${c.accent};
          color: ${c.bg};
      }

      #custom-gamemode.gamescope-only {
          color: ${c.dim};
          border-color: ${c.dim};
      }

      #window {
          background-color: ${c.bg};
          color: ${c.fg};
          padding: 2px 12px;
          border: 1px solid ${c.fg};
      }

      window#waybar.empty #window {
          border: transparent;
      }

      #mpris,
      #tray,
      #wireplumber,
      #battery,
      #custom-syncthing,
      #custom-hyprsunset,
      #custom-dunst,
      #clock {
          background-color: ${c.bg};
          color: ${c.fg};
          border: 1px solid ${c.fg};
          padding: 2px 10px;
          margin-left: 6px;
      }

      #privacy {
          padding: 0;
      }

      #privacy-item {
          padding: 2px 6px;
          margin-left: 6px;
          border: 1px solid ${c.accent};
          color: ${c.accent};
      }

      #privacy-item.screenshare {
          border-color: ${c.yellow};
          color: ${c.yellow};
      }

      #custom-mic-privacy {
          background-color: ${c.bg};
          font-family: "JetBrainsMono Nerd Font Propo", "JetBrainsMono Nerd Font", monospace;
          font-size: 14px;
          padding: 2px 8px;
          margin-left: 6px;
          border: 1px solid ${c.red};
          color: ${c.red};
      }

      #custom-mic-privacy.muted {
          border-color: ${c.dim};
          color: ${c.dim};
      }

      #custom-app-mute {
          background-color: ${c.bg};
          font-family: "JetBrainsMono Nerd Font Propo", "JetBrainsMono Nerd Font", monospace;
          font-size: 14px;
          padding: 2px 8px;
          margin-left: 6px;
          border: 1px solid ${c.yellow};
          color: ${c.yellow};
      }

      #wireplumber.muted {
          color: ${c.dim};
          border-color: ${c.dim};
      }

      #wireplumber:hover {
          background-color: ${c.fg};
          color: ${c.bg};
          border-color: ${c.fg};
      }

      #mpris:hover {
          background-color: ${c.fg};
          color: ${c.bg};
          border-color: ${c.fg};
      }

      #battery.warning:not(.charging) {
          border-color: ${c.accent};
      }

      #battery.critical:not(.charging) {
          background-color: ${c.fg};
          color: ${c.bg};
      }

      #tray {
          padding: 2px 8px;
      }

      #custom-focus {
          background-color: ${c.bg};
          color: ${c.fg};
          border: 1px solid ${c.fg};
          padding: 2px 10px;
          margin-right: 6px;
      }

      #custom-focus.focus {
          color: ${c.accent};
          border-color: ${c.accent};
      }

      #custom-focus.break {
          color: ${c.green};
          border-color: ${c.green};
      }

      #custom-focus.paused {
          color: ${c.yellow};
          border-color: ${c.yellow};
      }

      #custom-hyprsunset,
      #custom-dunst {
          color: ${c.accent};
          border-color: ${c.accent};
      }

      #custom-syncthing {
          color: ${c.red};
          border-color: ${c.red};
      }

      box:hover > #custom-syncthing {
          background-color: ${c.red};
          color: ${c.bg};
      }

      #clock {
          background-color: ${c.fg};
          color: ${c.bg};
      }

      tooltip {
          background-color: transparent;
          border: none;
          padding: 0;
      }

      tooltip label {
          background-color: ${c.bg};
          color: ${c.fg};
          border: 1px solid ${c.fg};
          padding: 8px 12px;
          margin: 0 -4px;
      }

      menu {
          background-color: ${c.bg};
          color: ${c.fg};
          border: 1px solid ${c.fg};
          padding: 2px;
      }

      menuitem {
          background-color: ${c.bg};
          color: ${c.fg};
          padding: 4px 10px;
      }

      menuitem:hover,
      menuitem:hover * {
          background-color: ${c.fg};
          color: ${c.bg};
      }

      menuitem:disabled,
      menuitem:disabled * {
          color: ${c.dim};
      }

      menu separator {
          background-color: ${c.dim};
      }

      /* ─── Second Monitor (Bottom Bar) ─── */
      window#waybar.bottom {
          border-top: 1px solid ${c.fg};
      }

      #custom-fps,
      #custom-cpu,
      #custom-gpu,
      #custom-vram,
      #memory {
          background-color: ${c.bg};
          color: ${c.fg};
          border: 1px solid ${c.fg};
          padding: 2px 10px;
          margin-right: 6px;
      }

      #custom-fps {
          color: ${c.accent};
          border-color: ${c.accent};
      }

      #custom-tailscale,
      #custom-hydra {
          background-color: ${c.bg};
          color: ${c.fg};
          border: 1px solid ${c.fg};
          padding: 2px 10px;
          margin-left: 6px;
      }

      #custom-hydra.online {
          color: ${c.accent};
          border-color: ${c.accent};
      }

      #custom-hydra.offline {
          color: ${c.red};
          border-color: ${c.red};
      }

      #custom-tailscale.connected {
          color: ${c.accent};
          border-color: ${c.accent};
      }

      #custom-tailscale.disconnected {
          color: ${c.dim};
          border-color: ${c.dim};
      }

      /* Waybar 0.16 puts hover on the wrapper, not the named label: https://github.com/Alexays/Waybar/issues/5459 */
      box:hover > #custom-nixos,
      box:hover > #custom-focus,
      box:hover > #custom-mic-privacy,
      box:hover > #custom-app-mute,
      box:hover > #custom-cpu,
      box:hover > #custom-gpu,
      box:hover > #custom-vram,
      box:hover > #custom-tailscale,
      box:hover > #custom-hydra {
          background-color: ${c.fg};
          color: ${c.bg};
          border-color: ${c.fg};
      }

      #memory:hover {
          background-color: ${c.fg};
          color: ${c.bg};
      }
    '';
  };
}
