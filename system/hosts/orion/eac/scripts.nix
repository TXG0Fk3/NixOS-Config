{
  pkgs,
  esp,
  pkiBundle,
  eacLabel,
  eacLoaderDir,
  eacEntryFile,
  eacCustomDbDer,
  eacCaCrt,
  eacCaDer,
  modDirVersion,
  armAutologinBin ? null,
  autologinTokenFile ? null,
}:

let
  # Shared shell helpers (reused by both CLI tools and activation script)

  findEacBootNum = ''
    eac_bootnum() {
      local src partuuid
      src=$(findmnt -no SOURCE --target "${esp}" 2>/dev/null || true)
      [ -n "$src" ] || return 0
      partuuid=$(lsblk -no PARTUUID "$src" 2>/dev/null | head -n1 || true)
      if [ -z "$partuuid" ]; then
        partuuid=$(blkid -s PARTUUID -o value "$src" 2>/dev/null || true)
      fi
      if [ -n "$partuuid" ]; then
        efibootmgr -v 2>/dev/null \
          | grep -iF "$partuuid" \
          | grep -iF '\EFI\cachyos-eac\systemd-bootx64.efi' \
          | sed -n 's/^Boot\([0-9A-F]\{4\}\)\*\? .*/\1/p' \
          | head -n1 || true
      else
        efibootmgr -v 2>/dev/null \
          | grep -iF '\EFI\cachyos-eac\systemd-bootx64.efi' \
          | sed -n 's/^Boot\([0-9A-F]\{4\}\)\*\? .*/\1/p' \
          | head -n1 || true
      fi
    }
  '';

  ensureInBootOrder = ''
    ensure_in_bootorder() {
      local num="$1" order
      [ -n "$num" ] || return 0
      order=$(efibootmgr 2>/dev/null \
        | sed -n 's/^BootOrder: //p' \
        | head -n1 || true)
      case ",$order," in
        *",$num,"*) return 0 ;;
      esac
      if [ -n "$order" ]; then
        efibootmgr --quiet --bootorder "$order,$num" \
          || echo "cachyos-eac: warning: failed to append $num to BootOrder" >&2
      else
        efibootmgr --quiet --bootorder "$num" \
          || echo "cachyos-eac: warning: failed to set BootOrder to $num" >&2
      fi
    }
  '';

  # CLI utilities

  eacBoot = pkgs.writeShellApplication {
    name = "eac-boot";
    runtimeInputs = with pkgs; [
      coreutils
      efibootmgr
      gnugrep
      gnused
      systemd
      util-linux
    ];
    text = ''
      if [ "$(id -u)" -ne 0 ]; then
        echo "Error: run eac-boot as root (or via pkexec)." >&2
        exit 1
      fi

      [ -f "${eacEntryFile}" ] || {
        echo "Error: missing ${eacEntryFile}. Run nr first." >&2
        exit 1
      }
      [ -f "${eacLoaderDir}/systemd-bootx64.efi" ] || {
        echo "Error: missing ${eacLoaderDir}/systemd-bootx64.efi. Run nr first." >&2
        exit 1
      }

      ${findEacBootNum}
      ${ensureInBootOrder}

      num=$(eac_bootnum)
      if [ -z "$num" ]; then
        echo "Error: '${eacLabel}' UEFI boot entry not found. Run nr first." >&2
        exit 1
      fi

      bootnext_armed=0
      oneshot_armed=0
      rebooted=0
      ${pkgs.lib.optionalString (armAutologinBin != null && autologinTokenFile != null) ''
        autologin_armed=0
      ''}

      rollback() {
        [ "$rebooted" -eq 1 ] && return 0
        if [ "$oneshot_armed" -eq 1 ]; then
          bootctl set-oneshot "" || true
          bootctl set-timeout-oneshot "" || true
        fi
        if [ "$bootnext_armed" -eq 1 ]; then
          efibootmgr --quiet --delete-bootnext || true
        fi
        ${pkgs.lib.optionalString (armAutologinBin != null && autologinTokenFile != null) ''
          if [ "$autologin_armed" -eq 1 ]; then
            rm -f "${autologinTokenFile}" || true
          fi
        ''}
      }
      trap rollback EXIT

      ${pkgs.lib.optionalString (armAutologinBin != null) ''
        if [ -n "''${PKEXEC_UID:-}" ]; then
          rc=0
          "${armAutologinBin}" --check-exclusive || rc=$?
          if [ "$rc" -eq 2 ]; then
            exit 1
          fi
          ${pkgs.lib.optionalString (autologinTokenFile != null) ''
            if [ "$rc" -eq 0 ]; then
              autologin_armed=1
            fi
          ''}
        fi
      ''}

      ensure_in_bootorder "$num"
      efibootmgr --quiet --bootnext "$num"
      bootnext_armed=1
      bootctl set-oneshot cachyos-eac.conf
      oneshot_armed=1
      bootctl set-timeout-oneshot 1 || true

      if ! systemctl reboot; then
        echo "Error: systemctl reboot failed." >&2
        exit 1
      fi
      rebooted=1
    '';
  };

  eacEnroll = pkgs.writeShellApplication {
    name = "eac-enroll";
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      sbctl
    ];
    text = ''
      if [ "$(id -u)" -ne 0 ]; then
        echo "Error: eac-enroll must be run with root privileges." >&2
        exit 1
      fi

      install -Dm644 "${eacCaDer}" "${eacCustomDbDer}"

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      check_enrolled() {
        rm -rf "$tmp/keys"
        if ! sbctl --disable-landlock --quiet export-enrolled-keys --dir "$tmp/keys" >/dev/null 2>&1; then
          return 1
        fi
        local der
        for der in "$tmp"/keys/DB/*.der; do
          [ -f "$der" ] || continue
          if cmp -s "$der" "${eacCaDer}"; then
            return 0
          fi
        done
        return 1
      }

      if check_enrolled; then
        echo "[ OK ] CachyOS EAC CA is already enrolled in UEFI db."
        exit 0
      fi

      if [ ! -f "${pkiBundle}/keys/KEK/KEK.key" ] || [ ! -f "${pkiBundle}/keys/db/db.key" ]; then
        echo "Error: sbctl keys not found in ${pkiBundle}." >&2
        echo "Reboot into firmware Setup Mode and re-enroll keys." >&2
        exit 1
      fi

      echo "==> Appending CachyOS EAC CA to UEFI Secure Boot db..."
      if ! sbctl enroll-keys --append --partial db --custom --ignore-immutable; then
        echo "Error: firmware rejected live db append. Put Secure Boot into Setup Mode in BIOS and enroll keys." >&2
        exit 1
      fi

      if check_enrolled; then
        echo "[ OK ] CachyOS EAC CA successfully enrolled. Reboot into EAC with: sudo eac-boot"
      else
        echo "Error: CachyOS EAC CA not found in db after enrollment." >&2
        exit 1
      fi
    '';
  };

  eacStatus = pkgs.writeShellApplication {
    name = "eac-status";
    # Continue through all checks and report a complete summary at the end
    bashOptions = [
      "nounset"
      "pipefail"
    ];
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      efibootmgr
      gawk
      gnugrep
      gnused
      openssl
      sbctl
      sbsigntool
      tpm2-tools
      util-linux
    ];
    text = ''
      if [ "$(id -u)" -ne 0 ]; then
        echo "Error: eac-status must be run with root privileges." >&2
        exit 1
      fi

      EAC_CA="${eacCaCrt}"
      EAC_CA_DER="${eacCaDer}"
      EAC_CA_NAME="CachyOS EAC CA"

      failed=0
      warned=0

      ok()   { echo "[ OK ] $*"; }
      fail() { echo "[FAIL] $*"; failed=$((failed + 1)); }
      warn() { echo "[WARN] $*"; warned=$((warned + 1)); }
      hint() { echo "       $*"; }

      cn() {
        openssl x509 -inform DER -noout -subject -nameopt multiline 2>/dev/null \
          | sed -n 's/^ *commonName *= //p'
      }

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      check_secure_boot() {
        local status
        status=$(sbctl status 2>/dev/null || true)
        if grep -q 'Secure Boot:.*Enabled' <<< "$status"; then
          ok "Secure Boot is enabled"
        else
          fail "Secure Boot is disabled"
        fi

        if grep -q 'Setup Mode:.*Disabled' <<< "$status"; then
          ok "Setup Mode is disabled"
        else
          fail "Firmware is in Setup Mode"
        fi
      }

      check_tpm() {
        if [ "$(cat /sys/class/tpm/tpm0/tpm_version_major 2>/dev/null || true)" = 2 ]; then
          ok "TPM 2.0 found"
        else
          fail "No TPM 2.0 found"
          return
        fi

        if [ -d /sys/class/tpm/tpm0/pcr-sha256 ]; then
          ok "SHA-256 PCR bank is active"
        else
          fail "SHA-256 PCR bank is not active, enable it in firmware settings"
        fi
      }

      check_db() {
        local der same_name=0

        sbctl --disable-landlock --quiet export-enrolled-keys --dir "$tmp/keys" >/dev/null 2>&1 || {
          fail "Could not read enrolled Secure Boot keys"
          return
        }
        for der in "$tmp"/keys/DB/*.der; do
          [ -f "$der" ] || continue
          if cmp -s "$der" "$EAC_CA_DER"; then
            ok "$EAC_CA_NAME is enrolled"
            return
          elif [ "$(cn < "$der")" = "$EAC_CA_NAME" ]; then
            same_name=1
          fi
        done

        if [ "$same_name" -eq 1 ]; then
          fail "A certificate named $EAC_CA_NAME is enrolled, but it does not match cachyos-eac-signing-key"
        else
          fail "$EAC_CA_NAME is not enrolled"
          hint "Run: sudo eac-enroll (save Windows BitLocker recovery key first if enabled)"
        fi
      }

      check_signature() {
        local sigs
        if [ ! -f "$1" ]; then
          fail "$1 is missing"
          return
        fi
        sigs=$(sbverify --list "$1" 2>/dev/null | grep -c '^signature' || true)
        if sbverify --cert "$EAC_CA" "$1" >/dev/null 2>&1; then
          if [ "$sigs" -eq 1 ]; then
            ok "$1 is signed only by CachyOS"
          else
            fail "$1 has $sigs signatures (expected 1)"
          fi
        else
          fail "$1 is not signed by CachyOS"
        fi
      }

      ${findEacBootNum}

      check_boot_files() {
        check_signature "${eacLoaderDir}/vmlinuz"
        check_signature "${eacLoaderDir}/systemd-bootx64.efi"

        if [ -s "${eacLoaderDir}/initrd" ]; then
          ok "${eacLoaderDir}/initrd exists"
        else
          fail "${eacLoaderDir}/initrd is missing"
        fi

        if [ -f "${eacEntryFile}" ]; then
          ok "${eacEntryFile} exists"
        else
          fail "${eacEntryFile} is missing"
        fi

        local num
        num=$(eac_bootnum)
        if [ -n "$num" ]; then
          ok "UEFI entry Boot$num (${eacLabel}) is registered"
        else
          fail "UEFI entry '${eacLabel}' is missing"
        fi
      }

      on_cmdline() {
        [ "$(tr ' ' '\n' < /proc/cmdline | grep "^''${1%%=*}=" | tail -n1 || true)" = "$1" ]
      }

      check_cmdline() {
        local opt
        local -a opts=(
          "lockdown=integrity"
          "lsm=landlock,lockdown,yama,integrity,bpf"
          "iommu.passthrough=0"
          "intel_iommu=on"
          "module.sig_enforce=1"
          "sysctl.kernel.kexec_load_disabled=1"
        )

        for opt in "''${opts[@]}"; do
          if on_cmdline "$opt"; then
            ok "$opt"
          else
            fail "$opt is missing from /proc/cmdline"
          fi
        done
      }

      check_kernel() {
        if grep -q '\[integrity\]' /sys/kernel/security/lockdown 2>/dev/null; then
          ok "Lockdown is in integrity mode"
        else
          fail "Lockdown is not in integrity mode"
        fi

        if grep -q 'bpf' /sys/kernel/security/lsm 2>/dev/null; then
          ok "BPF LSM is active"
        else
          fail "BPF LSM is not active"
        fi

        if [ "$(cat /sys/module/module/parameters/sig_enforce 2>/dev/null || true)" = Y ]; then
          ok "Module signatures are enforced"
        else
          fail "Module signatures are not enforced"
        fi

        if [ "$(cat /proc/sys/kernel/kexec_load_disabled 2>/dev/null || true)" = 1 ]; then
          ok "kexec is disabled"
        else
          fail "kexec is not disabled"
        fi

        if [ -r /sys/kernel/btf/vmlinux ]; then
          ok "BTF is available"
        else
          fail "BTF is not available (/sys/kernel/btf/vmlinux)"
        fi
      }

      check_iommu() {
        local group dev gpu devs
        local -a gpus=() others=()

        if ! compgen -G "/sys/kernel/iommu_groups/*/type" >/dev/null; then
          fail "IOMMU is disabled"
          return
        elif ! grep -qx -e DMA -e DMA-FQ /sys/kernel/iommu_groups/*/type; then
          fail "IOMMU is in passthrough mode"
          return
        fi

        for group in /sys/kernel/iommu_groups/*; do
          [ "$(cat "$group/type")" = identity ] || continue
          gpu=""
          devs=""
          for dev in "$group"/devices/*; do
            if [ "$(cat "$dev/vendor" 2>/dev/null || true)" = 0x1002 ] \
               && [[ "$(cat "$dev/class" 2>/dev/null || true)" == 0x03* ]]; then
              gpu=''${dev##*/}
            fi
            devs+=" ''${dev##*/}"
          done
          if [ -n "$gpu" ]; then
            gpus+=("$gpu")
          else
            others+=("''${devs# }")
          fi
        done

        for devs in "''${others[@]}"; do
          fail "IOMMU is bypassed by $devs"
        done
        if [ "''${#others[@]}" -eq 0 ]; then
          ok "IOMMU is enabled"
        fi
        for gpu in "''${gpus[@]}"; do
          warn "IOMMU is bypassed by AMD GPU $gpu (kernel default for AMD GPUs with PASID)"
        done
      }

      check_pcr7() {
        local data name verified=0
        local -a others=()

        tpm2_eventlog /sys/kernel/security/tpm0/binary_bios_measurements > "$tmp/eventlog" 2>/dev/null || true
        if [ ! -s "$tmp/eventlog" ]; then
          fail "Could not read TPM event log"
          return
        fi

        while read -r data; do
          [ "''${#data}" -gt 32 ] || continue
          echo "''${data:32}" | tr a-f A-F | basenc --base16 -d > "$tmp/authority.der" 2>/dev/null || continue
          if cmp -s "$tmp/authority.der" "$EAC_CA_DER"; then
            verified=1
            continue
          fi
          name=$(cn < "$tmp/authority.der")
          [ -n "$name" ] || name="unnamed certificate/hash"
          others+=("$name")
        done < <(awk '/EventNum:/ {f=0} /EV_EFI_VARIABLE_AUTHORITY/ {f=1} f && /VariableData:/ {print $2; f=0}' \
                    "$tmp/eventlog" | tr -d '"')

        if [ "$verified" -eq 1 ]; then
          ok "Boot was verified by $EAC_CA_NAME (PCR 7)"
        else
          fail "Boot was NOT verified by $EAC_CA_NAME (PCR 7)"
        fi

        for name in "''${others[@]}"; do
          [[ "$name" == Microsoft* ]] || warn "Boot was also verified by $name"
        done
      }

      summary() {
        echo
        if [ "$failed" -eq 1 ]; then
          echo "1 check failed."
        elif [ "$failed" -gt 1 ]; then
          echo "$failed checks failed."
        elif [ "''${1:-}" = boot-files ]; then
          echo "Boot files and CA checks passed. Boot into EAC (sudo eac-boot or Power Menu -> Reboot (EAC)) to check the running kernel."
        elif [ "$warned" -gt 0 ]; then
          echo "No check failed, with $warned warning(s)."
        else
          echo "All checks passed. System meets Easy Anti-Cheat Linux v2 requirements."
        fi
        exit $((failed > 0))
      }

      check_secure_boot
      check_tpm
      check_db
      check_boot_files

      if [ "$(uname -r)" != "${modDirVersion}" ]; then
        summary boot-files
      fi

      check_cmdline
      check_kernel
      check_iommu
      check_pcr7
      summary
    '';
  };
in
{
  inherit
    findEacBootNum
    ensureInBootOrder
    eacBoot
    eacEnroll
    eacStatus
    ;
}
