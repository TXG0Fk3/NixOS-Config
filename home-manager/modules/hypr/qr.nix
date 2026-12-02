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
in
{
  home.packages = [ screenQr ];
}
