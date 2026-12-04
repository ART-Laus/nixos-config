# home/features/cli/yoinks.nix — yoinks (npm) + системные yt-dlp/ffmpeg
#
# Пакета yoinks в nixpkgs нет, а собирать его через buildNpmPackage сейчас
# нельзя: в home-manager nix.conf стоит substitute = false, а cache.nixos.org
# недоступен, поэтому prefetch-npm-deps (Rust) пришлось бы собирать из исходников.
#
# Вместо этого команда yoinks — тонкая Nix-обёртка: node/yt-dlp/ffmpeg берутся
# из store, а сам npm-пакет один раз ставится в XDG-data при первом запуске.
{ pkgs, ... }:
let
  version = "0.3.1";

  yoinks = pkgs.writeShellScriptBin "yoinks" ''
    set -euo pipefail

    data_dir="''${XDG_DATA_HOME:-$HOME/.local/share}/yoinks"
    cli="$data_dir/node_modules/yoinks/dist/cli.js"

    # node нужен и обёртке, и npm; yt-dlp/ffmpeg yoinks ищет в PATH.
    export PATH="${pkgs.nodejs}/bin:${pkgs.yt-dlp}/bin:${pkgs.ffmpeg_7}/bin:$PATH"

    if [ ! -f "$cli" ]; then
      echo "yoinks: первый запуск — ставлю v${version} в $data_dir…" >&2
      mkdir -p "$data_dir"
      # ffmpeg-static скачивает бинарник из GitHub в postinstall — он не нужен,
      # ffmpeg уже есть в PATH, поэтому скрипты установки пропускаем.
      npm install --prefix "$data_dir" --ignore-scripts \
        --no-fund --no-audit --loglevel=error "yoinks@${version}" >&2
    fi

    exec node "$cli" "$@"
  '';
in
{
  home.packages = [ yoinks ];
}
