# orbis-hub/default.nix — Orbis: radial file actions for Thunar.
#
# Orbis is our own Quickshell donut, profiles and interaction model.  The
# conversion catalogue and conversion engine are the upstream Filee CLI
# (v2.5.0), packaged here unchanged.  Orbis adds a yt-dlp download action and
# exposes the engine's own to-mp3 preset; the UI and naming are not Filee.
{ config, pkgs, lib, ... }:

let
  version = "2.5.0";

  fileeEngine = pkgs.stdenv.mkDerivation {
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
      # Portable mode would write into the read-only Nix store.  Without the
      # marker Filee keeps its settings in ~/.config/Filee as it should.
      rm -f $out/opt/filee/filee.portable
      chmod +x $out/opt/filee/filee-cli
      chmod +x $out/opt/filee/engines/7zip/7zz $out/opt/filee/engines/7zip/7zzs || true
      chmod +x $out/opt/filee/engines/rhwp/rhwp || true
      makeWrapper $out/opt/filee/filee-cli $out/bin/filee-cli \
        --prefix LD_LIBRARY_PATH : ${pkgs.icu}/lib
      runHook postInstall
    '';
  };

  # One directory for backend.py and its catalogue; Python reads the latter
  # relative to __file__, so both must stay in the same store path.
  backendSrc = pkgs.runCommand "orbis-hub-src" { } ''
    mkdir -p $out
    cp ${./backend.py} $out/backend.py
    cp ${./profiles.json} $out/profiles.json
  '';

  runtime = with pkgs; [
    # The engine is a self-contained .NET app; ICU is the only thing it
    # expects from the system (see the wrapper above).
    fileeEngine
    python3
    coreutils
    findutils
    file

    # Desktop glue: cursor, focus restore, notifications, clipboard.
    hyprland
    libnotify
    wl-clipboard
    xdg-utils

    # yt-dlp and the media engine.
    yt-dlp
    ffmpeg

    # Engines and helpers the conversion engine looks up on PATH.  Bundled
    # ones (7-Zip, rhwp) stay inside the engine tree; the rest are the same
    # tools the system already uses.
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

  backend = pkgs.writeShellApplication {
    name = "orbis-hub";
    runtimeInputs = runtime;
    # Syntax-check only: pulling ShellCheck from the binary cache would make
    # the menu's build depend on the network, which is not acceptable for a
    # desktop component that must rebuild offline.
    checkPhase = ''
      runHook preCheck
      ${pkgs.stdenv.shellDryRun} "$target"
      runHook postCheck
    '';
    text = ''
      export FILEE_CLI="${fileeEngine}/bin/filee-cli"
      export YTDLP="${pkgs.yt-dlp}/bin/yt-dlp"
      export HYPRCTL="${pkgs.hyprland}/bin/hyprctl"
      export WLPASTE="${pkgs.wl-clipboard}/bin/wl-paste"
      export ORBIS_DOWNLOAD_DIR="${config.home.homeDirectory}/Downloads"
      exec ${pkgs.python3.interpreter} ${backendSrc}/backend.py "$@"
    '';
  };

  contextPath = "${config.xdg.stateHome}/orbis-hub/context.json";
  dataRoot = "${config.xdg.dataHome}/orbis-hub";

  open = pkgs.writeShellApplication {
    name = "orbis-hub-open";
    runtimeInputs = [ pkgs.coreutils pkgs.quickshell pkgs.libnotify ];
    checkPhase = ''
      runHook preCheck
      ${pkgs.stdenv.shellDryRun} "$target"
      runHook postCheck
    '';
    text = ''
      set -eu

      context="${contextPath}"
      mkdir -p "$(dirname "$context")"

      if [ "$#" -gt 0 ]; then
        # %F arrives as one argv entry per selected path, so spaces, Cyrillic
        # and multiple selections never pass through a shell.
        ${backend}/bin/orbis-hub context --out "$context" --mode files -- "$@"
      else
        # Global hotkey: files copied in Thunar (Ctrl+C), a URL in the
        # clipboard, or the most recent Thunar selection while it is fresh.
        if ! message="$(${backend}/bin/orbis-hub quick --out "$context" 2>&1 >/dev/null)"; then
          ${pkgs.libnotify}/bin/notify-send \
            -a "Orbis" \
            "Orbis: нечего открывать" \
            "''${message:-Скопируйте файлы (Ctrl+C) или ссылку, либо откройте меню в Thunar.}" || true
          exit 1
        fi
      fi

      # Quickshell reads the same file; the IPC call only reveals the donut
      # on the monitor under the cursor.
      if ! ${pkgs.quickshell}/bin/qs ipc -c bar call orbisHub open >/dev/null 2>&1; then
        ${pkgs.libnotify}/bin/notify-send \
          -a "Orbis" \
          "Меню Orbis недоступно" \
          "Quickshell не отвечает. Запустите bar или проверьте логи." || true
        exit 1
      fi
    '';
  };
in
{
  inherit fileeEngine backend open contextPath dataRoot;
}
