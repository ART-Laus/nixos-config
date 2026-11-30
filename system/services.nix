# system/services.nix — display manager (greetd), portals, ollama, VPN, Tor
{ config, pkgs, lib, theme, ... }:
{
  # Display Manager — greetd + tuigreet (утверждено: greetd, Wayland-native)
  services.greetd = {
    enable = true;
    settings = {
      default_session = {
        command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd Hyprland --remember --remember-session";
        user = "greeter";
      };
    };
  };

  # XDG portals — для Hyprland (скриншаринг, файл-пикеры)
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [
      xdg-desktop-portal-hyprland
      xdg-desktop-portal-gtk
    ];
    config.common.default = "*";
  };

  # dconf — нужен Home Manager для gtk/dconf-настроек (иначе падает активация)
  programs.dconf.enable = true;

  services.upower.enable = true;

  # GVFS + Tumbler — общие сервисы для тумбнейлов и виртуальных ФС.
  # Thunar ставится здесь как системный файловый менеджер; Home Manager
  # владеет его конфигурацией в home/features/desktop/file-manager/.
  programs.thunar = {
    enable = true;
    plugins = with pkgs; [ thunar-archive-plugin ];
  };

  services.udisks2.enable = true;
  environment.etc."udisks2/mount_options.conf".text = ''
    [defaults]
    ntfs_drivers=ntfs3,ntfs
    defaults=rw
    ntfs:ntfs3_defaults=uid=$UID,gid=$GID,umask=000,iocharset=utf8,force
    ntfs:ntfs3_allow=uid=$UID,gid=$GID,umask,dmask,fmask,iocharset,discard,nodiscard,sparse,nosparse,hidden,nohidden,sys_immutable,nosys_immutable,showmeta,noshowmeta,prealloc,noprealloc,hide_dot_files,nohide_dot_files,windows_names,nocase,case,force
    ntfs:ntfs_defaults=uid=$UID,gid=$GID,umask=000,force
    ntfs:ntfs_allow=uid=$UID,gid=$GID,umask,dmask,fmask,locale,norecover,ignore_case,windows_names,compression,nocompression,big_writes,force
  '';
  services.gvfs.enable = true;
  services.tumbler.enable = true;

  # Ollama — 127.0.0.1 по умолчанию (безопасно, не 0.0.0.0)
  # Ноутбук: AMD Barcelo (1002:15e7, gfx90c) — ROCm не поддерживает gfx90c,
  # поэтому используем Vulkan (RADV), который работает на этом iGPU.
  services.ollama = {
    enable = lib.mkDefault true;
    package = pkgs.ollama-vulkan;
    host = "127.0.0.1";
    port = 11434;
    openFirewall = false;
    environmentVariables = {
      OLLAMA_FLASH_ATTENTION = "1";
      OLLAMA_IGPU_ENABLE = "1";
    };
  };

  # Nix-LD — для неродных бинарей
  programs.nix-ld.enable = true;

  # AppImage
  programs.appimage = {
    enable = true;
    binfmt = true;
    package = pkgs.appimage-run.override {
      extraPkgs = pkgs: with pkgs; [ libpng libpng12 libepoxy pcre2 double-conversion ];
    };
  };

  # Tor — анонимный прокси + hidden services
  services.tor = {
    enable = true;
    client.enable = true;
    openFirewall = false;
    settings = {
      HiddenServiceDir = "/var/lib/tor/hidden_service/";
      HiddenServicePort = "80 127.0.0.1:8080";
    };
  };

  # OpenVPN — клиентские конфиги
  environment.etc."openvpn/client/example.conf".source = ./openvpn/client/example.conf;

  # Tailscale — Mesh VPN
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "both";
    openFirewall = false;
    authKeyFile = if builtins.getEnv "TAILSCALE_AUTHKEY_FILE" == "" then null else builtins.toPath (builtins.getEnv "TAILSCALE_AUTHKEY_FILE");
  };
  # Rootless Caddy container talks to tailscaled as uid 1000 (artlaus).
  systemd.services.tailscaled.environment.TS_PERMIT_CERT_UID = "artlaus";
  # Go 1.27 enables ML-KEM in TLS ClientHello by default. On this host's
  # network path that ClientHello is silently dropped, which stalls ACME
  # certificate issuance for the tailnet HTTPS certificate. Keep it disabled.
  systemd.services.tailscaled.environment.GODEBUG = "tlsmlkem=0";
}
