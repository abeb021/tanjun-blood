{
  description = "Tanjun Blood — Tanjun desktop configuration for the bloodshell engine";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # PR #5 (niri workspace index + output control) and PR #6 (custom PAM lock
    # directory) are merged on this integration branch while they wait upstream.
    # Switch to github:NachoOsella/bloodshell after both PRs merge.
    bloodshell.url = "github:abeb021/bloodshell/tanjun";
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
          tanjun-blood = pkgs.callPackage ./nix/package.nix { inherit engine; };
        in
        {
          inherit tanjun-blood;
          tanjun-seal-font = pkgs.callPackage ./nix/font.nix { };
          default = tanjun-blood;
        };
    in
    {
      packages = forAllSystems mkPackages;

      homeManagerModules.default = import ./nix/home-manager.nix {
        inherit self;
        bloodshell = bloodshell.packages;
      };
      homeManagerModules.tanjun-blood = self.homeManagerModules.default;

      nixosModules.default = import ./nix/nixos.nix {
        inherit self;
        bloodshell = bloodshell.packages;
      };
      nixosModules.tanjun-blood = self.nixosModules.default;

      formatter = forAllSystems (system: (pkgsFor system).nixfmt-rfc-style);
    };
}
