{ pkgs }:

let
  # Convenient Gamescope wrapper for Steam launch options (e.g. `gs %command%`, `gs fsr 720 vrr %command%`)
  gs = pkgs.writeShellScriptBin "gs" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: gs [fsr [HEIGHT|HEIGHTp]] [vrr] [--] <command...>' \
        '  gs %command%               1080p fullscreen + cursor grab' \
        '  gs fsr %command%           900p -> 1080p FSR1 upscale' \
        '  gs fsr 720 %command%       720p (16:9) -> 1080p FSR1 upscale' \
        '  gs vrr %command%           1080p fullscreen + VRR' \
        '  gs fsr 720 vrr %command%   Combine presets'
      exit 0
    fi

    args=(-W 1920 -H 1080 -f --force-grab-cursor)
    use_fsr=0
    fsr_h=900
    use_vrr=0

    while [ "$#" -gt 0 ]; do
      case "$1" in
        fsr)
          use_fsr=1
          shift
          ;;
        vrr)
          use_vrr=1
          shift
          ;;
        [0-9]*p)
          h="''${1%p}"
          if [[ "$h" =~ ^[0-9]+$ ]] && [ "$h" -gt 0 ] && [ "$h" -le 1080 ]; then
            use_fsr=1
            fsr_h="$h"
            shift
          else
            break
          fi
          ;;
        [0-9]*)
          if [ "$use_fsr" -eq 1 ] && [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 360 ] && [ "$1" -le 1080 ]; then
            fsr_h="$1"
            shift
          else
            break
          fi
          ;;
        --)
          shift
          break
          ;;
        *)
          break
          ;;
      esac
    done

    if [ "$use_fsr" -eq 1 ]; then
      # Round 16:9 width to the nearest even integer (e.g. 768 -> 1366, 720 -> 1280)
      fsr_w=$(( ( (fsr_h * 16 + 4) / 9 + 1 ) / 2 * 2 ))
      args+=(-w "$fsr_w" -h "$fsr_h" -F fsr)
    fi
    [ "$use_vrr" -eq 1 ] && args+=(--adaptive-sync)
    [ "$#" -gt 0 ] || { echo "gs: missing command" >&2; exit 1; }

    gamescope_bin=$(command -v gamescope 2>/dev/null || echo "${pkgs.gamescope}/bin/gamescope")
    exec "$gamescope_bin" "''${args[@]}" -- "$@"
  '';

  # Convenient MangoHud FPS cap wrapper (e.g. `fps 50 %command%`, starts hidden)
  fps = pkgs.writeShellScriptBin "fps" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: fps <LIMIT> [--] <command...>' \
        '  fps 50 %command%   Cap FPS to 50 via MangoHud (hidden by default)' \
        '  fps 60 %command%   Cap FPS to 60 via MangoHud (hidden by default)'
      exit 0
    fi

    if ! [[ "''${1:-}" =~ ^[0-9]+$ ]] || [ "$1" -le 0 ]; then
      echo "fps: invalid FPS limit: ''${1:-}" >&2
      exit 1
    fi
    limit="$1"
    shift
    [ "''${1:-}" = "--" ] && shift
    [ "$#" -gt 0 ] || { echo "fps: missing command" >&2; exit 1; }

    cfg="''${MANGOHUD_CONFIG:-}"
    case ",$cfg," in
      *,no_display,*) ;;
      *) cfg="''${cfg:+$cfg,}no_display" ;;
    esac
    cfg="''${cfg:+$cfg,}fps_limit=$limit"

    export MANGOHUD=1
    export MANGOHUD_CONFIG="$cfg"

    mangohud_bin=$(command -v mangohud 2>/dev/null || echo "${pkgs.mangohud}/bin/mangohud")
    exec "$mangohud_bin" "$@"
  '';

  # Convenient FSR 4 INT8 wrapper for Steam launch options (e.g. `fsr4 %command%`, `fsr4 ind %command%`)
  fsr4 = pkgs.writeShellScriptBin "fsr4" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: fsr4 [ind] [rdna2|lite] [opti] [mlfg] [--] <command...>' \
        '  fsr4 %command%          Enable PROTON_FSR4_UPGRADE=1 + int8 model' \
        '  fsr4 ind %command%      Also show on-screen FSR4 indicator' \
        '  fsr4 rdna2 %command%    Use int8_rdna2 model (requires FSR4 >= 4.1.2)' \
        '  fsr4 lite %command%     Use int8_lite model (requires FSR4 >= 4.1.2)' \
        '  fsr4 opti %command%     Also enable PROTON_USE_OPTISCALER=1' \
        '  fsr4 mlfg %command%     Also enable PROTON_MLFG_UPGRADE=1'
      exit 0
    fi

    export PROTON_FSR4_UPGRADE="''${PROTON_FSR4_UPGRADE:-1}"
    export PROTON_FSR4_MODEL="''${PROTON_FSR4_MODEL:-int8}"

    while [ "$#" -gt 0 ]; do
      case "$1" in
        ind)
          export PROTON_FSR4_INDICATOR=1
          shift
          ;;
        rdna2)
          export PROTON_FSR4_MODEL=int8_rdna2
          shift
          ;;
        lite)
          export PROTON_FSR4_MODEL=int8_lite
          shift
          ;;
        opti)
          export PROTON_USE_OPTISCALER=1
          shift
          ;;
        mlfg)
          export PROTON_MLFG_UPGRADE=1
          shift
          ;;
        --)
          shift
          break
          ;;
        *)
          break
          ;;
      esac
    done

    [ "$#" -gt 0 ] || { echo "fsr4: missing command" >&2; exit 1; }
    exec "$@"
  '';

  # Convenient VRAM cap wrapper for Steam launch options (e.g. `vramcap %command%`, `vramcap 6656 nodxr %command%`)
  vramcap = pkgs.writeShellScriptBin "vramcap" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: vramcap [SIZE] [nodxr] [--] <command...>' \
        '  SIZE accepts GiB (e.g. 6, 6.5, 6G, 6.5GiB) or MiB (e.g. 6144, 6656M)' \
        '  vramcap %command%             Report 6144 MiB (6 GiB) VRAM (Vulkan + DXVK)' \
        '  vramcap 6.5 %command%         Report 6656 MiB (6.5 GiB) VRAM (Vulkan + DXVK)' \
        '  vramcap 6G nodxr %command%    Report 6144 MiB VRAM + VKD3D_CONFIG=nodxr' \
        '  vramcap 6656 %command%        Report 6656 MiB VRAM (Vulkan + DXVK)'
      exit 0
    fi

    heap_mib=6144
    use_nodxr=0

    while [ "$#" -gt 0 ]; do
      case "$1" in
        nodxr)
          use_nodxr=1
          shift
          ;;
        --)
          shift
          break
          ;;
        *)
          lower="''${1,,}"
          if [[ "$lower" =~ ^([0-9]+([.][0-9]+)?)(gib|gb|g)$ ]]; then
            val="''${BASH_REMATCH[1]}"
            parsed=$(${pkgs.gawk}/bin/awk -v v="$val" 'BEGIN { printf "%d", (v * 1024) + 0.5 }')
            if [ "$parsed" -gt 0 ]; then
              heap_mib="$parsed"
              shift
              continue
            fi
          elif [[ "$lower" =~ ^([0-9]+)(mib|mb|m)$ ]]; then
            val="''${BASH_REMATCH[1]}"
            if [ "$val" -gt 0 ]; then
              heap_mib="$val"
              shift
              continue
            fi
          elif [[ "$lower" =~ ^([0-9]+([.][0-9]+)?)$ ]]; then
            val="''${BASH_REMATCH[1]}"
            if [[ "$val" == *.* ]] || [ "$val" -le 64 ]; then
              parsed=$(${pkgs.gawk}/bin/awk -v v="$val" 'BEGIN { printf "%d", (v * 1024) + 0.5 }')
            else
              parsed="$val"
            fi
            if [ "$parsed" -gt 0 ]; then
              heap_mib="$parsed"
              shift
              continue
            fi
          fi
          break
          ;;
      esac
    done

    [ "$#" -gt 0 ] || { echo "vramcap: missing command" >&2; exit 1; }

    if [ -z "''${VK_VRAM_REPORT_LIMIT_DEVICE_ID:-}" ]; then
      fallback_id=""
      for dev in /sys/class/drm/card*/device; do
        [ -r "$dev/mem_info_vram_total" ] && [ -r "$dev/vendor" ] && [ -r "$dev/device" ] || continue
        read -r vendor < "$dev/vendor"
        read -r device < "$dev/device"
        if [ "$vendor" = "0x1002" ]; then
          VK_VRAM_REPORT_LIMIT_DEVICE_ID="$vendor:$device"
          break
        fi
        [ -n "$fallback_id" ] || fallback_id="$vendor:$device"
      done
      VK_VRAM_REPORT_LIMIT_DEVICE_ID="''${VK_VRAM_REPORT_LIMIT_DEVICE_ID:-$fallback_id}"
    fi

    if [ -n "''${VK_VRAM_REPORT_LIMIT_DEVICE_ID:-}" ]; then
      case ":''${VK_INSTANCE_LAYERS:-}:" in
        *:VK_LAYER_MESA_vram_report_limit:*) ;;
        *)
          export VK_INSTANCE_LAYERS="''${VK_INSTANCE_LAYERS:+''${VK_INSTANCE_LAYERS}:}VK_LAYER_MESA_vram_report_limit"
          ;;
      esac
      export VK_VRAM_REPORT_LIMIT_DEVICE_ID
      export VK_VRAM_REPORT_LIMIT_HEAP_SIZE="$heap_mib"
    else
      echo "vramcap: could not detect GPU vendor/device ID, skipping Vulkan layer" >&2
    fi

    export DXVK_CONFIG="''${DXVK_CONFIG:+''${DXVK_CONFIG};}dxgi.maxDeviceMemory = $heap_mib;"

    if [ "$use_nodxr" -eq 1 ]; then
      case ",''${VKD3D_CONFIG:-}," in
        *,nodxr,*) ;;
        *)
          export VKD3D_CONFIG="''${VKD3D_CONFIG:+''${VKD3D_CONFIG},}nodxr"
          ;;
      esac
    fi

    exec "$@"
  '';
in
[
  fps
  fsr4
  gs
  vramcap
]
