{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  zstd,
  kmod,
  writeText,
  autoPatchelfHook,
  systemdLibs,
}:

let
  cachyRepo = "https://cdn77.cachyos.org/repo/x86_64/cachyos";
  cachyV3Repo = "https://cdn77.cachyos.org/repo/x86_64_v3/cachyos-v3";
  kernelVersion = "7.3.7";
  kernelPkgrel = "2";
  modDirVersion = "${kernelVersion}-${kernelPkgrel}-cachyos-eac";

  versions = {
    signingKey = "1-2";
    systemdBoot = "262.2_1-1";
    kernel = kernelVersion;
    eacService = "0.1.7";
  };

  sources = {
    signingKey = fetchurl {
      url = "${cachyRepo}/cachyos-eac-signing-key-${versions.signingKey}-any.pkg.tar.zst";
      sha256 = "aa7af8efed0ac20818a0fc423221507242376abab3249bac41524ddf3b4bc48d";
    };

    systemdBootSigned = fetchurl {
      url = "${cachyRepo}/systemd-boot-cachyos-signed-${versions.systemdBoot}-x86_64.pkg.tar.zst";
      sha256 = "5553a8bf9a99c9d92414414e9914fb035608aebf009c379af0d367257aadfca6";
    };

    kernel = fetchurl {
      url = "${cachyV3Repo}/linux-cachyos-eac-${kernelVersion}-${kernelPkgrel}-x86_64.pkg.tar.zst";
      sha256 = "555d34b9f313f2c117ec6ea5af394ad359c444712b552d2510d373d604ad767d";
    };

    eacService = fetchurl {
      url = "https://modules-cdn.eac-prod.on.epicgames.com/service/linux_x64/easyanticheat_eos_setup";
      hash = "sha256-98oWSxibiBl+2KcEG65UMQ9R2FntJoU8g3A+G+jUWAw=";
    };
  };

  # Pre-signed CachyOS artifacts (keep PE Authenticode signatures untouched)

  signingKey = stdenvNoCC.mkDerivation {
    pname = "cachyos-eac-signing-key";
    version = versions.signingKey;
    src = sources.signingKey;
    nativeBuildInputs = [ zstd ];
    dontUnpack = true;
    dontFixup = true;

    installPhase = ''
      mkdir -p "$out/share/cachyos-eac"
      tar --zstd -xf "$src" -C "$out/share/cachyos-eac" --strip-components=3 \
        usr/share/cachyos-eac/cachyos-eac-ca.crt \
        usr/share/cachyos-eac/cachyos-eac-ca.der
    '';
  };

  systemdBootSigned = stdenvNoCC.mkDerivation {
    pname = "systemd-boot-cachyos-signed";
    version = versions.systemdBoot;
    src = sources.systemdBootSigned;
    nativeBuildInputs = [ zstd ];
    dontUnpack = true;
    dontFixup = true;
    dontStrip = true;
    dontPatchELF = true;

    installPhase = ''
      mkdir -p "$out"
      tar --zstd -xf "$src" -C "$out" --strip-components=5 \
        usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed
    '';
  };

  # Minimal kconfig exposed for NixOS modules (sysctl.nix, initrd.nix)
  kernelConfigfile = writeText "linux-cachyos-eac-${versions.kernel}.config" ''
    CONFIG_MODULES=y
    CONFIG_SWAP=y
    CONFIG_CGROUP_DMEM=y
    CONFIG_ARCH_MMAP_RND_BITS_MAX=32
    CONFIG_ARCH_MMAP_RND_COMPAT_BITS_MAX=16
  '';

  mkKernel = lib.makeOverridable (
    {
      features ? { },
      ...
    }:
    stdenvNoCC.mkDerivation {
      pname = "linux-cachyos-eac";
      version = versions.kernel;
      src = sources.kernel;
      nativeBuildInputs = [
        zstd
        kmod
      ];
      dontUnpack = true;
      dontFixup = true;
      dontStrip = true;
      dontPatchELF = true;

      installPhase = ''
        mkdir -p "$out/lib"
        tar --zstd -xf "$src" -C "$out/lib" --strip-components=2 usr/lib/modules
        cp --preserve=mode "$out/lib/modules/${modDirVersion}/vmlinuz" "$out/bzImage"
        depmod -b "$out" "${modDirVersion}"
      '';

      passthru = {
        inherit modDirVersion stdenv;
        configfile = kernelConfigfile;
        target = "bzImage";
        buildDTBs = false;
        features = {
          ia32Emulation = true;
          efiBootStub = true;
        }
        // features;
        kernelOlder = lib.versionOlder versions.kernel;
        kernelAtLeast = lib.versionAtLeast versions.kernel;
        commonStructuredConfig = { };
        config = {
          isSet = _: true;
          getValue = _: "y";
          isYes = _: true;
          isNo = _: false;
          isModule = _: false;
          isEnabled = _: true;
          isDisabled = _: false;
        };
      };

      meta = {
        description = "Pre-built CachyOS Easy Anti-Cheat (Linux v2) signed kernel";
        platforms = [ "x86_64-linux" ];
      };
    }
  );

  # Epic Games EAC Linux v2 on-demand systemd service

  eacService = stdenv.mkDerivation {
    pname = "easyanticheat-eos-service";
    version = versions.eacService;
    src = sources.eacService;
    nativeBuildInputs = [ autoPatchelfHook ];
    buildInputs = [
      systemdLibs
      stdenv.cc.cc.lib
    ];
    dontUnpack = true;
    dontStrip = true;

    installPhase = ''
      install -Dm755 "$src" "$out/bin/easyanticheat_eos"
    '';

    meta = {
      description = "Easy Anti-Cheat (EOS) Linux v2 on-demand systemd helper service";
      platforms = [ "x86_64-linux" ];
    };
  };
in
{
  inherit
    signingKey
    systemdBootSigned
    eacService
    modDirVersion
    ;
  kernel = mkKernel { };
}
