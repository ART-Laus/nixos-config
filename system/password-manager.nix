# system/password-manager.nix — публикация WebDAV-базы только в Tailscale.
# Не открывает firewall: tailscale serve слушает на tailnet-интерфейсе.
{ config, lib, pkgs, ... }:
let
  cfg = config.artlaus.passwordManagerServe;
in
{
  options.artlaus.passwordManagerServe = {
    enable = lib.mkEnableOption "Tailscale serve для базы паролей";

    httpsPort = lib.mkOption {
      type = lib.types.port;
      default = 8443;
      description = "Порт HTTPS в tailnet.";
    };

    localPort = lib.mkOption {
      type = lib.types.port;
      default = 3924;
      description = "Локальный порт WsgiDAV на 127.0.0.1.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.password-manager-tailscale-serve = {
      description = "Tailscale Serve: WebDAV база паролей";
      wants = [ "tailscaled.service" ];
      after = [ "tailscaled.service" ];
      serviceConfig = {
        # --bg сохраняет конфигурацию в tailscaled: отдельный процесс CLI не нужен,
        # а `tailscale serve status` показывает порт обычной командой.
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.tailscale}/bin/tailscale serve --bg --yes --https=${toString cfg.httpsPort} http://127.0.0.1:${toString cfg.localPort}";
        ExecStop = "-${pkgs.tailscale}/bin/tailscale serve --https=${toString cfg.httpsPort} off";
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
}
