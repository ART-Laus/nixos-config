{
  description = "A Quickshell application manager and process monitor for Hyprland";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      processMonitor = pkgs: pkgs.writeShellApplication {
        name = "appcenter-process-monitor";
        runtimeInputs = [ (pkgs.python3.withPackages (p: [ p.psutil ])) ];
        text = ''
          exec python3 ${./backend/process_monitor.py} "$@"
        '';
      };
    in
    {
      packages = forAll (pkgs: {
        default = pkgs.writeShellApplication {
          name = "app-center";
          runtimeInputs = [ pkgs.quickshell pkgs.coreutils pkgs.hyprland ];
          text = ''
            export APPCENTER_PROCESS_MONITOR="${processMonitor pkgs}/bin/appcenter-process-monitor"
            export VERDANT_MKDIR="${pkgs.coreutils}/bin/mkdir"
            exec ${pkgs.quickshell}/bin/qs -p ${self} "$@"
          '';
        };
      });

      devShells = forAll (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.quickshell
            pkgs.coreutils
            pkgs.hyprland
            pkgs.qt6.qtdeclarative
            (pkgs.python3.withPackages (p: [ p.psutil ]))
          ];
        };
      });
    };
}
