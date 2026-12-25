{
  config,
  colors,
  pkgs,
  ...
}:

let
  c = colors;
  cacheDir = "${config.xdg.cacheHome}/cliphist-thumbs";

  rofiKeybinds =
    let
      extractor = pkgs.writeText "extract-keybinds.lua" ''
        colors = setmetatable({}, { __index = function() return "000000" end })
        function rgba(h, a) return "rgba(" .. h .. (a or "ff") .. ")" end

        local submap = nil
        local binds = {}

        local function summarize_exec(cmd)
          local clean = cmd:gsub("^uwsm app %-%- ", "")
          if clean:find("dunstctl set%-paused toggle", 1, false) then
            return "Toggle Do Not Disturb (DND)"
          elseif clean:find("hyprsunset", 1, false) then
            return "Toggle night light (hyprsunset)"
          elseif clean:find("syncthing%.service", 1, false) then
            return "Toggle Syncthing"
          elseif clean:find("hyprctl monitors", 1, false) then
            return "Toggle secondary monitor"
          elseif clean:find("hyprshot %-m output", 1, false) then
            return "Screenshot output"
          elseif clean:find("hyprshot %-m window", 1, false) then
            return "Screenshot window"
          elseif clean:find("hyprshot %-m region", 1, false) then
            return "Screenshot region"
          elseif clean:find("squaredrop %-%-toggle", 1, false) then
            return "Toggle drag-and-drop shelf"
          elseif clean:find("squaredrop %-%-add%-clipboard", 1, false) then
            return "Stage clipboard into shelf"
          end
          return clean
        end

        local function fmt_val(v)
          if type(v) == "table" then
            local parts = {}
            for k, val in pairs(v) do
              parts[#parts + 1] = tostring(k) .. "=" .. fmt_val(val)
            end
            table.sort(parts)
            return "{" .. table.concat(parts, ", ") .. "}"
          end
          return tostring(v)
        end

        local function fmt_action(prefix, ...)
          local args = { ... }
          if prefix == "exec_cmd" and type(args[1]) == "string" then
            return summarize_exec(args[1])
          elseif prefix == "window.close" then
            return "Close active window"
          elseif prefix == "window.float" then
            return "Toggle floating"
          elseif prefix == "window.fullscreen" then
            if type(args[1]) == "table" and args[1].mode == "maximized" then
              return "Toggle maximize"
            end
            return "Toggle fullscreen"
          elseif prefix == "window.fullscreen_state" then
            return "Toggle fake fullscreen"
          elseif prefix == "window.pseudo" then
            return "Toggle pseudotile"
          elseif prefix == "window.pin" then
            return "Toggle pin window"
          elseif prefix == "window.drag" then
            return "Drag window (mouse)"
          elseif prefix == "window.resize" then
            if type(args[1]) == "table" and args[1].relative then
              return string.format("Resize (%+d, %+d)", args[1].x or 0, args[1].y or 0)
            end
            return "Resize window (mouse)"
          elseif prefix == "window.move" and type(args[1]) == "table" then
            local t = args[1]
            if t.direction then return "Move window " .. t.direction end
            if t.workspace then return "Move window to workspace " .. tostring(t.workspace) end
            if t.into_group then return "Move window into group (" .. t.into_group .. ")" end
            if t.out_of_group then return "Move window out of group" end
          elseif prefix == "focus" and type(args[1]) == "table" then
            local t = args[1]
            if t.direction then return "Focus " .. t.direction end
            if t.workspace then return "Workspace " .. tostring(t.workspace) end
          elseif prefix == "workspace.toggle_special" then
            return "Toggle scratchpad (" .. tostring(args[1]) .. ")"
          elseif prefix == "layout" then
            return "Layout: " .. tostring(args[1])
          elseif prefix == "group.toggle" then
            return "Toggle window group"
          elseif prefix == "group.next" then
            return "Next window in group"
          elseif prefix == "group.prev" then
            return "Previous window in group"
          elseif prefix == "group.lock" then
            return "Toggle group lock"
          elseif prefix == "submap" then
            if args[1] == "reset" then return "Exit submap" end
            return "Enter submap: " .. tostring(args[1])
          end
          local p = {}
          for i, a in ipairs(args) do p[i] = fmt_val(a) end
          return prefix .. "(" .. table.concat(p, ", ") .. ")"
        end

        local function mk_dsp(prefix)
          return setmetatable({}, {
            __index = function(_, k)
              return mk_dsp(prefix and (prefix .. "." .. k) or k)
            end,
            __call = function(_, ...)
              return fmt_action(prefix or "", ...)
            end,
          })
        end

        hl = setmetatable({
          dsp = mk_dsp(nil),
          define_submap = function(name, fn)
            submap = name
            fn()
            submap = nil
          end,
          bind = function(combo, action, opts)
            local tag = submap and ("[" .. submap .. "] ") or ""
            local label = (type(opts) == "table" and (opts.description or opts.desc)) or tostring(action)
            binds[#binds + 1] = { combo = tag .. combo, action = label }
          end,
        }, { __index = function() return function() end end })

        for _, f in ipairs(arg) do
          dofile(f)
        end

        for _, b in ipairs(binds) do
          print(string.format("%-30s  %s", b.combo, b.action))
        end
      '';
      keybindsList =
        pkgs.runCommand "hypr-keybinds.txt"
          {
            nativeBuildInputs = [ pkgs.lua ];
          }
          ''
            lua ${extractor} ${config.hypr.extraLuaConfig} ${./hypr.lua} > "$out"
          '';
    in
    pkgs.writeShellScriptBin "rofi-keybinds" ''
      ${pkgs.rofi}/bin/rofi -dmenu -i -p "Keybinds" \
        -theme-str 'window { width: 760px; } listview { lines: 16; }' \
        < "${keybindsList}" >/dev/null || true
    '';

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
      Reboot) ${pkgs.systemd}/bin/systemctl reboot ;;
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

  nautilusZoxide = pkgs.writeShellScriptBin "nautilus-zoxide" ''
    dirs=$(${pkgs.zoxide}/bin/zoxide query -l 2>/dev/null) || dirs=""
    if [ -z "$dirs" ]; then
      ${pkgs.dunst}/bin/dunstify -a "nautilus-zoxide" -u low -t 2500 "Nautilus" "No zoxide entries yet"
      exit 0
    fi

    chosen=$(
      printf '%s\n' "$dirs" \
        | ${pkgs.gnused}/bin/sed "s|^$HOME|~|" \
        | ${pkgs.rofi}/bin/rofi -dmenu -i -sort -sorting-method fzf -p "Zoxide" \
          -theme-str 'window { width: 520px; } listview { lines: 8; }'
    ) || exit 0

    [ -n "$chosen" ] || exit 0
    target="''${chosen/#\~/$HOME}"

    if [ ! -d "$target" ]; then
      ${pkgs.zoxide}/bin/zoxide remove "$target" >/dev/null 2>&1 || true
      ${pkgs.dunst}/bin/dunstify -a "nautilus-zoxide" -u low -t 2500 "Nautilus" "Directory not found (removed from zoxide)"
      exit 0
    fi

    ${pkgs.zoxide}/bin/zoxide add "$target"
    ${pkgs.uwsm}/bin/uwsm app -- nautilus "$target" >/dev/null 2>&1 &
  '';
in
{
  home.packages = with pkgs; [
    rofimoji
    rofiKeybinds
    rofiPowerMenu
    clipboardMenu
    nautilusZoxide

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
      font = "JetBrainsMono Nerd Font 10";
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
