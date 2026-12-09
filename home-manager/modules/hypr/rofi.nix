{
  config,
  colors,
  pkgs,
  ...
}:

let
  c = colors;
  cacheDir = "${config.xdg.cacheHome}/cliphist-thumbs";

  rofiPowerMenu = pkgs.writeShellScriptBin "power-menu" ''
    if [ -x /run/current-system/sw/bin/eac-boot ]; then
      options=$'Lock\nExit\nReboot\nReboot (EAC)\nPoweroff'
      lines=5
    else
      options=$'Lock\nExit\nReboot\nPoweroff'
      lines=4
    fi

    chosen=$(printf '%s' "$options" | ${pkgs.rofi}/bin/rofi -dmenu -i \
      -theme-str "listview { lines: $lines; }" -p "Power") || exit 0
    [ -n "$chosen" ] || exit 0

    case "$chosen" in
      Lock) ${pkgs.hyprlock}/bin/hyprlock ;;
      Exit) ${pkgs.uwsm}/bin/uwsm stop ;;
      Reboot)
        if [ -x /run/current-system/sw/bin/ly-reboot ]; then
          /run/wrappers/bin/pkexec /run/current-system/sw/bin/ly-reboot
        else
          ${pkgs.systemd}/bin/systemctl reboot
        fi
        ;;
      "Reboot (EAC)") /run/wrappers/bin/pkexec /run/current-system/sw/bin/eac-boot ;;
      Poweroff) ${pkgs.systemd}/bin/systemctl poweroff ;;
    esac
  '';

  clipboardMenu = pkgs.writeShellScriptBin "clipboard-menu" ''
    cache_dir="${cacheDir}"
    bin_re='^\[\[ binary data [0-9]+(\.[0-9]+)? [A-Za-z]+ .* \]\]$'

    run_text() {
      local chosen rc
      chosen=$(
        ${pkgs.cliphist}/bin/cliphist list \
          | ${pkgs.gawk}/bin/gawk -F'\t' -v re="$bin_re" '$2 !~ re' \
          | ${pkgs.rofi}/bin/rofi -dmenu -i -p "Clipboard" \
              -kb-mode-next "" -kb-mode-previous "" \
              -kb-custom-1 "Control+Tab,Control+ISO_Left_Tab"
      )
      rc=$?

      if [ "$rc" -eq 10 ]; then
        exec "$0" images
      elif [ "$rc" -ne 0 ] || [ -z "$chosen" ]; then
        exit 0
      fi

      ${pkgs.cliphist}/bin/cliphist decode "''${chosen%%$'\t'*}" | ${pkgs.wl-clipboard}/bin/wl-copy
    }

    make_thumb() {
      local id="$1"
      local thumb="$cache_dir/$id.png"
      [ -s "$thumb" ] && return 0
      local tmp="$cache_dir/.$id.$BASHPID.tmp.png"
      if ${pkgs.cliphist}/bin/cliphist decode "$id" \
        | ${pkgs.imagemagick}/bin/magick '-[0]' \
            -auto-orient \
            -thumbnail '416x234>' \
            -background '${c.bg}' \
            -gravity center \
            -extent 416x234 \
            -alpha remove -alpha off \
            "png:$tmp" 2>/dev/null; then
        ${pkgs.coreutils}/bin/mv -f "$tmp" "$thumb"
      else
        ${pkgs.coreutils}/bin/rm -f "$tmp"
        return 1
      fi
    }

    run_images() {
      ${pkgs.coreutils}/bin/mkdir -p "$cache_dir"
      if [ ! -f "$cache_dir/.416x234" ]; then
        ${pkgs.coreutils}/bin/rm -f "$cache_dir"/*.png "$cache_dir"/.240x135
        ${pkgs.coreutils}/bin/touch "$cache_dir/.416x234"
      fi

      local -a entries=()
      mapfile -t entries < <(
        ${pkgs.cliphist}/bin/cliphist list \
          | ${pkgs.gawk}/bin/gawk -F'\t' -v re="$bin_re" '$2 ~ re'
      )

      if [ "''${#entries[@]}" -eq 0 ]; then
        ${pkgs.dunst}/bin/dunstify -a "clipboard" -u low -t 2000 "CLIPBOARD" "No images in history"
        exit 0
      fi

      stream_entries() {
        trap 'exit 0' PIPE INT TERM
        local total="''${#entries[@]}"
        local batch=4
        local i=0
        while [ "$i" -lt "$total" ]; do
          local end=$(( i + batch ))
          [ "$end" -gt "$total" ] && end="$total"
          local pids=()
          local j="$i"
          while [ "$j" -lt "$end" ]; do
            local line="''${entries[$j]}"
            local id="''${line%%$'\t'*}"
            if [ ! -s "$cache_dir/$id.png" ]; then
              make_thumb "$id" &
              pids+=("$!")
            fi
            j=$(( j + 1 ))
          done
          for pid in "''${pids[@]}"; do
            wait "$pid" || true
          done
          j="$i"
          while [ "$j" -lt "$end" ]; do
            local line="''${entries[$j]}"
            local id="''${line%%$'\t'*}"
            local thumb="$cache_dir/$id.png"
            if [ -s "$thumb" ]; then
              printf '%s\0icon\037%s\n' "$line" "$thumb" || exit 0
            fi
            j=$(( j + 1 ))
          done
          i="$end"
        done
      }

      local chosen rc
      chosen=$(
        stream_entries | ${pkgs.rofi}/bin/rofi -dmenu -i -show-icons -p "Images" \
          -kb-mode-next "" -kb-mode-previous "" \
          -kb-custom-1 "Control+Tab,Control+ISO_Left_Tab" \
          -theme-str '
            listview {
              columns: 1;
              lines: 2;
              spacing: 8px;
            }
            element {
              orientation: vertical;
              padding: 3px;
              border: 1px;
              border-color: ${c.dim};
              children: [ element-icon ];
            }
            element selected {
              background-color: ${c.fg};
              border-color: ${c.fg};
            }
            element-icon {
              size: 234px;
              horizontal-align: 0.5;
              vertical-align: 0.5;
              background-color: ${c.bg};
            }
          '
      )
      rc=$?

      (
        declare -A keep=()
        for line in "''${entries[@]}"; do
          keep["''${line%%$'\t'*}"]=1
        done
        for f in "$cache_dir"/*.png; do
          [ -e "$f" ] || continue
          base="''${f##*/}"
          id="''${base%.png}"
          [ -n "''${keep[$id]:-}" ] || ${pkgs.coreutils}/bin/rm -f "$f"
        done
      ) >/dev/null 2>&1 &

      if [ "$rc" -eq 10 ]; then
        exec "$0" text
      elif [ "$rc" -ne 0 ] || [ -z "$chosen" ]; then
        exit 0
      fi

      ${pkgs.cliphist}/bin/cliphist decode "''${chosen%%$'\t'*}" | ${pkgs.wl-clipboard}/bin/wl-copy
    }

    case "''${1:-text}" in
      text) run_text ;;
      images) run_images ;;
      wipe)
        ${pkgs.wl-clipboard}/bin/wl-copy --clear
        ${pkgs.wl-clipboard}/bin/wl-copy --primary --clear
        ${pkgs.cliphist}/bin/cliphist wipe
        ${pkgs.coreutils}/bin/rm -rf "$cache_dir"
        ;;
    esac
  '';
in
{
  home.packages = with pkgs; [
    rofimoji
    rofiPowerMenu
    clipboardMenu

    wl-clipboard
    wtype
  ];

  services.cliphist = {
    enable = true;
    allowImages = true;
  };

  programs.rofi = {
    enable = true;

    settings = {
      modi = "drun,run";
      show-icons = false;
      font = "JetBrains Mono 10";
      drun-display-format = "{name}";
      drun.gio-launch = false;
      run-command = "uwsm app -- {cmd}";
    };

    theme =
      let
        inherit (config.lib.formats.rasi) mkLiteral;
        bg = mkLiteral c.bg;
        fg = mkLiteral c.fg;
        dim = mkLiteral c.dim;
      in
      {
        "*" = {
          background-color = bg;
          text-color = fg;
          border-color = fg;
          margin = mkLiteral "0px";
          padding = mkLiteral "0px";
          spacing = mkLiteral "0px";
        };

        window = {
          background-color = bg;
          border = mkLiteral "1px";
          border-color = fg;
          width = mkLiteral "450px";
          padding = mkLiteral "12px";
        };

        mainbox = {
          children = map mkLiteral [
            "inputbar"
            "listview"
          ];
        };

        inputbar = {
          border = mkLiteral "1px";
          border-color = fg;
          padding = mkLiteral "6px 10px";
          margin = mkLiteral "0px 0px 10px 0px";
          children = map mkLiteral [
            "prompt"
            "entry"
          ];
        };

        prompt = {
          padding = mkLiteral "0px 8px 0px 0px";
          text-color = mkLiteral "inherit";
        };

        entry = {
          placeholder = "Search...";
          placeholder-color = dim;
          text-color = fg;
        };

        listview = {
          lines = 8;
          columns = 1;
          scrollbar = false;
          spacing = mkLiteral "6px";
        };

        element = {
          padding = mkLiteral "6px 10px";
          border = mkLiteral "1px";
          border-color = fg;
          background-color = bg;
          text-color = fg;
        };

        "element selected" = {
          background-color = fg;
          text-color = bg;
          border = mkLiteral "1px";
          border-color = fg;
        };

        element-text = {
          background-color = mkLiteral "transparent";
          text-color = mkLiteral "inherit";
        };
      };
  };
}
