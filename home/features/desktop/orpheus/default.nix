# home/features/desktop/orpheus/default.nix — Project Orpheus
# Настройка системы для работы с музыкальным проектом.
# Не изменяет сам проект — всё на уровне системы.
{ config, pkgs, lib, ... }:
let
  orpheusArtwork = (import ../../../../scripts { inherit pkgs; }).orpheus-artwork;
in
{
  # Podman-сервисы (Navidrome, FileBrowser)
  imports = [
    ./podman.nix
    ./mounts/library.nix
    ./photos.nix
    ./nextcloud.nix
  ];

  # Автоматически подтягиваем обложки для свежеимпортированных альбомов,
  # если импортёр не сохранил artwork в тегах/папке.
  systemd.user.services.orpheus-artwork = {
    Unit = {
      Description = "Restore missing Orpheus album artwork";
      After = [ "orpheus-library-mount.service" ];
      Wants = [ "orpheus-library-mount.service" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${orpheusArtwork}/bin/orpheus-artwork";
    };
  };

  systemd.user.timers.orpheus-artwork = {
    Unit = {
      Description = "Check Orpheus artwork every 30 minutes";
    };
    Timer = {
      OnBootSec = "5min";
      OnUnitActiveSec = "30min";
      AccuracySec = "1min";
      Unit = "orpheus-artwork.service";
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };

  # Python venv для проекта
  home.file.".config/orpheus/setup-venv".text = ''
    #!/bin/bash
    cd /home/artlaus/nixos-config/home/features/desktop/orpheus/project
    source .venv/bin/activate
    pip install -e .
    pip install spotipy pyyaml pycryptodome mutagen pytest
    echo "Venv ready. Use: source .venv/bin/activate && orpheus --help"
  '';

  # Документация
  home.file.".config/orpheus/README".text = ''
    Project Orpheus — быстрый старт
    ==============================

    1. Монтирование библиотеки:
       systemctl --user start orpheus-library-mount
       (Настройте /home/artlaus/.config/orpheus/smb-credentials)

     2. Podman-сервисы:

       systemctl --user start orpheus-navidrome
       systemctl --user start orpheus-filebrowser

    3. Доступ:
       Navidrome:  http://localhost:4533
       FileBrowser: http://localhost:8080

    4. Python проект:
       source .venv/bin/activate
       orpheus import
       orpheus status

    5. После импорта, если в Navidrome появились альбомы без обложек:
       orpheus-artwork            # только недавно добавленные
       orpheus-artwork --all      # все альбомы без artwork
       orpheus-artwork --dry-run  # посмотреть, что нашлось, без записи
  '';
}
