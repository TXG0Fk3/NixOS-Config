{
  stdenv,
  autoPatchelfHook,
  systemdLibs,
  src,
}:

stdenv.mkDerivation {
  pname = "easyanticheat-eos-service";
  version = src.lastModifiedDate or "unstable";
  inherit src;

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
}
