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
      eacService = self.callPackage (system-modules + "/packages/eacService.nix") {
        src = inputs.eac-service;
      };
      mesaRigel = self.callPackage (system-modules + "/packages/mesa/mesaRigel.nix") { };
      dmemcg-booster = self.callPackage (system-modules + "/packages/dmemcg-booster.nix") { };
    })
  ];
}
