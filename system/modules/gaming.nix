{
  colors,
  lib,
  pkgs,
  ...
}:

let
  c = colors;
  hex = lib.removePrefix "#";
  font = "${pkgs.nerd-fonts.jetbrains-mono}/share/fonts/truetype/NerdFonts/JetBrainsMono/JetBrainsMonoNerdFontMono-Medium.ttf";

  gamemodeStart = pkgs.writeShellScript "gamemode-start" ''
    ${pkgs.scx-loader}/bin/scxctl switch -s lavd -m gaming || true
    ${pkgs.procps}/bin/pkill -RTMIN+14 waybar 2>/dev/null || true
  '';

  gamemodeEnd = pkgs.writeShellScript "gamemode-end" ''
    ${pkgs.scx-loader}/bin/scxctl restore || true
    ${pkgs.procps}/bin/pkill -RTMIN+14 waybar 2>/dev/null || true
  '';

  # Convenient Gamescope wrapper for Steam launch options (e.g. `gs %command%`, `gs fsr 60 %command%`)
  gamescopeWrapper = pkgs.writeShellScriptBin "gs" ''
    set -euo pipefail

    if [ "$#" -eq 0 ] || [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
      printf '%s\n' \
        'Usage: gs [fsr] [vrr] [FPS] [--] <command...>' \
        '  gs %command%           1080p fullscreen + cursor grab' \
        '  gs fsr %command%       900p -> 1080p FSR1 upscale' \
        '  gs 60 %command%        1080p + 60 FPS cap + VRR' \
        '  gs fsr 60 %command%    Combine presets'
      exit 0
    fi

    args=(-W 1920 -H 1080 -f --force-grab-cursor)
    use_vrr=0

    while [ "$#" -gt 0 ]; do
      case "$1" in
        fsr)
          args+=(-w 1600 -h 900 -F fsr)
          shift
          ;;
        vrr)
          use_vrr=1
          shift
          ;;
        [0-9]*)
          if [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -gt 0 ]; then
            args+=(-r "$1")
            use_vrr=1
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

    [ "$use_vrr" -eq 1 ] && args+=(--adaptive-sync)
    [ "$#" -gt 0 ] || { echo "gs: missing command" >&2; exit 1; }

    gamescope_bin=$(command -v gamescope 2>/dev/null || echo "${pkgs.gamescope}/bin/gamescope")
    exec "$gamescope_bin" "''${args[@]}" -- "$@"
  '';

  # Work around upstream gamemode bug where IOPRIO_DONT_SET ("off") falls through to CLAMP(0, 7, value)
  gamemodePatched = pkgs.gamemode.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace daemon/gamemode-config.c \
        --replace-fail \
          'if (IOPRIO_RESET_DEFAULT == value) {' \
          'if (IOPRIO_DONT_SET == value) { /* keep disabled */ } else if (IOPRIO_RESET_DEFAULT == value) {'
    '';
  });

  # MangoHud is configured through MANGOHUD_CONFIG instead of a config file, because Steam
  # games run inside the pressure-vessel container, which does not see the host's /etc.
  # Logs go to ~/.cache because the container also does not share the whole
  # /run/user/$UID, while $HOME is shared. Multi-value options use `+` because
  # MANGOHUD_CONFIG splits top-level entries on `,`.
  mangohudConfig = lib.concatStringsSep "," [
    # Behavior & logging (feeds Waybar's custom/fps widget)
    "no_display"
    "output_folder=~/.cache/mangohud"
    "log_interval=1000"
    "autostart_log=1"

    # Layout & typography
    "position=top-left"
    "offset_x=10"
    "offset_y=10"
    "round_corners=0"
    "background_alpha=0.85"
    "alpha=1.0"
    "font_file=${font}"
    "font_size=20"
    "text_outline=0"

    # Colors
    "background_color=${hex c.bg}"
    "text_color=${hex c.fg}"
    "gpu_color=${hex c.mid}"
    "cpu_color=${hex c.mid}"
    "vram_color=${hex c.mid}"
    "ram_color=${hex c.mid}"
    "wine_color=${hex c.mid}"
    "engine_color=${hex c.accent}"
    "frametime_color=${hex c.accent}"
    "fps_color_change"
    "fps_value=30+60"
    "fps_color=${hex c.red}+${hex c.yellow}+${hex c.fg}"

    # GPU
    "gpu_stats"
    "gpu_temp"
    "gpu_junction_temp"
    "gpu_core_clock"
    "gpu_mem_clock"
    "gpu_power"
    "gpu_fan"

    # CPU
    "cpu_stats"
    "cpu_temp"
    "cpu_power"
    "cpu_mhz"

    # Memory
    "vram"
    "ram"
    "swap"

    # FPS & frametime
    "fps"
    "frametime"
    "fps_metrics=avg+0.01"
    "frame_timing"
    "show_fps_limit"

    # Engine & runtime
    "engine_version"
    "engine_short_names"
    "vulkan_driver"
    "wine"
    "winesync"
    "present_mode"
    "resolution"
  ];
in
{
  # Steam
  programs.steam = {
    enable = true;
    package = pkgs.steam.override {
      extraEnv = {
        MANGOHUD = true;
        MANGOHUD_CONFIG = mangohudConfig;
      };
    };
    extraPackages = with pkgs; [
      gamescopeWrapper
      lsfg-vk
      mangohud
    ];
  };
  hardware.steam-hardware.enable = true;

  # Gamescope & GameMode
  programs.gamescope.enable = true;
  programs.gamemode = {
    enable = true;
    package = gamemodePatched;
    settings = {
      general = {
        renice = 0;
        ioprio = "off";
        desiredgov = "performance";
      };
      filter.blacklist = [
        "EpicGamesLauncher"
        "QtWebEngineProcess"
        "WebKitWebProcess"
        "WebKitNetworkProcess"
        "WebKitGPUProcess"
      ];
      custom = {
        start = "${gamemodeStart}";
        end = "${gamemodeEnd}";
      };
    };
  };

  # sched_ext dynamic CPU scheduler (bpfland on desktop, lavd gaming via GameMode)
  services.scx-loader = {
    enable = true;
    config = {
      default_sched = "scx_bpfland";
      default_mode = "Auto";
    };
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.scx.loader.manage-schedulers" &&
          subject.isInGroup("gamemode") &&
          subject.local &&
          subject.active) {
        return polkit.Result.YES;
      }
    });
  '';

  # Auto-register all Steam games with GameMode without LD_PRELOAD on Steam UI
  systemd.user.services.steam-gamemode = {
    description = "Auto-register Steam game launches with GameMode";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    path = with pkgs; [
      inotify-tools
      procps
      systemd
    ];
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "5s";
    };
    script = ''
      declare -A seen=()
      steam_dir="$HOME/.local/share/Steam"
      while true; do
        for old_pid in "''${!seen[@]}"; do
          if [ ! -d "/proc/$old_pid" ]; then
            unset 'seen[$old_pid]'
          fi
        done

        if ! pgrep -u "$UID" -x steam >/dev/null 2>&1; then
          if [ -d "$steam_dir" ]; then
            inotifywait -qq -e create,close_write,moved_to "$steam_dir" || sleep 2
          else
            mkdir -p "$HOME/.local/share"
            inotifywait -qq -e create,moved_to "$HOME/.local/share" || sleep 5
          fi
          continue
        fi

        # Steam launches every game (native and Proton) via:
        #   reaper SteamLaunch AppId=<id> -- ...
        while read -r pid; do
          [ -n "$pid" ] || continue
          if [ -z "''${seen[$pid]:-}" ]; then
            if busctl --user call \
              com.feralinteractive.GameMode \
              /com/feralinteractive/GameMode \
              com.feralinteractive.GameMode \
              RegisterGameByPID ii "$$" "$pid" >/dev/null 2>&1; then
              seen[$pid]=1
            fi
          fi
        done < <(pgrep -u "$UID" -f 'SteamLaunch AppId=' 2>/dev/null || true)

        sleep 2
      done
    '';
  };

  # MangoHud, LSFG-VK & Gaming Tools
  environment.systemPackages = with pkgs; [
    (epic-games-launcher.override {
      extraEnv = {
        LD_PRELOAD = "libgamemodeauto.so.0";
        MANGOHUD = "1";
      };
    })
    gamescopeWrapper
    lsfg-vk
    lsfg-vk-ui
    mangohud
    protonplus
    steam-run
  ];
  environment.sessionVariables.MANGOHUD_CONFIG = mangohudConfig;
}
