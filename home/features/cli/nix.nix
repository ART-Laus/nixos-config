# home/features/cli/nix.nix — пользовательские настройки Nix
#
# cache.nixos.org был недоступен из-за битого DNS-ответа; адрес запинен в
# system/nix.nix (networking.extraHosts), поэтому подстановки снова работают.
# Если кэш опять начнёт зависать, для одной команды можно отключить его:
#   nix --option substitute false <команда>
{ pkgs, lib, ... }:
{
  # HM проверяет сгенерированный nix.conf через `nix config show`, поэтому
  # для непустого settings нужен явный пакет. mkDefault нужен, чтобы при
  # сборке NixOS home-manager как модуль мог подставить config.nix.package
  # (иначе два определения nix.package конфликтуют при nixos-rebuild).
  nix.package = lib.mkDefault pkgs.nix;

  nix.settings = {
    # Если кэш всё же включили, не лезем в HTTP/2 и не ждём полные пять минут
    # на каждый зависший запрос.
    http2 = false;
    "connect-timeout" = 5;
    "stalled-download-timeout" = 30;
    "download-attempts" = 2;
  };
}
