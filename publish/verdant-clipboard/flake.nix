{
  description = "A persistent Wayland clipboard manager with a Quickshell UI";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      daemonFor = pkgs: pkgs.writeShellApplication {
        name = "verdant-clipboard";
        runtimeInputs = [ pkgs.python3 pkgs.wl-clipboard pkgs.imagemagick ];
        text = ''
          exec python3 ${./backend/verdant_clipboard.py} daemon "$@"
        '';
      };

      ctlFor = pkgs: pkgs.writeShellApplication {
        name = "verdant-clipboard-ctl";
        runtimeInputs = [ pkgs.python3 ];
        text = ''
          exec python3 ${./backend/verdant_clipboard.py} ctl "$@"
        '';
      };
    in
    {
      packages = forAll (pkgs: rec {
        default = ui;
        ui = pkgs.writeShellApplication {
          name = "verdant-clipboard-ui";
          runtimeInputs = [ pkgs.quickshell pkgs.coreutils pkgs.wtype ];
          text = ''
            export VERDANT_CLIPBOARD_CTL="${ctl}/bin/verdant-clipboard-ctl"
            export VERDANT_CLIPBOARD_CATALOG_DIR="${self}/clipboard/catalogs"
            export VERDANT_PASTE_TOOL="${pkgs.wtype}/bin/wtype"
            exec ${pkgs.quickshell}/bin/qs -p ${self} "$@"
          '';
        };
        clipboard-daemon = daemonFor pkgs;
        clipboard-ctl = ctlFor pkgs;
        ctl = ctlFor pkgs;
      });

      devShells = forAll (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.quickshell
            pkgs.coreutils
            pkgs.python3
            pkgs.wl-clipboard
            pkgs.wtype
            pkgs.imagemagick
            pkgs.qt6.qtdeclarative
          ];
        };
      });

      homeManagerModules.default = { config, lib, pkgs, ... }:
        let
          cfg = config.services.verdant-clipboard;
        in
        {
          options.services.verdant-clipboard.enable =
            lib.mkEnableOption "the Verdant Clipboard daemon";

          config = lib.mkIf cfg.enable {
            home.packages = [ self.packages.${pkgs.system}.clipboard-ctl pkgs.wtype ];

            systemd.user.services.verdant-clipboard = {
              Unit = {
                Description = "Verdant Clipboard — persistent Wayland clipboard history";
                PartOf = [ "graphical-session.target" ];
              };
              Service = {
                Type = "simple";
                ExecStart = "${self.packages.${pkgs.system}.clipboard-daemon}/bin/verdant-clipboard";
                Restart = "on-failure";
                RestartSec = 2;
              };
              Install.WantedBy = [ "graphical-session.target" ];
            };
          };
        };
    };
}
