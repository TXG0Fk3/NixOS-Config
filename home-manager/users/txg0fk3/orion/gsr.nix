{
  config,
  lib,
  pkgs,
  ...
}:

let
  gsrCopyClip = pkgs.writeShellScript "gsr-copy-clip" ''
    set -euo pipefail

    filepath="''${1:-}"
    [ -n "$filepath" ] && [ -f "$filepath" ] || exit 0

    abs_path=$(${pkgs.coreutils}/bin/realpath -e "$filepath") || exit 0
    uri="file://$(printf '%s' "$abs_path" | ${pkgs.jq}/bin/jq -sRr '@uri' | ${pkgs.gnused}/bin/sed 's|%2F|/|g')"
    printf '%s\r\n' "$uri" | ${pkgs.util-linux}/bin/setsid ${pkgs.wl-clipboard}/bin/wl-copy --type text/uri-list >/dev/null 2>&1
  '';

  gsrPatchConfig = pkgs.writeShellScript "gsr-patch-config" ''
    cfg="${config.xdg.configHome}/gpu-screen-recorder/config_ui"
    if [ -f "$cfg" ]; then
      tmp=$(${pkgs.coreutils}/bin/mktemp "$(${pkgs.coreutils}/bin/dirname "$cfg")/.config_ui.XXXXXX")
      trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
      ${pkgs.jq}/bin/jq --arg clip_script "${gsrCopyClip}" '
        .main.hotkeys_enable_option = "enable_hotkeys_no_grab" |
        .main.rounded_corners = false |
        .main.tint_color = "intel" |
        .main.show_tray_icon = false |
        .main.show_hide_hotkey = { "key": 0, "modifiers": 0 } |
        .screenshot.take_screenshot_hotkey = { "key": 0, "modifiers": 0 } |
        .screenshot.take_screenshot_region_hotkey = { "key": 0, "modifiers": 0 } |
        .screenshot.take_screenshot_window_hotkey = { "key": 0, "modifiers": 0 } |
        .record.custom_script = $clip_script |
        .replay.custom_script = $clip_script
      ' "$cfg" > "$tmp" && ${pkgs.coreutils}/bin/mv "$tmp" "$cfg"
    fi
  '';
in
{
  systemd.user.services.gsr-ui = {
    Unit = {
      After = [ config.wayland.systemd.target ];
      PartOf = [ config.wayland.systemd.target ];
      ConditionEnvironment = "WAYLAND_DISPLAY";
    };
    Service = {
      ExecStartPre = "${gsrPatchConfig}";
      ExecStart = "/run/current-system/sw/bin/gsr-ui launch-daemon";
      Restart = "on-failure";
      RestartSec = "2s";
    };
    Install.WantedBy = [ config.wayland.systemd.target ];
  };

  home.activation.gsrConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${gsrPatchConfig}
    run /run/current-system/sw/bin/gsr-ui-cli reload-config >/dev/null 2>&1 || true
  '';
}
