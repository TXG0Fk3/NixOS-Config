# Easy Anti-Cheat (Linux v2) Setup

Orion keeps the regular **Lanzaboote + `linuxBetelgeuse`** boot chain untouched and provisions an isolated, dual-boot **CachyOS EAC** UEFI entry (`CachyOS (EAC)`) alongside Epic's on-demand `easyanticheat_eos` systemd service.

## Firmware Prerequisites

Make sure these UEFI/BIOS settings are enabled before setup:

- **UEFI boot** with **Secure Boot** enabled (using `sbctl` / Lanzaboote keys)
- **TPM 2.0** active with the **SHA-256 PCR bank**
- **IOMMU** enabled (`SVM Mode` + `AMD-Vi` on Ryzen)

## One-Time Setup

1. **Rebuild NixOS** to stage `/boot/EFI/cachyos-eac/`, generate `/boot/loader/entries/cachyos-eac.conf`, register the `CachyOS EAC` UEFI boot entry at the end of `BootOrder`, configure `easyanticheat_eos.socket`, and install the `com.epicgames.launcher` Flatpak + overrides:
   ```bash
   nr
   ```
2. **Enroll the CachyOS EAC CA** into the UEFI Secure Boot `db` database:
   > **Note:** If you dual-boot Windows with **BitLocker**, keep your BitLocker recovery key handy before modifying Secure Boot `db`.
   ```bash
   sudo eac-enroll
   ```
   Confirm `CachyOS EAC CA` appears under `DB:` in:
   ```bash
   sbctl list-enrolled-keys
   ```

## Usage & Verification

- **Reboot into EAC mode:** Press **`Super + M`** → **`Reboot (EAC)`** in Rofi (or run `sudo eac-boot`).
  This sets a one-shot UEFI `BootNext` (`CachyOS EAC`) and a 1-second `systemd-boot` oneshot timeout on `cachyos-eac.conf` so it boots hands-free. The next regular reboot returns automatically to Lanzaboote.
- **Verify inside the EAC session:**
  ```bash
  sudo eac-status
  systemctl status easyanticheat_eos.socket
  ```
- **Launcher & GameMode:** `com.epicgames.launcher` is declared via `nix-flatpak` with direct filesystem access to `~/.epic` and `~/Games` (avoiding Flatpak document-portal `getcwd()` Proton issues) plus `com.feralinteractive.GameMode` and `LD_PRELOAD=libgamemodeauto.so.0` enabled. Close the launcher from the tray after gaming so `gamemoded` deactivates.

## File Layout

- [eac/default.nix](eac/default.nix) — Isolated child NixOS system (`extendModules`), ESP activation sync, Polkit rule, and `easyanticheat_eos` socket/service
- [eac/scripts.nix](eac/scripts.nix) — `eac-boot`, `eac-enroll`, and `eac-status` CLI helpers
- [overlays.nix](overlays.nix) — Exposes `cachyosEac` and `linuxPackages_cachyos_eac`
- [linuxCachyosEac.nix](../../modules/packages/kernel/linuxCachyosEac.nix) — Pre-signed `linux-cachyos-eac`, `systemd-boot-cachyos-signed`, `cachyos-eac-signing-key`, and patched `easyanticheat_eos` service binary
