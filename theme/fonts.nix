# theme/fonts.nix — единый источник шрифтов
{
  # UI (GTK, панель, Rofi, SwayNC)
  ui = {
    name = "Iosevka Nerd Font";
    size = 14;
    fallback = [ "Noto Sans" "Cantarell" ];
  };

  # Terminal / Neovim / monospace
  mono = {
    name = "Iosevka Nerd Font";
    size = 14.0;
    fallback = [ "Noto Sans Mono" "DejaVu Sans Mono" ];
  };

  # Nerd Font glyphs (иконки в панели, Neovim, Yazi)
  nerd = {
    name = "Iosevka Nerd Font";
  };

  # Emoji
  emoji = {
    name = "Noto Color Emoji";
  };
}
