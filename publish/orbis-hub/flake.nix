{
  description = "Orbis — a radial file conversion menu for Wayland, powered by Filee";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      # UnRAR is unfree; the conversion catalogue needs it for .rar archives.
      pkgsFor = system: import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
      forAll = f: nixpkgs.lib.genAttrs systems (system: f (pkgsFor system));

      version = "2.5.0";

      fileeEngine = pkgs: pkgs.stdenv.mkDerivation {
        pname = "filee";
        inherit version;
        src = pkgs.fetchurl {
          url = "https://github.com/KnifeLemon/Filee/releases/download/v${version}/Filee-${version}-linux-x64.tar.gz";
          hash = "sha256-rafunLsARS2T5YgTVD8iPlPTYvn2OJq4Otk40qUmSQA=";
        };
        sourceRoot = "Filee-${version}-linux-x64";

        nativeBuildInputs = [ pkgs.makeWrapper ];

        dontStrip = true;
        dontPatchELF = true;

        installPhase = ''
          runHook preInstall
          mkdir -p $out/opt/filee $out/bin
          cp -a . $out/opt/filee
          rm -f $out/opt/filee/filee.portable
          chmod +x $out/opt/filee/filee-cli
          chmod +x $out/opt/filee/engines/7zip/7zz $out/opt/filee/engines/7zip/7zzs || true
          chmod +x $out/opt/filee/engines/rhwp/rhwp || true
          makeWrapper $out/opt/filee/filee-cli $out/bin/filee-cli \
            --prefix LD_LIBRARY_PATH : ${pkgs.icu}/lib
          runHook postInstall
        '';
      };

      runtimeFor = pkgs: with pkgs; [
        (fileeEngine pkgs)
        python3
        coreutils
        findutils
        file
        hyprland
        libnotify
        wl-clipboard
        xdg-utils
        yt-dlp
        ffmpeg
        p7zip
        zip
        unzip
        unrar
        gnutar
        gzip
        bzip2
        xz
        zstd
        poppler-utils
        imagemagick
        ghostscript
        pandoc
        exiftool
        tesseract
        calibre
        libreoffice
      ];

      # backend.py reads profiles.json relative to __file__, so both have to
      # live in the same store directory.
      backendSrc = pkgs: pkgs.runCommand "orbis-hub-src" { } ''
        mkdir -p $out
        cp ${./hub/backend.py} $out/backend.py
        cp ${./hub/profiles.json} $out/profiles.json
      '';

      backendFor = pkgs: pkgs.writeShellApplication {
        name = "orbis-hub";
        runtimeInputs = runtimeFor pkgs;
        text = ''
          export FILEE_CLI="${fileeEngine pkgs}/bin/filee-cli"
          export YTDLP="${pkgs.yt-dlp}/bin/yt-dlp"
          export HYPRCTL="${pkgs.hyprland}/bin/hyprctl"
          export WLPASTE="${pkgs.wl-clipboard}/bin/wl-paste"
          export ORBIS_DOWNLOAD_DIR="''${ORBIS_DOWNLOAD_DIR:-$HOME/Downloads}"
          exec ${pkgs.python3.interpreter} ${backendSrc pkgs}/backend.py "$@"
        '';
      };

      openFor = pkgs: pkgs.writeShellApplication {
        name = "orbis-hub-open";
        runtimeInputs = [ (backendFor pkgs) pkgs.coreutils pkgs.libnotify pkgs.quickshell ];
        text = ''
          set -eu
          context="''${ORBIS_CONTEXT:-''${XDG_STATE_HOME:-$HOME/.local/state}/orbis-hub/context.json}"
          mkdir -p "$(dirname "$context")"

          if [ "$#" -gt 0 ]; then
            orbis-hub context --out "$context" --mode files -- "$@"
          else
            if ! message="$(orbis-hub quick --out "$context" 2>&1 >/dev/null)"; then
              notify-send -a Orbis "Orbis: nothing to open" \
                "''${message:-Copy files (Ctrl+C) or a link, or open the menu from Thunar.}" || true
              exit 1
            fi
          fi

          if [ "''${ORBIS_NO_IPC:-0}" != "1" ]; then
            ${pkgs.quickshell}/bin/qs ipc -p ${self} call orbisHub open
          else
            notify-send -a Orbis "Orbis" "Context is ready." || true
          fi
        '';
      };
    in
    {
      packages = forAll (pkgs: {
        default = pkgs.writeShellApplication {
          name = "orbis";
          runtimeInputs = [ pkgs.quickshell pkgs.coreutils (backendFor pkgs) (openFor pkgs) ];
          text = ''
            export ORBIS_HUB_BACKEND="${backendFor pkgs}/bin/orbis-hub"
            export ORBIS_HYPRCTL="${pkgs.hyprland}/bin/hyprctl"
            exec ${pkgs.quickshell}/bin/qs -p ${self} "$@"
          '';
        };

        orbis-hub = backendFor pkgs;
        orbis-open = openFor pkgs;
      });

      devShells = forAll (pkgs: {
        default = pkgs.mkShell {
          packages = [ pkgs.quickshell pkgs.coreutils (runtimeFor pkgs) ];
        };
      });
    };
}
