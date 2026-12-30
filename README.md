<div align="center">
  <h1>
    TXG0Fk3's <img src="https://i.imgur.com/1uhQUhh.png" alt="NixOS" width="50"/> Configuration
  </h1>

[![FORGEJO](https://img.shields.io/badge/HOST-FORGEJO-00feff?style=for-the-badge&labelColor=000000&logo=forgejo&logoColor=ffffff)](https://fgj.txgfk.xyz/TXG0Fk3/NixOS-Config)
[![LAST COMMIT](https://img.shields.io/github/last-commit/TXG0Fk3/NixOS-Config?label=MIRROR&style=for-the-badge&labelColor=000000&color=ffffff)](https://github.com/TXG0Fk3/NixOS-Config)
[![STARS](https://img.shields.io/github/stars/TXG0Fk3/NixOS-Config?label=STARS&style=for-the-badge&labelColor=000000&color=595959)](https://github.com/TXG0Fk3/NixOS-Config/stargazers)

</div>

---

<div align="center">

## OVERVIEW

Personal NixOS flake configuration built for a fast, reproducible, low-noise environment across desktop, homelab, VM, and WSL hosts.

</div>

---

<div align="center">

## HOSTS

| HOST | ROLE | RUNTIME | PATH |
| :--- | :--- | :--- | :--- |
| **ORION** | Primary workstation & gaming | Hyprland / UWSM / Betelgeuse + CachyOS EAC | [system/hosts/orion/](system/hosts/orion/) |
| **HYDRA** | Homelab server | Headless / Podman / Caddy / Cloudflared | [system/hosts/hydra/](system/hosts/hydra/) |
| **PHOENIX** | Disposable virtual machine | VM profile | [system/hosts/phoenix/](system/hosts/phoenix/) |
| **SYMBIOTE** | NixOS on WSL | Windows Subsystem for Linux | [system/hosts/symbiote/](system/hosts/symbiote/) |

</div>

---

<div align="center">

## STRUCTURE

</div>

```text
NixOS-Config/
├── flake.nix              Flake inputs, outputs, and host definitions
├── colors.nix             Theme color tokens
├── checks.nix             Flake checks
├── statix.toml            Linter configuration
├── .sops.yaml             SOPS age creation rules
├── secrets/               Encrypted YAML secrets (common, hydra, orion)
├── home-manager/
│   ├── modules/           Shared user modules (hypr, cli, helix, librewolf, ...)
│   └── users/txg0fk3/     Per-host user configs (common, orion, phoenix)
├── system/
│   ├── modules/           Shared system modules (containers, gaming, ui, zsh)
│   └── hosts/             Host configs (orion, hydra, phoenix, symbiote)
└── assets/screenshots/    Desktop captures
```

---

<div align="center">

## SCREENSHOT

| ORION | HYPRLAND | MONOSQUARE |
| :---: | :---: | :---: |

<img src="assets/screenshots/orion.png" alt="Orion desktop running Hyprland" width="840"/>

</div>
