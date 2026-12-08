# system/nix.nix — настройки Nix, GC, кэши
{ config, pkgs, lib, ... }:
{
  nix = {
    settings = {
      experimental-features = [ "nix-command" "flakes" ];
      auto-optimise-store = true;
      trusted-users = [ "root" "artlaus" ];

      # mkForce: дефолт NixOS добавляет cache.nixos.org/ (со слэшем),
      # из-за чего в /etc/nix/nix.conf получаются дубли и лишние ретраи.
      substituters = lib.mkForce [
        "https://cache.nixos.org"
        "https://nix-community.cachix.org"
        "https://hyprland.cachix.org"
      ];
      trusted-public-keys = lib.mkForce [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
      ];

      # На нестабильных сетях cache.nixos.org может зависать на HTTP/2
      # ("SETTINGS frame"/таймауты). Отключаем HTTP/2 и сокращаем таймауты,
      # чтобы nix быстро уходил в fallback/local build вместо 5-минутных ретраев.
      http2 = false;
      "connect-timeout" = 5;
      "stalled-download-timeout" = 30;
      "download-attempts" = 2;
    };

    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };

    optimise.automatic = true;
  };

  # DNS этого провайдера отдаёт для cache.nixos.org недоступный Fastly-edge
  # 146.75.117.91 (TCP 443 не отвечает), тогда как 151.101.1.91 обслуживает
  # кэш корректно. Пиннинг возвращает бинарные подстановки.
  # Удалить, когда DNS снова начнёт отдавать рабочий адрес.
  networking.extraHosts = ''
    151.101.1.91 cache.nixos.org
  '';

  # allowUnfree задаётся при создании pkgs в flake.nix — дублировать здесь
  # нельзя: NixOS запрещает nixpkgs.config при внешне созданном pkgs.

  # Для совместимости с `nix flake check` на старых системах
  system.stateVersion = "26.05";
}
