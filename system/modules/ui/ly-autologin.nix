{
  config,
  lib,
  pkgs,
  utils,
  ...
}:

let
  cfg = config.services.displayManager.ly.rebootAutologin;
  active =
    config.services.displayManager.ly.enable
    && cfg.enable
    && !config.services.displayManager.autoLogin.enable;

  tokenDir = "/var/lib/ly-reboot-autologin";
  tokenFile = "${tokenDir}/token";
  oneshotDir = "/run/ly-oneshot";
  sessionsRoot = "${config.services.displayManager.sessionData.desktops}/share";

  # Armed only from an active, unlocked local graphical session via pkexec
  lyArmRebootAutologin = pkgs.writeShellApplication {
    name = "ly-arm-reboot-autologin";
    runtimeInputs = with pkgs; [
      coreutils
      getent
      gnused
      systemd
      util-linux
    ];
    text = ''
      check_exclusive=0
      [ "''${1:-}" = "--check-exclusive" ] && check_exclusive=1

      if [ "$(id -u)" -ne 0 ]; then
        logger -t ly-autologin "arm: abort euid=$(id -u) != 0"
        exit 0
      fi

      uid="''${PKEXEC_UID:-}"
      if [ -z "$uid" ]; then
        logger -t ly-autologin "arm: abort empty pkexec_uid"
        exit 0
      fi
      if [[ ! "$uid" =~ ^[0-9]+$ ]] || [ "$uid" -lt 1000 ]; then
        logger -t ly-autologin "arm: abort invalid uid=$uid"
        exit 0
      fi

      if [ "$check_exclusive" -eq 1 ]; then
        while read -r sid sess_uid _rest; do
          [ -n "$sid" ] && [ -n "$sess_uid" ] || continue
          sess_class=$(loginctl show-session "$sid" -p Class --value 2>/dev/null || true)
          if [ "$sess_class" = "user" ] && [ "$sess_uid" != "$uid" ]; then
            logger -t ly-autologin "reboot: refused due to other active user session sid=$sid sess_uid=$sess_uid"
            echo "Error: another user session is active; refusing unprivileged reboot." >&2
            exit 2
          fi
        done < <(loginctl list-sessions --no-legend 2>/dev/null || true)
      fi

      user=$(getent passwd "$uid" | cut -d: -f1 || true)
      user_re='^[A-Za-z_][A-Za-z0-9_.-]*$'
      if [ -z "$user" ] || [ "$user" = "root" ] || [[ ! "$user" =~ $user_re ]]; then
        logger -t ly-autologin "arm: abort invalid user=$user for uid=$uid"
        exit 0
      fi
      if [ "$(id -u "$user" 2>/dev/null || true)" != "$uid" ]; then
        logger -t ly-autologin "arm: abort id mismatch for user=$user uid=$uid"
        exit 0
      fi

      chosen_type=""
      chosen_desktop=""
      chosen_unit=""

      while read -r sid sess_uid _rest; do
        [ -n "$sid" ] && [ "$sess_uid" = "$uid" ] || continue
        s_state=""
        s_remote=""
        s_locked=""
        s_class=""
        s_type=""
        s_desktop=""
        s_unit=""
        while IFS='=' read -r k v; do
          case "$k" in
            State) s_state="$v" ;;
            Remote) s_remote="$v" ;;
            LockedHint) s_locked="$v" ;;
            Class) s_class="$v" ;;
            Type) s_type="$v" ;;
            Desktop) s_desktop="$v" ;;
            Scope) s_unit="$v" ;;
          esac
        done < <(
          loginctl show-session "$sid" \
            -p State -p Remote -p LockedHint -p Class -p Type -p Desktop -p Scope 2>/dev/null || true
        )

        if [ "$s_state" = "active" ] \
           && [ "$s_remote" = "no" ] \
           && [ "$s_locked" = "no" ] \
           && [ "$s_class" = "user" ] \
           && { [ "$s_type" = "wayland" ] || [ "$s_type" = "x11" ]; }; then
          chosen_type="$s_type"
          chosen_desktop="$s_desktop"
          chosen_unit="$s_unit"
          break
        fi
      done < <(loginctl list-sessions --no-legend 2>/dev/null || true)

      if [ -z "$chosen_type" ]; then
        logger -t ly-autologin "skip: no active unlocked local graphical session for uid=$uid" || true
        exit 0
      fi

      session_name=""
      if [ "$chosen_type" = "wayland" ] && [ -n "$chosen_unit" ]; then
        cg=$(systemctl show -p ControlGroup --value "$chosen_unit" 2>/dev/null || true)
        if [ -n "$cg" ] && [ -r "/sys/fs/cgroup$cg/cgroup.procs" ]; then
          while read -r pid; do
            [ -n "$pid" ] || continue
            cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
            env_base=$(
              printf '%s\n' "$cmdline" \
                | sed -n 's/.*wayland-session-envelope@\([^[:space:]\/]*\)\.desktop\.target.*/\1/p' \
                | head -n1 || true
            )
            if [ -n "$env_base" ] && [ -f "${sessionsRoot}/wayland-sessions/''${env_base}-uwsm.desktop" ]; then
              session_name="''${env_base}-uwsm"
              break
            fi
          done < "/sys/fs/cgroup$cg/cgroup.procs"
        fi
      fi

      if [ -z "$session_name" ] && [ -n "$chosen_desktop" ]; then
        session_name="$chosen_desktop"
      fi

      session_re='^[A-Za-z0-9._() -]+$'
      if [ -z "$session_name" ] || [[ ! "$session_name" =~ $session_re ]]; then
        logger -t ly-autologin "skip: invalid or empty session_name='$session_name' for uid=$uid" || true
        exit 0
      fi

      boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)
      now=$(date +%s)
      [ -n "$boot_id" ] || exit 0

      install -d -m0700 -o root -g root "${tokenDir}"
      tmp=$(mktemp "${tokenDir}/.token.XXXXXX")
      chmod 0600 "$tmp"
      printf 'UID=%s\nUSER=%s\nSESSION=%s\nTIMESTAMP=%s\nBOOT_ID=%s\n' \
        "$uid" "$user" "$session_name" "$now" "$boot_id" > "$tmp"
      mv -f "$tmp" "${tokenFile}"
      logger -t ly-autologin "armed user=$user uid=$uid session=$session_name" || true
    '';
  };

  lyReboot = pkgs.writeShellApplication {
    name = "ly-reboot";
    runtimeInputs = with pkgs; [
      coreutils
      systemd
      util-linux
    ];
    text = ''
      logger -t ly-autologin "ly-reboot: uid=$(id -u) pkexec_uid=''${PKEXEC_UID:-} sudo_uid=''${SUDO_UID:-}"
      if [ "$(id -u)" -ne 0 ]; then
        echo "Error: run ly-reboot via pkexec." >&2
        exit 1
      fi

      if [ -n "''${PKEXEC_UID:-}" ]; then
        rc=0
        "${lyArmRebootAutologin}/bin/ly-arm-reboot-autologin" --check-exclusive || rc=$?
        if [ "$rc" -eq 2 ]; then
          exit 1
        elif [ "$rc" -ne 0 ]; then
          logger -t ly-autologin "ly-reboot: ly-arm-reboot-autologin failed rc=$rc"
        fi
      else
        logger -t ly-autologin "ly-reboot: skipped arming (no PKEXEC_UID)"
      fi

      if ! systemctl reboot; then
        rm -f "${tokenFile}"
        exit 1
      fi
    '';
  };

  # Consumes the one-shot token atomically before launching Ly
  lyLaunch = pkgs.writeShellApplication {
    name = "ly-launch";
    runtimeInputs = with pkgs; [
      coreutils
      gnused
      util-linux
    ];
    text = ''
      rm -rf "${oneshotDir}"

      use_oneshot=0
      tok_uid=""
      tok_user=""
      tok_session=""
      tok_ts=""
      tok_boot=""
      tok_reason="missing"

      if [ -f "${tokenFile}" ] && [ ! -L "${tokenFile}" ]; then
        tok_owner=$(stat -c '%u' "${tokenFile}" 2>/dev/null || true)
        if [ "$tok_owner" = "0" ]; then
          tmp_tok=$(mktemp "${tokenDir}/.consuming.XXXXXX")
          chmod 0600 "$tmp_tok"
          if mv -f "${tokenFile}" "$tmp_tok" 2>/dev/null; then
            tok_uid=$(sed -n 's/^UID=//p' "$tmp_tok" | head -n1 || true)
            tok_user=$(sed -n 's/^USER=//p' "$tmp_tok" | head -n1 || true)
            tok_session=$(sed -n 's/^SESSION=//p' "$tmp_tok" | head -n1 || true)
            tok_ts=$(sed -n 's/^TIMESTAMP=//p' "$tmp_tok" | head -n1 || true)
            tok_boot=$(sed -n 's/^BOOT_ID=//p' "$tmp_tok" | head -n1 || true)
            tok_reason="parsed"
          else
            tok_reason="mv_failed"
          fi
          rm -f "${tokenFile}" "$tmp_tok"
        else
          tok_reason="bad_owner($tok_owner)"
          rm -f "${tokenFile}"
        fi
      fi

      user_re='^[A-Za-z_][A-Za-z0-9_.-]*$'
      session_re='^[A-Za-z0-9._() -]+$'
      if [[ "$tok_uid" =~ ^[0-9]+$ ]] \
         && [ "$tok_uid" -ge 1000 ] \
         && [[ "$tok_user" =~ $user_re ]] \
         && [ "$tok_user" != "root" ] \
         && [ "$(id -u "$tok_user" 2>/dev/null || true)" = "$tok_uid" ] \
         && [[ "$tok_session" =~ $session_re ]] \
         && [[ "$tok_ts" =~ ^[0-9]+$ ]]; then
        now=$(date +%s)
        age=$((now - tok_ts))
        cur_boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)
        if [ "$age" -ge 0 ] \
           && [ "$age" -le 180 ] \
           && [ -n "$tok_boot" ] \
           && [ -n "$cur_boot" ] \
           && [ "$tok_boot" != "$cur_boot" ]; then
          use_oneshot=1
        else
          tok_reason="time_or_boot(age=$age,same_boot=$([ "$tok_boot" = "$cur_boot" ] && echo 1 || echo 0))"
        fi
      elif [ "$tok_reason" = "parsed" ]; then
        tok_reason="invalid_fields(uid=$tok_uid,user=$tok_user,session=$tok_session)"
      fi

      if [ "$use_oneshot" -eq 1 ]; then
        msg="ly-launch: using one-shot autologin for user=$tok_user session=$tok_session (age=''${age}s)"
        logger -t ly-autologin "$msg"
        echo "$msg" >&2
        install -d -m0700 -o root -g root "${oneshotDir}"
        install -m0600 -o root -g root /etc/ly/config.ini "${oneshotDir}/config.ini"
        printf '\nauto_login_service=ly-autologin\nauto_login_user=%s\nauto_login_session=%s\n' \
          "$tok_user" "$tok_session" >> "${oneshotDir}/config.ini"
        exec /run/current-system/sw/bin/ly --config "${oneshotDir}"
      fi

      msg="ly-launch: no valid one-shot token ($tok_reason), starting normal ly"
      logger -t ly-autologin "$msg"
      echo "$msg" >&2
      exec /run/current-system/sw/bin/ly
    '';
  };

  shellRebootWrapper = ''
    reboot() {
      if [ "''${EUID:-$(id -u)}" -ne 0 ] && [ "$#" -eq 0 ] && [ -z "''${SSH_CONNECTION:-}" ] && [ -x /run/current-system/sw/bin/ly-reboot ]; then
        /run/wrappers/bin/pkexec /run/current-system/sw/bin/ly-reboot
      else
        command reboot "$@"
      fi
    }

    systemctl() {
      if [ "''${EUID:-$(id -u)}" -ne 0 ] && [ "$#" -eq 1 ] && [ "$1" = "reboot" ] && [ -z "''${SSH_CONNECTION:-}" ] && [ -x /run/current-system/sw/bin/ly-reboot ]; then
        /run/wrappers/bin/pkexec /run/current-system/sw/bin/ly-reboot
      else
        command systemctl "$@"
      fi
    }
  '';
in
{
  options.services.displayManager.ly.rebootAutologin = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable one-shot autologin back into the requesting non-root user on reboot.";
    };
    armBin = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      internal = true;
      readOnly = true;
      default = if active then "${lyArmRebootAutologin}/bin/ly-arm-reboot-autologin" else null;
      description = "Internal path to the root-only autologin arming helper.";
    };
    tokenFile = lib.mkOption {
      type = lib.types.str;
      internal = true;
      readOnly = true;
      default = tokenFile;
      description = "Internal path to the one-shot reboot autologin token file.";
    };
  };

  config = lib.mkIf active {
    services.displayManager.generic.execCmd = lib.mkForce "exec ${lyLaunch}/bin/ly-launch";

    security = {
      polkit = {
        enable = lib.mkDefault true;
        enablePkexecWrapper = lib.mkDefault true;
        extraConfig = ''
          polkit.addRule(function(action, subject) {
            if (action.id == "org.freedesktop.policykit.exec" &&
                subject.user != "root" &&
                subject.local &&
                subject.active) {
              var prog = action.lookup("program");
              if (prog == "${lyReboot}/bin/ly-reboot" || prog == "/run/current-system/sw/bin/ly-reboot") {
                return polkit.Result.YES;
              }
            }
          });
        '';
      };

      pam.services.ly-autologin = {
        useDefaultRules = false;
        rules = {
          auth = utils.pam.autoOrderRules [
            {
              name = "nologin";
              control = "requisite";
              modulePath = "${config.security.pam.package}/lib/security/pam_nologin.so";
            }
            {
              name = "ly-normal-user";
              control = "required";
              modulePath = "${config.security.pam.package}/lib/security/pam_succeed_if.so";
              settings.quiet = true;
              args = lib.mkBefore [
                "uid"
                ">="
                "1000"
              ];
            }
            {
              name = "permit";
              control = "required";
              modulePath = "${config.security.pam.package}/lib/security/pam_permit.so";
            }
          ];
          account = utils.pam.autoOrderRules [
            {
              name = "ly";
              control = "include";
              modulePath = "ly";
            }
          ];
          password = utils.pam.autoOrderRules [
            {
              name = "ly";
              control = "include";
              modulePath = "ly";
            }
          ];
          session = utils.pam.autoOrderRules [
            {
              name = "ly";
              control = "include";
              modulePath = "ly";
            }
          ];
        };
      };
    };

    environment.systemPackages = [ lyReboot ];

    systemd.tmpfiles.rules = [ "d ${tokenDir} 0700 root root -" ];

    systemd.services.ly-clear-reboot-autologin-on-poweroff = {
      description = "Clear one-shot Ly autologin token on poweroff or halt";
      unitConfig.DefaultDependencies = false;
      wantedBy = [
        "poweroff.target"
        "halt.target"
      ];
      before = [
        "shutdown.target"
        "umount.target"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.coreutils}/bin/rm -f ${tokenFile}";
      };
    };

    programs = {
      zsh.interactiveShellInit = lib.mkAfter shellRebootWrapper;
      bash.interactiveShellInit = lib.mkAfter shellRebootWrapper;
    };
  };
}
