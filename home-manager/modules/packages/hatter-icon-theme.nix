{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  gtk3,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "hatter-icon-theme";
  version = "4.3";

  src = fetchFromGitHub {
    owner = "Mibea";
    repo = "Hatter";
    tag = "V${finalAttrs.version}";
    hash = "sha256-bUGTMS2sblW91oEKOKmXBrgAvRlMF/IIK5F8sN3Kl0I=";
  };

  nativeBuildInputs = [ gtk3 ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/share/icons"
    bash ./build.sh --dest "$out/share/icons" --version "${finalAttrs.version}" Hatter colours
    find "$out/share/icons" -xtype l -delete

    runHook postInstall
  '';

  meta = {
    description = "Icon theme/desktop theme with the right balance between unity and diversity.";
    homepage = "https://github.com/Mibea/Hatter";
    license = [ lib.licenses.gpl3Only ];
    platforms = lib.platforms.linux;
  };
})
