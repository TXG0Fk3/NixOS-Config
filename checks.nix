{ pkgs }:

let
  inherit (pkgs.lib) fileset;

  nixFiles = fileset.difference (fileset.fileFilter (file: file.hasExt "nix") ./.) (
    fileset.fileFilter (file: file.name == "hardware.nix") ./.
  );

  nixSrc = fileset.toSource {
    root = ./.;
    fileset = nixFiles;
  };

  statixSrc = fileset.toSource {
    root = ./.;
    fileset = fileset.unions [
      nixFiles
      (fileset.maybeMissing ./statix.toml)
    ];
  };

  luaSrc = fileset.toSource {
    root = ./.;
    fileset = fileset.fileFilter (file: file.hasExt "lua") ./.;
  };

  pySrc = fileset.toSource {
    root = ./.;
    fileset = fileset.fileFilter (file: file.hasExt "py") ./.;
  };

  lyAnimLua =
    (import ./system/modules/ui/ly.nix {
      inherit pkgs;
      inherit (pkgs) lib;
      colors = import ./colors.nix;
    }).services.displayManager.ly.settings.lua_animation_file;
in
{
  format-check =
    pkgs.runCommand "format-check"
      {
        nativeBuildInputs = [ pkgs.nixfmt ];
        src = nixSrc;
      }
      ''
        find "$src" -type f -name '*.nix' -exec nixfmt --check {} +
        touch "$out"
      '';

  statix =
    pkgs.runCommand "statix-check"
      {
        nativeBuildInputs = [ pkgs.statix ];
        src = statixSrc;
      }
      ''
        statix check --config "$src" "$src"
        touch "$out"
      '';

  deadnix =
    pkgs.runCommand "deadnix-check"
      {
        nativeBuildInputs = [ pkgs.deadnix ];
        src = nixSrc;
      }
      ''
        deadnix --fail "$src"
        touch "$out"
      '';

  lua-check =
    pkgs.runCommand "lua-check"
      {
        nativeBuildInputs = [ pkgs.lua ];
        src = luaSrc;
      }
      ''
        while IFS= read -r -d "" file; do
          luac -p "$file"
        done < <(find "$src" -type f -name '*.lua' -print0)
        touch "$out"
      '';

  ly-lua-check =
    pkgs.runCommand "ly-lua-check"
      {
        nativeBuildInputs = [ pkgs.luajit ];
      }
      ''
        luajit -bl "${lyAnimLua}" /dev/null
        touch "$out"
      '';

  python-check =
    pkgs.runCommand "python-check"
      {
        nativeBuildInputs = [ pkgs.python3 ];
        src = pySrc;
      }
      ''
        export PYTHONPYCACHEPREFIX="$TMPDIR/pycache"
        while IFS= read -r -d "" file; do
          python3 -m py_compile "$file"
        done < <(find "$src" -type f -name '*.py' -print0)
        touch "$out"
      '';
}
