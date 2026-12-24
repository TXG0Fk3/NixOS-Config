{
  config,
  lib,
  pkgs,
  ...
}:

let
  jsonFormat = pkgs.formats.json { };
  keyColor = "white";

  excludedFsTypes = [
    "vfat"
    "tmpfs"
    "devtmpfs"
    "proc"
    "sysfs"
    "efivarfs"
    "squashfs"
    "overlay"
    "swap"
  ];

  diskMounts = lib.sort (
    a: b: if a == "/" then true else if b == "/" then false else a < b
  ) (
    builtins.attrNames (
      lib.filterAttrs (
        mount: fs: mount != "/boot" && !(builtins.elem (fs.fsType or "") excludedFsTypes)
      ) config.fileSystems
    )
  );

  padRight =
    width: s:
    let
      len = builtins.stringLength s;
      pad = if len < width then lib.concatStrings (builtins.genList (_: " ") (width - len)) else "";
    in
    s + pad;

  extraMounts = builtins.filter (m: m != "/") diskMounts;
  maxExtraLen = lib.foldl' (acc: m: lib.max acc (builtins.stringLength m)) 1 extraMounts;
  extraCount = builtins.length extraMounts;

  # Center NixOS2 logo (17 lines) against the info block height dynamically per host
  infoLines = 20 + extraCount;
  logoHeight = 17;
  logoPaddingTop = lib.max 0 ((infoLines - logoHeight) / 2);

  diskModules =
    (lib.optional (builtins.elem "/" diskMounts) {
      type = "disk";
      key = "󰋊 DSK";
      folders = "/";
    })
    ++ lib.imap0 (
      idx: mount:
      let
        branch = if idx == extraCount - 1 then "└── " else "├── ";
      in
      {
        type = "disk";
        key = "${branch}${padRight maxExtraLen mount}";
        folders = mount;
      }
    ) extraMounts;

  display = {
    separator = "  ";
    color = {
      keys = keyColor;
      title = keyColor;
      output = keyColor;
      separator = keyColor;
    };
  };

  minimal = {
    "$schema" = "https://github.com/fastfetch-cli/fastfetch/raw/dev/doc/json_schema.json";

    logo = {
      source = "nixos_old_small";
      color = {
        "1" = "white";
        "2" = "white";
      };
    };

    inherit display;

    modules = [
      "title"
      {
        type = "os";
        key = " OS ";
      }
      {
        type = "kernel";
        key = " KNL";
      }
      {
        type = "wm";
        key = " WM ";
      }
      {
        type = "packages";
        key = "󰏖 PKG";
      }
      {
        type = "uptime";
        format = "{?days}{days}d {?}{hours}h {minutes}m";
        key = " UP ";
      }
      {
        type = "memory";
        key = " MEM";
      }
      "break"
    ];
  };

  default = {
    "$schema" = "https://github.com/fastfetch-cli/fastfetch/raw/dev/doc/json_schema.json";

    logo = {
      source = "NixOS2";
      padding = {
        top = logoPaddingTop;
      };
      color = {
        "1" = "white";
        "2" = "white";
      };
    };

    inherit display;

    modules = [
      {
        type = "command";
        key = " ";
        text = "printf '%s@%s  %s' \"$USER\" \"$(hostname)\" \"$(date '+%d/%m/%Y %H:%M')\"";
      }
      {
        type = "custom";
        format = "───────────────────────────────";
      }
      {
        type = "os";
        key = " OS ";
      }
      {
        type = "host";
        key = "󰌢 HST";
      }
      {
        type = "kernel";
        key = " KNL";
      }
      {
        type = "uptime";
        format = "{?days}{days}d {?}{hours}h {minutes}m";
        key = " UP ";
      }
      {
        type = "command";
        key = "󰃭 INS";
        # /etc/machine-id mtime works even on f2fs where filesystem birth time is absent
        text = "d=$(date -r /etc/machine-id '+%d/%m/%Y'); days=$(( ($(date +%s) - $(stat -c %Y /etc/machine-id)) / 86400 )); printf '%s (%sd)' \"$d\" \"$days\"";
      }
      {
        type = "packages";
        key = "󰏖 PKG";
      }
      {
        type = "shell";
        key = " SHL";
      }
      {
        type = "wm";
        key = " WM ";
      }
      {
        type = "terminal";
        key = " TRM";
      }
      {
        type = "display";
        key = "󰍹 DSP";
        compactType = "original";
      }
      "break"
      {
        type = "cpu";
        key = " CPU";
      }
      {
        type = "gpu";
        key = "󰢮 GPU";
      }
      {
        type = "memory";
        key = " MEM";
      }
      {
        type = "swap";
        key = "󰓡 SWP";
      }
    ]
    ++ diskModules
    ++ [
      {
        type = "localip";
        key = "󰩟 IP ";
        showIpv4 = true;
        compact = true;
      }
      "break"
      {
        type = "colors";
        symbol = "square";
      }
    ];
  };
in
{
  environment.systemPackages = [ pkgs.fastfetch ];

  environment.etc = {
    "fastfetch/config.jsonc".source = jsonFormat.generate "fastfetch-config.jsonc" default;
    "fastfetch/minimal.jsonc".source = jsonFormat.generate "fastfetch-minimal.jsonc" minimal;
  };
}
