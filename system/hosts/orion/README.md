# Easy Anti-Cheat (Linux v2) Setup

Orion keeps the regular **Lanzaboote + `linuxBetelgeuse`** boot chain untouched and provisions an isolated, dual-boot **CachyOS EAC** UEFI entry (`CachyOS EAC`) alongside Epic's on-demand `easyanticheat_eos` systemd service.

## Firmware Prerequisites

Make sure these UEFI/BIOS settings are enabled before setup:

- **UEFI boot** with **Secure Boot** enabled (using `sbctl` / Lanzaboote keys)
- **TPM 2.0** active with the **SHA-256 PCR bank**
- **IOMMU** enabled (`SVM Mode` + `AMD-Vi` on Ryzen)

## One-Time Setup

1. **Rebuild NixOS** to stage `/boot/EFI/cachyos-eac/`, generate `/boot/loader/entries/cachyos-eac.conf`, register the `CachyOS EAC` UEFI boot entry at the end of `BootOrder`, configure `easyanticheat_eos.socket`, and install `epic-games-launcher`:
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
- **Launcher & GameMode:** `epic-games-launcher` from `nixpkgs` runs in Steam's FHS runtime environment with `LD_PRELOAD=libgamemodeauto.so.0` and `MANGOHUD=1` enabled. `EpicGamesLauncher` is blacklisted in GameMode so only launched games activate `gamemoded`.

## File Layout

- [eac/default.nix](eac/default.nix): Isolated child NixOS system (`extendModules`), ESP activation sync, Polkit rule, and `easyanticheat_eos` socket/service
- [eac/scripts.nix](eac/scripts.nix): `eac-boot`, `eac-enroll`, and `eac-status` CLI helpers
- [overlays.nix](overlays.nix): Exposes `cachyosEac` (from `github:TXG0Fk3/nix-cachyos-eac`) and `linuxPackages_betelgeuse`
- [`TXG0Fk3/nix-cachyos-eac`](https://github.com/TXG0Fk3/nix-cachyos-eac): Pre-signed `cachyos-v3` EAC kernel, `systemd-boot-cachyos-signed`, `cachyos-eac-signing-key`, `easyanticheat_eos` service, and `services.easyanticheat-eos` NixOS module
