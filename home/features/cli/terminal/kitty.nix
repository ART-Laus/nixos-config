{ config, pkgs, lib, theme, ... }:

let
  c = theme.colors;
  sessionsDir = "${config.home.homeDirectory}/.local/share/kitty/sessions";
in

{
  programs.kitty = {
    enable = true;

    settings = {
      font_family = theme.fonts.mono.name;
      font_size = 14;
      background_opacity = "0.85";
      confirm_os_window_close = 0;
      scrollback_lines = 50000;
      enable_audio_bell = false;

      # Keep Kitty's own default modifier predictable.
      kitty_mod = "ctrl+shift";

      # Keep cursor shape under Kitty's control while retaining shell integration.
      shell_integration = "no-rc no-cursor";
      map_timeout = 2.0;

      # tmux-like tab bar: always visible, at the bottom.
      tab_bar_min_tabs = 1;
      tab_bar_show_new_tab_button = true;
      tab_bar_edge = "bottom";
      tab_bar_style = "separator";
      tab_bar_background = c.bg;
      tab_bar_align = "left";
      tab_bar_margin_width = 0;
      tab_bar_margin_height = "0 0";
      tab_separator = "  │  ";
      tab_switch_strategy = "previous";
      tab_title_template = " {index}: {title} ";

      active_tab_foreground = c.bg;
      active_tab_background = c.primary;
      active_tab_font_style = "bold";
      inactive_tab_foreground = c.muted;
      inactive_tab_background = c.bg;
      inactive_tab_font_style = "normal";

      # Pane borders approximate tmux's split separators.
      window_border_width = "1pt";
      draw_minimal_borders = true;
      active_border_color = c.primary;
      inactive_border_color = c.muted;
      bell_border_color = c.warning;
      window_padding_width = 4;

      # Splits is the native Kitty layout corresponding most closely to tmux panes.
      enabled_layouts = "splits,tall,horizontal,vertical,grid,stack";
    };

    extraConfig = ''
      background ${c.bg}
      foreground ${c.fg}

      cursor ${c.primary}
      cursor_text_color ${c.bg}

      selection_background ${c.primary}
      selection_foreground ${c.bg}

      # Kitty 0.49 color table.
      color0 ${c.darkGray}
      color1 ${c.error}
      color2 ${c.success}
      color3 ${c.warning}
      color4 ${c.blue}
      color5 ${c.pink}
      color6 ${c.cyan}
      color7 ${c.fg}

      color8 ${c.darkGrayBright}
      color9 ${c.error}
      color10 ${c.success}
      color11 ${c.warning}
      color12 ${c.blue}
      color13 ${c.pink}
      color14 ${c.cyan}
      color15 ${c.fg}

      # Cursor effects from the existing Kitty configuration.
      cursor_shape block
      cursor_shape_unfocused hollow
      cursor_blink_interval 0.6 ease-in-out
      cursor_stop_blinking_after 15.0
      cursor_trail 1
      cursor_trail_decay 0.08 0.25
      cursor_trail_start_threshold 2
      cursor_trail_color ${c.primary}
      custom_shaders cursor-trail-blaze

      # ---------------------------------------------------------------------
      # tmux prefix: Ctrl+`
      #
      # A command runs once and exits the mode. Unknown keys are passed to
      # the active terminal application, so a typo does not eat input.
      # ---------------------------------------------------------------------
      map --new-mode tmux --on-action end --on-unknown passthrough_and_end ctrl+grave

      # Tabs (tmux windows).
      map --mode tmux n new_tab_with_cwd
      map --mode tmux b previous_tab
      map --mode tmux f next_tab
      map --mode tmux [ previous_tab
      map --mode tmux ] next_tab
      map --mode tmux 1 goto_tab 1
      map --mode tmux 2 goto_tab 2
      map --mode tmux 3 goto_tab 3
      map --mode tmux 4 goto_tab 4
      map --mode tmux 5 goto_tab 5
      map --mode tmux 6 goto_tab 6
      map --mode tmux 7 goto_tab 7
      map --mode tmux 8 goto_tab 8
      map --mode tmux 9 goto_tab 9
      map --mode tmux Q close_tab
      map --mode tmux . move_tab_forward
      map --mode tmux , move_tab_backward
      map --mode tmux t set_tab_title

      # Panes (Kitty windows). Force the native splits layout before splitting,
      # so these bindings also work in sessions that start with tall/horizontal.
      # tmux split-window -h = left/right; -v = top/bottom.
      map --mode tmux h combine : goto_layout splits : launch --cwd=current --location=vsplit
      map --mode tmux v combine : goto_layout splits : launch --cwd=current --location=hsplit
      map --mode tmux q close_window_with_confirmation

      # Pane navigation. Kitty cannot detect whether Neovim is the foreground
      # process, so navigation is deliberately behind the prefix rather than
      # stealing Ctrl+h/j/k/l from applications.
      map --mode tmux Left neighboring_window left
      map --mode tmux Down neighboring_window bottom
      map --mode tmux Up neighboring_window top
      map --mode tmux Right neighboring_window right
      map --mode tmux shift+Left resize_window narrower 5
      map --mode tmux shift+Right resize_window wider 5
      map --mode tmux shift+Up resize_window taller 5
      map --mode tmux shift+Down resize_window shorter 5
      map --mode tmux H neighboring_window left
      map --mode tmux J neighboring_window bottom
      map --mode tmux K neighboring_window top
      map --mode tmux L neighboring_window right
      map --mode tmux r start_resizing_window
      map --mode tmux R reset_window_sizes
      map --mode tmux z toggle_layout stack
      map --mode tmux space next_layout

      # Session management retained from the existing Kitty setup.
      map --mode tmux g goto_session
      map --mode tmux shift+g goto_session ${sessionsDir}
      map --mode tmux s save_as_session --base-dir ${sessionsDir} --save-only .
      map --mode tmux 0 goto_session -1

      # tmux copy-mode equivalent: browse scrollback in Kitty's pager.
      map --mode tmux esc show_scrollback

      # Kitty-native scrollback and clipboard controls.
      # These remain direct shortcuts; they do not require the tmux prefix.
      map ctrl+shift+up scroll_line_up
      map ctrl+shift+down scroll_line_down
      map ctrl+shift+page_up scroll_page_up
      map ctrl+shift+page_down scroll_page_down
      map ctrl+shift+home scroll_home
      map ctrl+shift+end scroll_end
      map ctrl+shift+c copy_to_clipboard
      map ctrl+shift+v paste_from_clipboard
    '';
  };

  # Existing ready-made sessions are preserved unchanged.
  xdg.dataFile."kitty/sessions/notes.kitty-session".text = ''
    layout tall
    cd ${config.home.homeDirectory}/Documents/ALN
    launch --title "Notes" ${pkgs.neovim}/bin/nvim
    launch --title "shell" ${pkgs.zsh}/bin/zsh
  '';

  xdg.dataFile."kitty/sessions/nixos.kitty-session".text = ''
    layout tall
    cd ${config.home.homeDirectory}/nixos-config
    launch --title "NixOS" ${pkgs.neovim}/bin/nvim
    launch --title "shell" ${pkgs.zsh}/bin/zsh
  '';

  xdg.dataFile."kitty/sessions/scratch.kitty-session".text = ''
    layout horizontal
    cd ${config.home.homeDirectory}
    launch --title "shell" ${pkgs.zsh}/bin/zsh
    launch --title "shell" ${pkgs.zsh}/bin/zsh
  '';
}
