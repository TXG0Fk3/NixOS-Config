{
  config,
  pkgs,
  ...
}:

let
  hyprLib = import ./lib.nix { inherit pkgs; };
  wallpaperPath = "${config.xdg.configHome}/background";

  wallpaperPicker = pkgs.writeShellScriptBin "wallpaper-picker" ''
    ${hyprLib.urlDecode}
    gdbus="${pkgs.glib.bin}/bin/gdbus"
    sed="${pkgs.gnused}/bin/sed"
    token="wp_$$_$(${pkgs.coreutils}/bin/date +%s)"
    wppdest="${wallpaperPath}"

    coproc MON { exec "$gdbus" monitor --session --dest org.freedesktop.portal.Desktop; }
    trap 'kill "$MON_PID" 2>/dev/null || true' EXIT

    req=$("$gdbus" call --session \
      --dest org.freedesktop.portal.Desktop \
      --object-path /org/freedesktop/portal/desktop \
      --method org.freedesktop.portal.FileChooser.OpenFile \
      "" \
      "Select a Wallpaper" \
      "{'handle_token': <'$token'>, 'filters': <[('Pictures', [(uint32 0, '*.png'), (uint32 0, '*.jpg'), (uint32 0, '*.jpeg'), (uint32 0, '*.webp')])]>}") || exit 1

    req_path="''${req#*\'}"
    req_path="''${req_path%%\'*}"
    [ -n "$req_path" ] && [ "$req_path" != "$req" ] || exit 1

    while IFS= read -r line <&"''${MON[0]}"; do
      case "$line" in
        "$req_path: org.freedesktop.portal.Request.Response "*)
          if [[ "$line" == *"(uint32 0,"* ]]; then
            uri=$(printf '%s\n' "$line" | "$sed" -n -e "s/.*'\(file:\/\/[^']*\)'.*/\1/p" -e "t" -e 's/.*"\(file:\/\/[^"]*\)".*/\1/p')
            if [ -n "$uri" ]; then
              path=$(urldecode "''${uri#file://}")
              if [ -f "$path" ]; then
                ${pkgs.coreutils}/bin/cp "$path" "$wppdest" && hyprctl hyprpaper wallpaper ",$wppdest"
              fi
            fi
          fi
          break
          ;;
      esac
    done
  '';
in
{
  home.packages = [ wallpaperPicker ];

  systemd.user.services.hyprpaper.Unit.StartLimitIntervalSec = 0;

  services.hyprpaper = {
    enable = true;
    settings = {
      splash = false;
      wallpaper = [
        {
          monitor = "";
          path = wallpaperPath;
        }
      ];
    };
  };
}
