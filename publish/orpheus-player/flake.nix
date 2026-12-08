{
  description = "Orpheus Player — a Quickshell music bar and library for the Orpheus daemon";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAll (pkgs: {
        default = pkgs.writeShellApplication {
          name = "orpheus-player";
          runtimeInputs = [ pkgs.quickshell pkgs.coreutils ];
          text = ''
            exec ${pkgs.quickshell}/bin/qs -p ${self} "$@"
          '';
        };
      });

      devShells = forAll (pkgs: {
        default = pkgs.mkShell {
          packages = [ pkgs.quickshell pkgs.coreutils pkgs.qt6.qtdeclarative ];
        };
      });
    };
}
