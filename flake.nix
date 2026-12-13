{
  description = "Artlaus NixOS — модульный конструктор (hosts + features + theme)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    hyprland = {
      url = "github:hyprwm/Hyprland";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Project Orpheus: services, daemon, ecosystem configs and the home page.
    # The project lives in its own public repository; the system only imports
    # the Home Manager module.
    orpheus = {
      # Feature branch with Mood Radio; switch back to the default branch after
      # it is merged and verified.
      url = "github:ART-Laus/-Project_Orpheus/feature/mood-radio";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Discovery tools — flake-based packages
    nixard.url = "github:manelinux/nixard";
    verynix.url = "github:mipmip/verynix";
    anima.url = "github:Yazelix/anima";
    super-comma.url = "github:vivekanandan-ks/super-comma-nix";
    nixy.url = "github:yusukeshib/nixy";
    niux.url = "github:sayavc/niux";
    nix-bonsai.url = "github:0xatrilla/nix-bonsai";

    # KeyWeave — layout-aware text conversion (derivative of WKLS).
    keyweave = {
      url = "github:ART-Laus/keyweave";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # VocaLinux — local offline voice dictation (whisper.cpp, Wayland/X11).
    # Pinned to a release tag; update intentionally after reviewing changelog.
    vocalinux = {
      url = "github:VocaHQ/vocalinux/v0.19.0";
      # Do not follow nixpkgs: upstream flake is tested against nixos-unstable.
    };
  };

  outputs = { self, nixpkgs, nixpkgs-unstable, home-manager, hyprland, nixard, verynix, anima, super-comma, nixy, niux, nix-bonsai, keyweave, vocalinux, ... }@inputs:
    let
      system = "x86_64-linux";
      username = "artlaus";

      # Theme — единственный источник (утверждено: theme/ в корне)
      theme = import ./theme;

      opencodeOverlay = final: prev: {
        opencode = final.callPackage ./pkgs/opencode-2.4.1.nix { };
      };

      # pkgs с allowUnfree + overlays (если нужны)
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
        overlays = [ opencodeOverlay ];
      };
      pkgs-unstable = import nixpkgs-unstable {
        inherit system;
        config.allowUnfree = true;
        overlays = [ opencodeOverlay ];
      };

      # Внешние flake-пакеты
      flakePkgs = {
        nixard = nixard.packages.${system}.default;
        verynix = verynix.packages.${system}.default;
        anima = anima.packages.${system}.default;
        super-comma = super-comma.packages.${system}.default;
        nixy = nixy.packages.${system}.default;
        niux = niux.packages.${system}.default;
        nix-bonsai = nix-bonsai.packages.${system}.default;
      };

      # Совместимость: pkgs2/spkgs → pkgs для модулей, которые ещё используют старые имена
      specialArgs = {
        inherit inputs theme flakePkgs;
        pkgs2 = pkgs;
        spkgs = pkgs;
        pkgs-unstable = pkgs-unstable;
      };
    in
    {
      nixosConfigurations = {
        "newbox" = nixpkgs.lib.nixosSystem {
          inherit system;
          inherit pkgs;
          specialArgs = specialArgs;
          modules = [
            ./hosts/newbox/default.nix

            # VocaLinux — официальный NixOS-модуль (пакет + uinput для ydotool).
            inputs.vocalinux.nixosModules.vocalinux
            ({ pkgs, ... }: {
              programs.vocalinux = {
                enable = true;
                # Патч только цветов оверлея под палитру Verdant (#001a0d/#66FF99/#C4A0FF).
                # Логика не меняется; при обновлении upstream --replace-fail явно покажет,
                # если строки изменились.
                package = inputs.vocalinux.packages.${pkgs.stdenv.hostPlatform.system}.vocalinux.overrideAttrs (old: {
                  postPatch = (old.postPatch or "") + ''
                    if [ -f src/vocalinux/ui/dictation_overlay.py ]; then
                      substituteInPlace src/vocalinux/ui/dictation_overlay.py \
                        --replace-fail '(0.18, 0.76, 0.45),  # #2ec273' '(0.40, 1.0, 0.60),  # #66FF99 Verdant listening' \
                        --replace-fail '(0.95, 0.65, 0.15),  # #f2a626' '(0.769, 0.627, 1.0),  # #C4A0FF Verdant processing'
                    fi
                  '';
                });
              };
              # ydotool fallback использует /dev/uinput (группа uinput создаётся hardware.uinput).
              # Встроенный evdev hotkey в нашей конфигурации отключён, поэтому группа input не нужна.
              users.users.${username}.extraGroups = [ "uinput" ];
            })

            # Home Manager как NixOS модуль (новый путь: home/)
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = specialArgs;
              home-manager.users.${username} = import ./home;
            }
          ];
        };


      };

      # Standalone Home Manager (для `home-manager switch`)
      homeConfigurations.${username} = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = specialArgs;
        modules = [ ./home ];
      };

      # Dev shell
      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          nix
          git
        ];
      };
    };
}
