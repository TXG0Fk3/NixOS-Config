{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  gtk3,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "hatter-icon-theme";
  version = "4.2";

  src = fetchFromGitHub {
    owner = "Mibea";
    repo = "Hatter";
    rev = "V4.2";
    hash = "sha256-YNuvLImn5MeDz9CH/0qn9xrlAkmXxJPY0ziDKyaXRYA=";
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
