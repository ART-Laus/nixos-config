# home/features/desktop/password-manager/keepassxc.nix
# KeePassXC: нативный пакет, браузерная интеграция, Secret Service, Wayland.
{ config, lib, pkgs, ... }:
let
  cfg = config.artlaus.desktop.passwordManager;
  vault = "${cfg.vaultDir}/${cfg.databaseName}";
  launcher = pkgs.writeShellScriptBin "keepassxc-vault" ''
    # After an unclean shutdown KeePassXC can leave a stale BrowserServer socket.
    # The browser proxy then connects to a dead socket and reports
    # "Key exchange was not successful" until it is removed.
    runtimeDir="$XDG_RUNTIME_DIR"
    if [ -z "$runtimeDir" ]; then runtimeDir="/run/user/$(id -u)"; fi
    rm -f "$runtimeDir/org.keepassxc.KeePassXC.BrowserServer" "$runtimeDir/app/org.keepassxc.KeePassXC/org.keepassxc.KeePassXC.BrowserServer"
    exec ${pkgs.keepassxc}/bin/keepassxc "$@" ${lib.escapeShellArg vault}
  '';
  # Home Manager пока не ставит Firefox native messaging manifest сам.
  # Ставим его явно: иначе KeePassXC-Browser показывает "Cannot connect".
  browserManifest = pkgs.writeText "org.keepassxc.keepassxc_browser.json" ''
    {
      "name": "org.keepassxc.keepassxc_browser",
      "description": "KeePassXC integration with native messaging support",
      "path": "${pkgs.keepassxc}/bin/keepassxc-proxy",
      "type": "stdio",
      "allowed_extensions": [ "keepassxc-browser@keepassxc.org" ]
    }
  '';
in
{
  config = lib.mkIf cfg.enable {
    programs.keepassxc = {
      enable = true;
      autostart = false;
      settings = {
        # Browser integration: manifest ставим явно ниже.
        Browser.Enabled = true;
        Browser.UpdateBinaryPath = false;
        Browser.UnlockDatabase = true;
        Browser.ShowNotification = true;
        # Secret Service (FdoSecrets).
        FdoSecrets.Enabled = cfg.secretService;
        FdoSecrets.ConfirmAccessItem = true;
        FdoSecrets.ConfirmDeleteItem = true;
        # Автосохранение локально включено по умолчанию; синхронизация — ручная.
        # Безопасные значения UI.
        Security.HidePasswordPreviewPanel = true;
        Security.HideTotpPreviewPanel = false;
        Security.ClearClipboard = true;
        Security.ClearClipboardTimeout = 10;
      };
    };

    # Firefox использует XDG_CONFIG_HOME (~/.config), поэтому manifest должен быть
    # в ~/.config/mozilla, а не в ~/.mozilla (последний используется только для
    # legacy-профилей). Плюс оставляем legacy-путь для совместимости.
    xdg.configFile."mozilla/native-messaging-hosts/org.keepassxc.keepassxc_browser.json" = {
      source = browserManifest;
    };
    home.file.".mozilla/native-messaging-hosts/org.keepassxc.keepassxc_browser.json" = {
      source = browserManifest;
    };

    # KeePassXC стартует свёрнутым вместе с графической сессией: он же
    # предоставляет org.freedesktop.secrets (FdoSecrets) для Nextcloud и
    # других приложений. База разблокируется пользователем один раз за сеанс.
    xdg.desktopEntries."keepassxc-vault" = {
      name = "KeePassXC (Passwords)";
      genericName = "Password manager";
      comment = "Открыть основную базу паролей";
      exec = "${launcher}/bin/keepassxc-vault";
      icon = "keepassxc";
      terminal = false;
      categories = [ "Utility" "Security" ];
    };

    home.packages = with pkgs; [
      keepassxc
      curl
      launcher
    ];

    # Автозапуск нужен не для браузерной интеграции, а чтобы
    # org.freedesktop.secrets был доступен клиентам (Nextcloud desktop).
    # --minimized оставляет окно в трее; при первом обращении KeePassXC
    # попросит пароль базы.
    systemd.user.services.keepassxc = {
      Unit = {
        Description = "KeePassXC (Secret Service provider)";
        After = [ "graphical-session.target" ];
        Wants = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${launcher}/bin/keepassxc-vault --minimized";
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install = {
        WantedBy = [ "graphical-session.target" ];
      };
    };
  };
}
