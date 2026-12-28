{
  description = "Tanjun Desktop — the Tanjun desktop configuration for the bloodshell engine";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Upstream v0.1.5 has a stale libraries hash for Blood 0.0.25; use the
    # one-commit fork branch until NachoOsella/bloodshell#15 merges.
    bloodshell.url = "github:abeb021/bloodshell/nix-libraries-hash";
    bloodshell.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      bloodshell,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: nixpkgs.legacyPackages.${system};

      mkPackages =
        system:
        let
          pkgs = pkgsFor system;
          engine = bloodshell.packages.${system}.default;
          tanjun-desktop = pkgs.callPackage ./nix/package.nix { inherit engine; };
        in
        {
          inherit tanjun-desktop;
          tanjun-seal-font = pkgs.callPackage ./nix/font.nix { };
          default = tanjun-desktop;
        };
    in
    {
      packages = forAllSystems mkPackages;

      homeManagerModules.default = import ./nix/home-manager.nix {
        inherit self;
        bloodshell = bloodshell.packages;
      };
      homeManagerModules.tanjun-desktop = self.homeManagerModules.default;

      nixosModules.default = import ./nix/nixos.nix {
        inherit self;
        bloodshell = bloodshell.packages;
      };
      nixosModules.tanjun-desktop = self.nixosModules.default;

      formatter = forAllSystems (system: (pkgsFor system).nixfmt-rfc-style);
    };
}
