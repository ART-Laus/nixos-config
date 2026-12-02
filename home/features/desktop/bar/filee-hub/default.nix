# filee-hub/default.nix — Filee's donut for Thunar.
#
# The conversion catalogue and the conversion itself belong to Filee, the
# upstream app.  This module packages its CLI and adds the two things the
# user asked for beyond Filee: a video download (yt-dlp) and a "video →
# MP3" slice (Filee's own to-mp3 preset).
{ config, pkgs, lib, ... }:

let
  version = "2.5.0";

  filee = pkgs.stdenv.mkDerivation {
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
  backendSrc = pkgs.runCommand "filee-hub-src" { } ''
    mkdir -p $out
    cp ${./backend.py} $out/backend.py
    cp ${./profiles.json} $out/profiles.json
  '';

  runtime = with pkgs; [
    # The CLI is a self-contained .NET app; ICU is the only thing it expects
    # from the system (see the wrapper above).
    filee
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

    # Engines and helpers Filee looks up on PATH.  Bundled ones (7-Zip,
    # rhwp) stay inside the Filee tree; the rest are the same tools the
    # system already uses.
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
    name = "filee-hub";
    runtimeInputs = runtime;
    text = ''
      export FILEE_CLI="${filee}/bin/filee-cli"
      export YTDLP="${pkgs.yt-dlp}/bin/yt-dlp"
      export HYPRCTL="${pkgs.hyprland}/bin/hyprctl"
      export WLPASTE="${pkgs.wl-clipboard}/bin/wl-paste"
      export FILEE_DOWNLOAD_DIR="${config.home.homeDirectory}/Downloads"
      exec ${pkgs.python3.interpreter} ${backendSrc}/backend.py "$@"
    '';
  };

  contextPath = "${config.xdg.stateHome}/filee-hub/context.json";
  dataRoot = "${config.xdg.dataHome}/filee-hub";

  open = pkgs.writeShellApplication {
    name = "filee-hub-open";
    runtimeInputs = [ pkgs.coreutils pkgs.quickshell pkgs.libnotify ];
    text = ''
      set -eu

      context="${contextPath}"
      mkdir -p "$(dirname "$context")"

      # %F arrives as one argv entry per selected path, so spaces, Cyrillic
      # and multiple selections never pass through a shell.
      ${backend}/bin/filee-hub context --out "$context" --mode files -- "$@"

      # Quickshell reads the same file; the IPC call only reveals the donut
      # on the monitor under the cursor.
      if ! ${pkgs.quickshell}/bin/qs ipc -c bar call fileeHub open >/dev/null 2>&1; then
        ${pkgs.libnotify}/bin/notify-send \
          -a "Filee" \
          "Меню Filee недоступно" \
          "Quickshell не отвечает. Запустите bar или проверьте логи." || true
        exit 1
      fi
    '';
  };
in
{
  inherit filee backend open contextPath dataRoot;
}
