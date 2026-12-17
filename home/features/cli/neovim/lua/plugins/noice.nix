{ pkgs, theme, ... }:

let
  c = theme.colors;
in
with pkgs.vimPlugins;
[
  {
    type = "lua";
    plugin = noice-nvim;
    config = ''
      require("noice").setup({
        lsp = {
          signature = {
            enabled = true,
            auto_open = {
              enabled = true,
              trigger = true,
              luasnip = true,
              throttle = 50,
            },
            view = nil,
            opts = {},
          },
          override = {},
        },

        cmdline = {
          enabled = true,
          -- "/" используется Minibuffer. Noice cmdline оставляем только для ":"
          -- и "?" (вниз по "?" не мешает; основной forward-search — через ".").
          view = "cmdline",
          format = {
            cmdline = { pattern = "^:", icon = "", lang = "vim" },
            -- "/" больше не вводится в cmdline (его открывает Minibuffer),
            -- но forward-search остаётся на "." и должен подсвечиваться Noice.
            search_down = { kind = "search", pattern = "^/", icon = "", lang = "regex" },
            search_up = { kind = "search", pattern = "^%?", icon = "", lang = "regex" },
          },
        },

        views = {
          cmdline_popup = {
            position = { row = "10%", col = "50%" },
            size = { width = "60%", height = "auto" },
            border = { style = "rounded", padding = { 0, 1 } },
            win_options = {
              winhighlight = { Normal = "NormalFloat", FloatBorder = "FloatBorder" },
            },
          },
        },

        routes = {
          {
            filter = {
              event = "msg_show",
              any = {
                { find = "%d+L, %d+B" },
                { find = "; after #%d+" },
                { find = "; before #%d+" },
              },
            },
            view = "mini",
          },
        },

        presets = {
          bottom_search = false,
          command_palette = true,
          long_message_to_split = true,
        },
      })

      vim.api.nvim_set_hl(0, "NoiceCmdlinePopup", { bg = "NONE", fg = "${c.fg}" })
      vim.api.nvim_set_hl(0, "NoiceCmdlinePopupBorder", { fg = "${c.accentBlue}", bg = "NONE" })
      vim.api.nvim_set_hl(0, "NoiceCmdlineIcon", { fg = "${c.accentBlue}", bg = "NONE" })
      vim.api.nvim_set_hl(0, "NoiceCmdlinePopupTitle", { fg = "${c.primary}", bg = "NONE", bold = true })
      vim.api.nvim_set_hl(0, "NoiceCmdline", { fg = "${c.fg}", bg = "NONE" })
    '';
  }
]
