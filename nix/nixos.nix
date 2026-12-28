{ self, bloodshell }:
{
  config,
  lib,
  pkgs,
  options,
  ...
}:

let
  cfg = config.programs.tanjun-blood;
  system = pkgs.stdenv.hostPlatform.system;
in
{
  options.programs.tanjun-blood = {
    enable = lib.mkEnableOption "system packages commonly used with Tanjun Blood";

    compositor = lib.mkOption {
      type = lib.types.enum [
        "hyprland"
        "niri"
      ];
      default = "hyprland";
      description = "Compositor to enable system-side defaults for.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        environment.systemPackages = [
          self.packages.${system}.default
          bloodshell.${system}.default
          self.packages.${system}.tanjun-seal-font
          pkgs.matugen
          pkgs.python3
          pkgs.libnotify
          pkgs.cliphist
          pkgs.wl-clipboard
          pkgs.brightnessctl
          pkgs.playerctl
          pkgs.libqalculate
        ]
        ++ lib.optionals (cfg.compositor == "hyprland") [
          pkgs.hyprsunset
          pkgs.hyprpaper
          pkgs.hyprshot
        ]
        ++ lib.optionals (cfg.compositor == "niri") [
          pkgs.wl-gammarelay-rs
          pkgs.swaybg
          pkgs.xwayland-satellite
        ];

        xdg.portal = {
          enable = lib.mkDefault true;
          extraPortals = lib.mkDefault (
            [ pkgs.xdg-desktop-portal-gtk ]
            ++ lib.optionals (cfg.compositor == "hyprland") [ pkgs.xdg-desktop-portal-hyprland ]
          );
        };

        security.rtkit.enable = lib.mkDefault true;
        services.power-profiles-daemon.enable = lib.mkDefault true;
        services.upower.enable = lib.mkDefault true;
      }

      # `programs.niri` is not available on every nixpkgs revision.
      (lib.optionalAttrs (options.programs ? niri) {
        programs.niri.enable = lib.mkDefault (cfg.compositor == "niri");
      })

      {
        programs.hyprland.enable = lib.mkDefault (cfg.compositor == "hyprland");
      }
    ]
  );
}
