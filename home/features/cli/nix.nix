# home/features/cli/nix.nix — пользовательские настройки Nix (offline-first)
#
# cache.nixos.org сейчас недоступен: без явного отключения подстановок Nix
# делает 5 попыток по 300 с на каждый narinfo и засыпает варнингами вида
# "unable to download ... Timeout was reached (28)".
#
# Возврат к бинарным кэшам для одной команды:
#   nix --option substitute true --option http2 false <команда>
{ pkgs, lib, ... }:
{
  # HM проверяет сгенерированный nix.conf через `nix config show`, поэтому
  # для непустого settings нужен явный пакет. mkDefault нужен, чтобы при
  # сборке NixOS home-manager как модуль мог подставить config.nix.package
  # (иначе два определения nix.package конфликтуют при nixos-rebuild).
  nix.package = lib.mkDefault pkgs.nix;

  nix.settings = {
    substitute = false;

    # Если подстановки всё же включили --option, не лезем в HTTP/2 и не ждём
    # полные пять минут на каждый зависший запрос.
    http2 = false;
    "connect-timeout" = 5;
    "stalled-download-timeout" = 30;
    "download-attempts" = 2;
  };
}
