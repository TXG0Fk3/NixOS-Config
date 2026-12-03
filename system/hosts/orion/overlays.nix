{
  inputs,
  system-modules,
  ...
}:

{
  nixpkgs.overlays = [
    inputs.nix-cachyos-kernel.overlays.pinned
    (self: _: {
      linuxPackages_betelgeuse = self.linuxPackagesFor (
        import (system-modules + "/packages/kernel/linuxBetelgeuse.nix") {
          inherit (self) lib cachyosKernels;
        }
      );
      cachyosEac = self.callPackage (system-modules + "/packages/kernel/linuxCachyosEac.nix") { };
      linuxPackages_cachyos_eac = self.linuxPackagesFor self.cachyosEac.kernel;
      mesaRigel = self.callPackage (system-modules + "/packages/mesa/mesaRigel.nix") { };
      dmemcg-booster = self.callPackage (system-modules + "/packages/dmemcg-booster.nix") { };
    })
  ];
}
