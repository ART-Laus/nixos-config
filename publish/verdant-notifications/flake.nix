{
  description = "A Quickshell notification center and persistent inbox for Wayland";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAll (pkgs: {
        default = pkgs.writeShellApplication {
          name = "verdant-notifications";
          runtimeInputs = [ pkgs.quickshell pkgs.coreutils ];
          text = ''
            export VERDANT_MKDIR="${pkgs.coreutils}/bin/mkdir"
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
