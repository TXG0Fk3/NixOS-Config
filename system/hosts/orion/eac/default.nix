{
  config,
  lib,
  pkgs,
  extendModules,
  ...
}:

let
  cfg = config.orion.eac;
  cachyos = pkgs.cachyosKernels;
  esp = config.boot.loader.efi.efiSysMountPoint;
  pkiBundle = toString config.boot.lanzaboote.pkiBundle;

  eacLabel = "CachyOS EAC";
  eacLoaderDir = "${esp}/EFI/cachyos-eac";
  eacEntryFile = "${esp}/loader/entries/cachyos-eac.conf";
  eacCustomDbDer = "${pkiBundle}/keys/custom/db/cachyos-eac-ca.der";
  eacCaDer = "${cachyos.cachyos-eac-signing-key}/cachyos-eac-ca.der";
  eacCaCrt =
    pkgs.runCommand "cachyos-eac-ca.crt"
      {
        nativeBuildInputs = [ pkgs.openssl ];
      }
      ''
        openssl x509 -inform DER -in "${eacCaDer}" -out "$out"
      '';

  scripts = import ./scripts.nix {
    inherit
      pkgs
      esp
      pkiBundle
      eacLabel
      eacLoaderDir
      eacEntryFile
      eacCustomDbDer
      eacCaCrt
      eacCaDer
      ;
    inherit (cachyos.linux-cachyos-eac) modDirVersion;
    armAutologinBin = config.services.displayManager.ly.rebootAutologin.armBin or null;
  };

  # Isolated child NixOS configuration (uses CachyOS signed kernel without a Lanzaboote specialisation)
  eacExtended = extendModules {
    modules = [
      {
        orion.eac.isChild = lib.mkForce true;
        boot = {
          kernelPackages = lib.mkForce cachyos.linuxPackages-cachyos-eac;
          kernelParams = [
            "lockdown=integrity"
            "iommu.passthrough=0"
            "intel_iommu=on"
            "module.sig_enforce=1"
            "sysctl.kernel.kexec_load_disabled=1"
          ];
        };
        hardware.amdgpu.overdrive.enable = lib.mkForce false;
        security.lsm = lib.mkForce [
          "landlock"
          "lockdown"
          "yama"
          "integrity"
          "bpf"
        ];
        systemd.services.dmem-low.unitConfig.ConditionPathExists = "/sys/fs/cgroup/dmem.capacity";
      }
    ];
  };
  eacConfig = eacExtended.config;

  activationPath = lib.makeBinPath (
    with pkgs;
    [
      coreutils
      diffutils
      efibootmgr
      gnugrep
      gnused
      util-linux
    ]
  );
in
{
  options.orion.eac = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install isolated CachyOS Easy Anti-Cheat (Linux v2) UEFI boot entry.";
    };
    isChild = lib.mkOption {
      type = lib.types.bool;
      internal = true;
      default = false;
      description = "Internal guard preventing recursive EAC child configuration.";
    };
  };

  config = lib.mkMerge [
    # Host tools, passwordless Rofi power-menu trigger, and on-demand EAC helper service
    (lib.mkIf cfg.enable {
      environment.systemPackages = [
        scripts.eacBoot
        scripts.eacEnroll
        scripts.eacStatus
        pkgs.sbsigntool
        pkgs.tpm2-tools
        pkgs.efibootmgr
      ];

      security.polkit.extraConfig = ''
        polkit.addRule(function(action, subject) {
          if (action.id == "org.freedesktop.policykit.exec" &&
              subject.isInGroup("wheel") &&
              subject.local &&
              subject.active) {
            var prog = action.lookup("program");
            if (prog == "${scripts.eacBoot}/bin/eac-boot" || prog == "/run/current-system/sw/bin/eac-boot") {
              return polkit.Result.YES;
            }
          }
        });
      '';

      systemd.tmpfiles.rules = [
        "d /var/lib/easyanticheat_eos 0755 root root -"
        "d /var/lib/easyanticheat_eos/authorizedusers 0755 root root -"
        "f /var/lib/easyanticheat_eos/authorizedusers/1000 0644 root root -"
      ];

      systemd.sockets.easyanticheat_eos = {
        description = "Easy Anti-Cheat (Epic Online Services) - starts the anti-cheat service when a protected game launches";
        documentation = [ "https://easy.ac" ];
        wantedBy = [ "sockets.target" ];
        unitConfig.ConditionKernelCommandLine = "lockdown=integrity";
        socketConfig.ListenSequentialPacket = "@easyanticheat_eos";
      };

      systemd.services.easyanticheat_eos = {
        description = "Easy Anti-Cheat (Epic Online Services)";
        documentation = [ "https://easy.ac" ];
        requires = [ "easyanticheat_eos.socket" ];
        unitConfig = {
          StartLimitIntervalSec = 10;
          StartLimitBurst = 20;
        };
        serviceConfig = {
          ExecStart = "${pkgs.eacService}/bin/easyanticheat_eos";
          Type = "notify";
          NotifyAccess = "main";
          NonBlocking = true;
          TimeoutStartSec = 10;
          Environment = "EAC_MODE_SERVICE=1";
        };
      };
    })

    # ESP artifact sync and UEFI boot entry registration (runs only on the parent host)
    (lib.mkIf (cfg.enable && !cfg.isChild) {
      system.build = {
        eacToplevel = eacConfig.system.build.toplevel;
        eacInitrd = eacConfig.system.build.initialRamdisk;
      };

      system.activationScripts.cachyosEac = {
        deps = [ "specialfs" ];
        text = ''
          # Keep EAC toplevel closure referenced by Orion's system activation:
          # ${eacConfig.system.build.toplevel}
          (
            export PATH="${activationPath}:$PATH"

            install -Dm644 "${eacCaDer}" "${eacCustomDbDer}"

            if mountpoint -q "${esp}"; then
              mkdir -p "${eacLoaderDir}" "${esp}/loader/entries"

              sync_file() {
                local src="$1" dst="$2"
                if [ ! -f "$dst" ] || ! cmp -s "$src" "$dst"; then
                  install -m644 "$src" "$dst"
                fi
              }

              sync_file "${cachyos.systemd-boot-cachyos-signed}/systemd-bootx64.efi" "${eacLoaderDir}/systemd-bootx64.efi"
              sync_file "${cachyos.linux-cachyos-eac}/bzImage" "${eacLoaderDir}/vmlinuz"
              sync_file "${eacConfig.system.build.initialRamdisk}/${eacConfig.system.boot.loader.initrdFile}" "${eacLoaderDir}/initrd"

              tmp_entry="${eacEntryFile}.tmp"
              printf 'title   CachyOS (EAC)\nlinux   /EFI/cachyos-eac/vmlinuz\ninitrd  /EFI/cachyos-eac/initrd\noptions init=%s %s\n' \
                "${eacConfig.system.build.toplevel}/init" \
                "${lib.concatStringsSep " " eacConfig.boot.kernelParams}" \
                > "$tmp_entry"
              if [ ! -f "${eacEntryFile}" ] || ! cmp -s "$tmp_entry" "${eacEntryFile}"; then
                mv -f "$tmp_entry" "${eacEntryFile}"
              else
                rm -f "$tmp_entry"
              fi

              ${lib.optionalString config.boot.loader.efi.canTouchEfiVariables ''
                if [ -d /sys/firmware/efi/efivars ]; then
                  ${scripts.findEacBootNum}
                  ${scripts.ensureInBootOrder}
                  if [ -z "$(eac_bootnum)" ]; then
                    dev=$(findmnt -no SOURCE --target "${esp}" 2>/dev/null || true)
                    if [ -n "$dev" ]; then
                      pkname=$(lsblk -no PKNAME "$dev" 2>/dev/null | head -n1 || true)
                      part=$(cat "/sys/class/block/$(basename "$dev")/partition" 2>/dev/null || true)
                      if [ -n "$pkname" ] && [ -n "$part" ]; then
                        efibootmgr --quiet --create-only \
                          --disk "/dev/$pkname" --part "$part" \
                          --label "${eacLabel}" --loader '\EFI\cachyos-eac\systemd-bootx64.efi' \
                          || echo "cachyos-eac: warning: failed to register UEFI boot entry" >&2
                      fi
                    fi
                  fi
                  ensure_in_bootorder "$(eac_bootnum)"
                fi
              ''}
            else
              echo "cachyos-eac: ${esp} is not mounted, skipping ESP install" >&2
            fi
          )
        '';
      };
    })
  ];
}
