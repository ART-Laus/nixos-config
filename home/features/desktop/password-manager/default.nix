# home/features/desktop/password-manager/default.nix
# Подсистема управления паролями: KeePassXC + WebDAV поверх Tailscale + бэкапы.
# Пользовательская часть; системная часть (tailscale serve) — system/password-manager.nix.
{ config, lib, ... }:
let
  cfg = config.artlaus.desktop.passwordManager;
in
{
  imports = [
    ./keepassxc.nix
    ./remote-storage.nix
    ./sync.nix
    ./backup.nix
  ];

  options.artlaus.desktop.passwordManager = {
    enable = lib.mkEnableOption "KeePassXC password-manager subsystem" // {
      default = true;
    };

    vaultDir = lib.mkOption {
      type = lib.types.str;
      default = "${config.home.homeDirectory}/Documents/Orpheus/Private/Passwords";
      description = "Каталог с единственной рабочей KDBX-базой.";
    };

    databaseName = lib.mkOption {
      type = lib.types.str;
      default = "Passwords.kdbx";
      description = "Имя файла базы внутри vaultDir.";
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "${config.home.homeDirectory}/.local/state/password-manager";
      description = "Неэкспортируемое состояние синхронизации, версии и конфликты.";
    };

    htpasswdFile = lib.mkOption {
      type = lib.types.str;
      default = "${config.home.homeDirectory}/.config/password-manager/webdav.htpasswd";
      description = "Htpasswd (bcrypt) для WebDAV. Создаётся вручную, не в репозитории.";
    };

    webdavClientFile = lib.mkOption {
      type = lib.types.str;
      default = "${config.home.homeDirectory}/.config/password-manager/webdav.client";
      description = "Curl-config с учётными данными WebDAV (0600). Создаётся вручную.";
    };

    webdavPort = lib.mkOption {
      type = lib.types.port;
      default = 3924;
      description = "Локальный порт WsgiDAV (доступен только 127.0.0.1).";
    };

    webdavUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://orpheus.tail5d0ceb.ts.net:8443/vault/Passwords.kdbx";
      description = "Адрес базы в тайлнете через tailscale serve.";
    };

    secretService = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Предоставлять org.freedesktop.secrets через KeePassXC.";
    };

    backupDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/Юркин-1ТА/Password-Backups";
      description = "Независимые версионированные копии на внешнем диске.";
    };

    backupMount = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/Юркин-1ТА";
      description = "Точка монтирования внешнего диска; бэкап пропускается, если она не смонтирована.";
    };

    backupRetention = lib.mkOption {
      type = lib.types.int;
      default = 90;
      description = "Сколько последних версий хранить в независимом бэкапе.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Проверка: Secret Service не должен дублироваться другим провайдером.
    warnings = lib.optionals cfg.secretService [
      "KeePassXC предоставляет org.freedesktop.secrets: не включайте одновременно gnome-keyring/keepassxc daemon."
    ];

    home.activation.password-manager-dirs = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      umask 077
      install -d -m 700 ${lib.escapeShellArg cfg.vaultDir}
      chmod 700 ${lib.escapeShellArg cfg.vaultDir} ${lib.escapeShellArg (builtins.dirOf cfg.vaultDir)}
      install -d -m 700 ${lib.escapeShellArg cfg.stateDir}
      install -d -m 700 ${lib.escapeShellArg (builtins.dirOf cfg.htpasswdFile)}
      if [ -f ${lib.escapeShellArg (cfg.vaultDir + "/" + cfg.databaseName)} ]; then
        chmod 600 ${lib.escapeShellArg (cfg.vaultDir + "/" + cfg.databaseName)}
      fi
    '';
  };
}
