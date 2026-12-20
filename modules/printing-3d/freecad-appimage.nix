# FreeCAD from upstream's AppImage, until nixpkgs carries the release
# (NixOS/nixpkgs#597281, 1.1.4 -> 26.3). The AppImage brings its own Qt6
# (Wayland plugin included) and libraries; wrapType2 runs it in an FHS
# environment. To update: bump version, take the hash from the release's asset
# digest (or `nix store prefetch-file <url>`). Drop this file once nixpkgs has
# the version and point the module back at pkgs.freecad-wayland.
{
  appimageTools,
  fetchurl,
}:

let
  pname = "freecad";
  version = "26.3";

  src = fetchurl {
    url = "https://github.com/FreeCAD/FreeCAD/releases/download/${version}/FreeCAD_${version}-Linux-x86_64.AppImage";
    hash = "sha256-4gKAkbHkFoznX2L0nppmlJMveGWRGnEu/tE2julsObI=";
  };

  contents = appimageTools.extractType2 { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraInstallCommands = ''
    install -Dm444 ${contents}/org.freecad.FreeCAD.desktop -t $out/share/applications
    substituteInPlace $out/share/applications/org.freecad.FreeCAD.desktop \
      --replace-fail 'Exec=AppRun - ' 'Exec=freecad '
    cp -r ${contents}/usr/share/icons $out/share/icons
    install -Dm444 ${contents}/usr/share/mime/packages/org.freecad.FreeCAD.xml -t $out/share/mime/packages
  '';

  meta = {
    description = "Parametric 3D CAD modeler (upstream AppImage)";
    homepage = "https://www.freecad.org";
    mainProgram = "freecad";
    platforms = [ "x86_64-linux" ];
  };
}
