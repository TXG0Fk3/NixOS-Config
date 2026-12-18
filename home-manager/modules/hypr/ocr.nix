{
  pkgs,
  ...
}:

let
  tesseract = pkgs.tesseract.override {
    enableLanguages = [
      "eng"
      "por"
    ];
  };

  regionOcr = pkgs.writeShellScript "region-ocr" ''
    set -o pipefail
    # hyprshot exits non-zero even on success
    { ${pkgs.hyprshot}/bin/hyprshot -m region -z -s --raw 2>/dev/null || true; } \
      | ${tesseract}/bin/tesseract stdin stdout -l "''${1:-eng+por}" 2>/dev/null \
      | ${pkgs.coreutils}/bin/tr -d '\f'
  '';

  screenOcr = pkgs.writeShellScriptBin "screen-ocr" ''
    set -o pipefail

    text=$(${regionOcr} por+eng) || exit 0

    if [ -z "$(printf '%s' "$text" | ${pkgs.coreutils}/bin/tr -d '[:space:]')" ]; then
      ${pkgs.dunst}/bin/dunstify -a "screen-ocr" "OCR" "No text recognized"
      exit 0
    fi

    printf '%s' "$text" | ${pkgs.wl-clipboard}/bin/wl-copy
    ${pkgs.dunst}/bin/dunstify -a "screen-ocr" "OCR" "Copied ''${#text} characters"
  '';

  screenTranslate = pkgs.writeShellScriptBin "screen-translate" ''
    set -uo pipefail

    text=""
    if [ "''${1:-}" = "--clip" ]; then
      text=$(${pkgs.wl-clipboard}/bin/wl-paste --primary --no-newline 2>/dev/null) || text=""
      if [ -z "$(printf '%s' "$text" | ${pkgs.coreutils}/bin/tr -d '[:space:]')" ]; then
        text=$(${pkgs.wl-clipboard}/bin/wl-paste --no-newline 2>/dev/null) || text=""
      fi
    elif [ "$#" -gt 0 ]; then
      text="$*"
    else
      text=$(${regionOcr} eng+por) || exit 0
    fi

    if [ -z "$(printf '%s' "$text" | ${pkgs.coreutils}/bin/tr -d '[:space:]')" ]; then
      ${pkgs.dunst}/bin/dunstify -a "screen-translate" -u low -t 2500 "TRANSLATE" "No text found"
      exit 0
    fi

    src_lang="auto"
    translated=""
    provider=""
    any_ok=0

    if resp=$(${pkgs.curl}/bin/curl -fsSL --connect-timeout 10 --max-time 20 \
      -A "Mozilla/5.0" \
      --data-urlencode "q=$text" \
      "https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=auto&tl=pt-BR" 2>/dev/null); then
      any_ok=1
      provider="Google"
      src_lang=$(printf '%s' "$resp" | ${pkgs.jq}/bin/jq -r '.[0][1] // "auto"' 2>/dev/null) || src_lang="auto"
      translated=$(printf '%s' "$resp" | ${pkgs.jq}/bin/jq -r '.[0][0] // empty' 2>/dev/null) || translated=""
    fi

    if [ -z "$translated" ] && resp=$(${pkgs.curl}/bin/curl -fsSL --connect-timeout 10 --max-time 20 \
      -A "Mozilla/5.0" \
      --data-urlencode "q=$text" \
      "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=pt-BR&dt=t" 2>/dev/null); then
      any_ok=1
      provider="Google (gtx)"
      src_lang=$(printf '%s' "$resp" | ${pkgs.jq}/bin/jq -r '.[2] // "auto"' 2>/dev/null) || src_lang="auto"
      translated=$(printf '%s' "$resp" | ${pkgs.jq}/bin/jq -r '[.[0][][0]] | join("")' 2>/dev/null) || translated=""
    fi

    if [ -z "$translated" ] && resp=$(${pkgs.curl}/bin/curl -fsSL -G --connect-timeout 10 --max-time 20 \
      --data-urlencode "q=''${text:0:500}" \
      "https://api.mymemory.translated.net/get?langpair=Autodetect|pt-BR" 2>/dev/null); then
      any_ok=1
      provider="MyMemory"
      src_lang=$(printf '%s' "$resp" | ${pkgs.jq}/bin/jq -r '.matches[0].source // "auto"' 2>/dev/null) || src_lang="auto"
      translated=$(printf '%s' "$resp" | ${pkgs.jq}/bin/jq -r 'select(.responseStatus == 200) | .responseData.translatedText // empty' 2>/dev/null) || translated=""
    fi

    if [ -z "$translated" ]; then
      if [ "$any_ok" -eq 0 ]; then
        ${pkgs.dunst}/bin/dunstify -a "screen-translate" -u normal -t 3000 "TRANSLATE" "Translation request failed"
      else
        ${pkgs.dunst}/bin/dunstify -a "screen-translate" -u normal -t 3000 "TRANSLATE" "Empty translation response"
      fi
      exit 1
    fi

    ${pkgs.kitty}/bin/kitty --class screen-translate --title "Translate" -o window_padding_width=14 \
      ${pkgs.bash}/bin/bash -c '
        ${pkgs.ncurses}/bin/clear
        cols=$(${pkgs.ncurses}/bin/tput cols)
        [ "$cols" -lt 20 ] && cols=40
        printf "\033[38;2;0;254;255mTRANSLATE\033[0m  \033[38;2;89;89;89m[%s -> pt-BR | %s]\033[0m\n" "$1" "$3"
        printf "\033[38;2;89;89;89m"
        printf "%*s" "$cols" "" | ${pkgs.coreutils}/bin/tr " " "-"
        printf "\033[0m\n\n"
        printf "%s\n\n" "$2" | ${pkgs.coreutils}/bin/fold -s -w "$cols"
        printf "\033[38;2;0;254;255m[c]\033[0m copy  \033[38;2;0;254;255m[any key]\033[0m close"
        IFS= read -rsn1 key
        if [ "$key" = "c" ] || [ "$key" = "C" ]; then
          printf "%s" "$2" | ${pkgs.util-linux}/bin/setsid ${pkgs.wl-clipboard}/bin/wl-copy >/dev/null 2>&1
          ${pkgs.dunst}/bin/dunstify -a "screen-translate" -t 2500 "TRANSLATE" "Copied to clipboard"
        fi
      ' _ "$src_lang" "$translated" "$provider"
  '';
in
{
  home.packages = [
    screenOcr
    screenTranslate
  ];
}
