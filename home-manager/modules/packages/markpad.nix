{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  dpkg,
  wrapGAppsHook3,
  cairo,
  fontconfig,
  gdk-pixbuf,
  glib,
  glib-networking,
  gtk3,
  libsoup_3,
  webkitgtk_4_1,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "markpad";
  version = "2.9.4";

  src = fetchurl {
    url = "https://github.com/sftwrdotdev/Markpad/releases/download/v${finalAttrs.version}/Markpad_${finalAttrs.version}_amd64.deb";
    hash = "sha256-bsEnbeHD0dgwwTsJdkSjrMsVfUhz/KuHrx31wb3F0D4=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    wrapGAppsHook3
  ];

  buildInputs = [
    cairo
    fontconfig
    gdk-pixbuf
    glib
    glib-networking
    gtk3
    libsoup_3
    stdenv.cc.cc.lib
    webkitgtk_4_1
  ];

  dontConfigure = true;
  dontBuild = true;

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb -x "$src" .
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/share"
    cp -r usr/bin/. "$out/bin/"
    cp -r usr/share/. "$out/share/"
    ln -s Markpad "$out/bin/markpad"

    # Pass file paths when launched from file managers (upstream omits %f)
    substituteInPlace "$out/share/applications/Markpad.desktop" \
      --replace-fail "Exec=Markpad" "Exec=Markpad %f"

    runHook postInstall
  '';

  meta = {
    description = "Light as Notepad, elegant as Markdown";
    homepage = "https://github.com/sftwrdotdev/Markpad";
    license = lib.licenses.bsd3;
    mainProgram = "Markpad";
    platforms = [ "x86_64-linux" ];
  };
})
