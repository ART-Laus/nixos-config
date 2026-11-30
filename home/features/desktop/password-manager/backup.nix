# home/features/desktop/password-manager/backup.nix
# Ежедневный независимый бэкап KDBX на внешний диск (только если он смонтирован).
{ config, lib, ... }:
let
  cfg = config.artlaus.desktop.passwordManager;
in
{
  config = lib.mkIf cfg.enable {
    systemd.user.services.password-manager-backup = {
      Unit = {
        Description = "Версионированный бэкап базы паролей";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${config.home.profileDirectory}/bin/passwords-sync backup";
        UMask = "0077";
      };
    };

    systemd.user.timers.password-manager-backup = {
      Unit = {
        Description = "Ежедневный бэкап базы паролей";
      };
      Timer = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "1h";
        Unit = "password-manager-backup.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
