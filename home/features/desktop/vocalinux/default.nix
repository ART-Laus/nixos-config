# home/features/desktop/vocalinux/default.nix — Vocalinux (локальный voice-to-text)
#
# Интеграция через официальный flake VocaHQ/vocalinux.
# Горячая клавиша запускается из Hyprland (Super+X -> `vocalinux --toggle`),
# поэтому встроенный evdev/pynput listener отключён: не нужен доступ к /dev/input
# и нет конфликта с композиторными биндами.
{ config, lib, pkgs, inputs, ... }:
let
  cfg = config.artlaus.desktop.vocalinux;
  vocalinuxPkg =
    inputs.vocalinux.packages.${pkgs.stdenv.hostPlatform.system}.vocalinux;

  # Декларативный seed-конфиг. Vocalinux читает/пишет этот файл сам (настройки UI),
  # поэтому мы не навязываем его через home.file "source" в store: вместо этого
  # создаём/обновляем только отсутствующие ключи при активации, сохраняя выбор
  # пользователя. Для полной переустановки дефолтов удалите config.json вручную.
  seedConfig = builtins.toJSON {
    speech_recognition = {
      engine = "whisper_cpp";
      language = "auto";
      model_size = "large-v3-turbo";
      whisper_cpp_model_size = "large-v3-turbo";
      whisper_cpp_model_variant = "large-v3-turbo";
      vad_sensitivity = 3;
      silence_timeout = 1.2;
      max_segment_seconds = 90;
      voice_commands_enabled = false;
    };
    audio = {
      device_index = null;
      device_name = null;
    };
    sound_effects = {
      enabled = false;
      tone = "off";
    };
    playback_duck = {
      enabled = false;
      percent = 20;
    };
    shortcuts = {
      # Глобальный хоткей обрабатывает Hyprland (Super+X). Встроенный listener
      # отключён намеренно: Wayland + compositor bind надёжнее и не требует input group.
      toggle_recognition = "ctrl+ctrl";
      mode = "toggle";
      disable_internal_hotkey = true;
      pass_shortcut_to_apps = false;
      language_shortcuts = [ ];
    };
    ui = {
      start_minimized = true;
      show_notifications = true;
      show_missing_tray_warning = false;
      # На Hyprland/Wayland без GtkLayerShell оверлей становится обычным окном и
      # может закрыть приложение при закрытии "плашки" из дока/таскбара.
      show_overlay = false;
    };
    general = {
      # Запуск управляет systemd user service (ниже), не XDG autostart Vocalinux.
      autostart = false;
      first_run = false;
    };
    model_keepalive = {
      enabled = false;
      idle_timeout_seconds = 300;
      buffer_during_reload = false;
    };
    text_injection = {
      copy_to_clipboard = false;
      auto_capitalize = true;
      append_trailing_space = true;
      paste_shortcut = "auto";
      paste_long_text = false;
      backend = "auto";
      dictate_to_pad = false;
    };
    history = {
      enabled = false;
      max_items = 10;
      persist = false;
    };
  };
in
{
  options.artlaus.desktop.vocalinux = {
    enable = lib.mkEnableOption "Vocalinux local speech-to-text" // {
      default = true;
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ vocalinuxPkg ];

    # Seed config: создаём только если файла нет. Это сохраняет декларативные
    # дефолты для первой установки и не перетирает настройки, сделанные в GUI.
    home.activation.vocalinuxConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      conf_dir="${config.xdg.configHome}/vocalinux"
      conf_file="$conf_dir/config.json"
      install -d -m 700 "$conf_dir"
      if [ ! -e "$conf_file" ]; then
        printf '%s\n' '${seedConfig}' > "$conf_file"
        chmod 600 "$conf_file" 2>/dev/null || true
      fi
    '';

    # Запуск в сессии Hyprland. После старта Vocalinux слушает D-Bus команду
    # `vocalinux --toggle`, которую шлёт биндинг Super+X.
    systemd.user.services.vocalinux = {
      Unit = {
        Description = "Vocalinux — local voice dictation";
        PartOf = [ "hyprland-session.target" ];
        After = [ "graphical-session.target" "pipewire.service" ];
        Wants = [ "pipewire.service" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${vocalinuxPkg}/bin/vocalinux --start-minimized";
        Restart = "on-failure";
        RestartSec = 3;
        # Ограничиваем влияние на рабочую систему (распознавание всё равно локальное).
        Nice = 5;
        IOSchedulingClass = "best-effort";
        IOSchedulingPriority = 6;
      };
      Install.WantedBy = [ "hyprland-session.target" ];
    };
  };
}
