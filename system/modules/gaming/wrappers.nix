{ pkgs }:

let
  # Convenient Gamescope wrapper for Steam launch options (e.g. `gs %command%`, `gs --fsr 720 --vrr %command%`)
  gs = pkgs.writeShellScriptBin "gs" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: gs [-f|--fsr [HEIGHT|HEIGHTp]] [-v|--vrr] [--] <command...>' \
        '  gs %command%                 1080p fullscreen + cursor grab' \
        '  gs --fsr %command%           900p -> 1080p FSR1 upscale' \
        '  gs --fsr 720 %command%       720p (16:9) -> 1080p FSR1 upscale' \
        '  gs --vrr %command%           1080p fullscreen + VRR' \
        '  gs --fsr 720 --vrr %command% Combine flags'
      exit 0
    fi

    args=(-W 1920 -H 1080 -f --force-grab-cursor)
    use_fsr=0
    fsr_h=900
    use_vrr=0

    while [ "$#" -gt 0 ]; do
      case "$1" in
        -f|--fsr)
          use_fsr=1
          shift
          if [ "$#" -gt 0 ]; then
            if [[ "$1" =~ ^([0-9]+)p$ ]] && [ "''${BASH_REMATCH[1]}" -gt 0 ] && [ "''${BASH_REMATCH[1]}" -le 1080 ]; then
              fsr_h="''${BASH_REMATCH[1]}"
              shift
            elif [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 360 ] && [ "$1" -le 1080 ]; then
              fsr_h="$1"
              shift
            fi
          fi
          ;;
        -v|--vrr)
          use_vrr=1
          shift
          ;;
        --)
          shift
          break
          ;;
        -*)
          echo "gs: unknown option: $1" >&2
          exit 1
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

  # Convenient FSR 4 INT8 wrapper for Steam launch options (e.g. `fsr4 %command%`, `fsr4 --rdna2 --mlfg %command%`)
  fsr4 = pkgs.writeShellScriptBin "fsr4" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: fsr4 [-i|--ind] [-r|--rdna2 | -l|--lite] [-o|--opti] [-m|--mlfg] [--] <command...>' \
        '  fsr4 %command%            Enable PROTON_FSR4_UPGRADE=1 + int8 model' \
        '  fsr4 --ind %command%      Also show on-screen FSR4 indicator' \
        '  fsr4 --rdna2 %command%    Use int8_rdna2 model (requires FSR4 >= 4.1.2)' \
        '  fsr4 --lite %command%     Use int8_lite model (requires FSR4 >= 4.1.2)' \
        '  fsr4 --opti %command%     Also enable PROTON_USE_OPTISCALER=1' \
        '  fsr4 --mlfg %command%     Also enable PROTON_MLFG_UPGRADE=1'
      exit 0
    fi

    export PROTON_FSR4_UPGRADE="''${PROTON_FSR4_UPGRADE:-1}"
    export PROTON_FSR4_MODEL="''${PROTON_FSR4_MODEL:-int8}"

    while [ "$#" -gt 0 ]; do
      case "$1" in
        -i|--ind)
          export PROTON_FSR4_INDICATOR=1
          shift
          ;;
        -r|--rdna2)
          export PROTON_FSR4_MODEL=int8_rdna2
          shift
          ;;
        -l|--lite)
          export PROTON_FSR4_MODEL=int8_lite
          shift
          ;;
        -o|--opti)
          export PROTON_USE_OPTISCALER=1
          shift
          ;;
        -m|--mlfg)
          export PROTON_MLFG_UPGRADE=1
          shift
          ;;
        --)
          shift
          break
          ;;
        -*)
          echo "fsr4: unknown option: $1" >&2
          exit 1
          ;;
        *)
          break
          ;;
      esac
    done

    [ "$#" -gt 0 ] || { echo "fsr4: missing command" >&2; exit 1; }
    exec "$@"
  '';

  # Convenient VRAM cap wrapper for Steam launch options (e.g. `vramcap %command%`, `vramcap 6 --nodxr %command%`)
  vramcap = pkgs.writeShellScriptBin "vramcap" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: vramcap [SIZE] [-n|--nodxr] [--] <command...>' \
        '  SIZE accepts GiB (e.g. 6, 6.5, 6G, 6.5GiB) or MiB (e.g. 6144, 6656M)' \
        '  vramcap %command%               Report 6144 MiB (6 GiB) VRAM (Vulkan + DXVK)' \
        '  vramcap 6.5 %command%           Report 6656 MiB (6.5 GiB) VRAM (Vulkan + DXVK)' \
        '  vramcap 6 --nodxr %command%     Report 6144 MiB VRAM + VKD3D_CONFIG=nodxr' \
        '  vramcap 6656 %command%          Report 6656 MiB VRAM (Vulkan + DXVK)'
      exit 0
    fi

    heap_mib=6144
    use_nodxr=0

    while [ "$#" -gt 0 ]; do
      case "$1" in
        -n|--nodxr)
          use_nodxr=1
          shift
          ;;
        --)
          shift
          break
          ;;
        -*)
          echo "vramcap: unknown option: $1" >&2
          exit 1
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

  # Convenient LSFG-VK wrapper for Steam launch options (e.g. `lsfg %command%`, `lsfg 2 --perf --flow 0.8 %command%`)
  # Auto-discovers lsfg-vk.dll across all Steam libraries via libraryfolders.vdf.
  lsfg = pkgs.writeShellScriptBin "lsfg" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: lsfg [MULT] [-p|--perf] [-f|--flow SCALE] [--] <command...>' \
        '  lsfg %command%                      2x frame generation (auto-discovers DLL)' \
        '  lsfg 3 %command%                    3x frame generation' \
        '  lsfg 2 --perf %command%             2x + performance mode' \
        '  lsfg 2 --flow 0.8 %command%         2x + flow scale (0.25 to 1.0)'
      exit 0
    fi

    mult=2
    use_perf=0
    flow_scale=""

    while [ "$#" -gt 0 ]; do
      case "$1" in
        -p|--perf)
          use_perf=1
          shift
          ;;
        -f|--flow)
          if [ "$#" -lt 2 ]; then
            echo "lsfg: missing value for $1" >&2
            exit 1
          fi
          flow_scale="$2"
          shift 2
          ;;
        --)
          shift
          break
          ;;
        -*)
          echo "lsfg: unknown option: $1" >&2
          exit 1
          ;;
        [0-9]*)
          if [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -gt 1 ]; then
            mult="$1"
            shift
          else
            break
          fi
          ;;
        *)
          break
          ;;
      esac
    done

    [ "$#" -gt 0 ] || { echo "lsfg: missing command" >&2; exit 1; }

    dll="''${LSFGVK_DLL_PATH:-}"
    if [ -z "$dll" ]; then
      libs=()
      for vdf in "$HOME/.local/share/Steam/steamapps/libraryfolders.vdf" "$HOME/.steam/steam/steamapps/libraryfolders.vdf"; do
        [ -r "$vdf" ] || continue
        while IFS= read -r line; do
          if [[ "$line" =~ \"path\"[[:space:]]+\"([^\"]+)\" ]]; then
            libs+=("''${BASH_REMATCH[1]}")
          fi
        done < "$vdf"
      done
      libs+=("$HOME/.local/share/Steam" "$HOME/.steam/steam")

      for lib in "''${libs[@]}"; do
        for name in lsfg-vk.dll Lossless.dll; do
          candidate="$lib/steamapps/common/Lossless Scaling/$name"
          if [ -r "$candidate" ]; then
            dll="$candidate"
            break 2
          fi
        done
      done
    fi

    if [ -n "$dll" ]; then
      layer_dir="${pkgs.lsfg-vk}/share/vulkan/implicit_layer.d"
      case ":''${VK_ADD_IMPLICIT_LAYER_PATH:-}:" in
        *:"$layer_dir":*) ;;
        *)
          export VK_ADD_IMPLICIT_LAYER_PATH="''${VK_ADD_IMPLICIT_LAYER_PATH:+''${VK_ADD_IMPLICIT_LAYER_PATH}:}$layer_dir"
          ;;
      esac
      export LSFGVK_ENV=1
      export LSFGVK_DLL_PATH="$dll"
      export LSFGVK_MULTIPLIER="$mult"
      [ "$use_perf" -eq 1 ] && export LSFGVK_PERFORMANCE_MODE=1
      [ -n "$flow_scale" ] && export LSFGVK_FLOW_SCALE="$flow_scale"
    else
      echo "lsfg: could not find lsfg-vk.dll in Steam libraries, launching without LSFG-VK" >&2
    fi

    exec "$@"
  '';

  # Convenient Proton native Wayland wrapper for Steam launch options (e.g. `pwl %command%`, `pwl --hdr %command%`)
  pwl = pkgs.writeShellScriptBin "pwl" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: pwl [-H|--hdr] [--] <command...>' \
        '  pwl %command%         Enable PROTON_ENABLE_WAYLAND=1 (bypass XWayland)' \
        '  pwl --hdr %command%   Also enable PROTON_ENABLE_HDR=1'
      exit 0
    fi

    export PROTON_ENABLE_WAYLAND="''${PROTON_ENABLE_WAYLAND:-1}"

    while [ "$#" -gt 0 ]; do
      case "$1" in
        -H|--hdr)
          export PROTON_ENABLE_HDR=1
          shift
          ;;
        --)
          shift
          break
          ;;
        -*)
          echo "pwl: unknown option: $1" >&2
          exit 1
          ;;
        *)
          break
          ;;
      esac
    done

    [ "$#" -gt 0 ] || { echo "pwl: missing command" >&2; exit 1; }
    exec "$@"
  '';
in
[
  fps
  fsr4
  gs
  lsfg
  pwl
  vramcap
]
