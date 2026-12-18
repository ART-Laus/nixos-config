{ pkgs, theme, ... }:

let
  c = theme.colors;
in
with pkgs.vimPlugins;
[
  {
    type = "lua";
    plugin = lualine-nvim;
    config = ''
      -- Opaque background only for lualine/statusline; rest of nvim stays transparent.
      local black = "${c.bg}"

      local function is_notes_markdown()
        local name = vim.api.nvim_buf_get_name(0)
        if name == "" or not name:match("%.md$") then return false end
        local ok, vault = pcall(require, "notes.vault")
        return ok and vault.is_inside(name)
      end

      local function note_words()
        if not is_notes_markdown() then return "" end
        local wc = vim.fn.wordcount()
        local n = wc.visual_words or wc.words or 0
        return tostring(n) .. "w"
      end

      local function note_read_time()
        if not is_notes_markdown() then return "" end
        local wc = vim.fn.wordcount()
        local words = wc.visual_words or wc.words or 0
        local mins = math.max(1, math.ceil(words / 200))
        return tostring(mins) .. "m"
      end

      local function note_links()
        if not is_notes_markdown() then return "" end
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        local text = table.concat(lines, "\n")
        local n = 0
        for _ in text:gmatch("%[%[[^%]]+%]%]") do n = n + 1 end
        for _ in text:gmatch("%[[^%]]+%]%([^%)]+%)") do n = n + 1 end
        return tostring(n) .. " links"
      end

      local function notes_left()
        if is_notes_markdown() then
          local p = vim.fn.expand("%:p:~")
          if p == "" then return "[No Name]" end
          return p
        end
        return vim.fn.expand("%:t") ~= "" and vim.fn.expand("%:t") or "[No Name]"
      end

      local function notes_right_encoding()
        return is_notes_markdown() and "" or (vim.bo.fenc ~= "" and vim.bo.fenc or vim.o.enc)
      end
      local function notes_right_format()
        return is_notes_markdown() and "" or vim.bo.fileformat
      end
      local function notes_right_filetype()
        return is_notes_markdown() and "" or vim.bo.filetype
      end

      local function notes_location()
        if is_notes_markdown() then return "" end
        return string.format("%d:%d", vim.fn.line("."), vim.fn.col("."))
      end

      local function notes_progress()
        if is_notes_markdown() then return "" end
        return "%p%%"
      end

      require("lualine").setup({
        options = {
          theme = {
            normal = {
              a = { fg = "${c.primary}", bg = black, gui = "bold" },
              b = { fg = "${c.fg}", bg = black },
              c = { fg = "${c.fg}", bg = black },
            },
            insert = {
              a = { fg = "${c.pink}", bg = black, gui = "bold" },
              b = { fg = "${c.lightPink}", bg = black },
              c = { fg = "${c.lightPink}", bg = black },
            },
            visual = {
              a = { fg = "${c.cyan}", bg = black, gui = "bold" },
              b = { fg = "${c.lightBlue}", bg = black },
              c = { fg = "${c.lightBlue}", bg = black },
            },
            command = {
              a = { fg = "${c.secondary}", bg = black, gui = "bold" },
              b = { fg = "${c.lightLavender}", bg = black },
              c = { fg = "${c.lightLavender}", bg = black },
            },
            inactive = {
              a = { fg = "${c.gray}", bg = black },
              b = { fg = "${c.gray}", bg = black },
              c = { fg = "${c.gray}", bg = black },
            },
          },
          section_separators = { left = "", right = "" },
          component_separators = { left = " ", right = " " },
          globalstatus = true,
          icons_enabled = true,
        },
        sections = {
          lualine_a = { "mode" },
          lualine_b = { "branch", "diff", "diagnostics" },
          lualine_c = { notes_left, function()
            local media = package.loaded['notes.media']
            return media and media.status():gsub('%%','%%%%') or ""
          end },
          lualine_x = { notes_right_encoding, notes_right_format, notes_right_filetype },
          lualine_y = { note_links, note_words, note_read_time },
          lualine_z = { notes_location },
        },
        inactive_sections = {
          lualine_c = { notes_left },
          lualine_x = { notes_location },
        },
      })

      -- Override global StatusLine transparency for lualine only.
      vim.api.nvim_set_hl(0, "StatusLine", { fg = "${c.fg}", bg = black })
      vim.api.nvim_set_hl(0, "StatusLineNC", { fg = "${c.comment}", bg = black })
      vim.api.nvim_set_hl(0, "lualine_a_separator", { fg = black, bg = black })
      vim.api.nvim_set_hl(0, "lualine_b_separator", { fg = black, bg = black })
      vim.api.nvim_set_hl(0, "lualine_c_separator", { fg = black, bg = black })
      vim.api.nvim_set_hl(0, "lualine_x_separator", { fg = black, bg = black })
      vim.api.nvim_set_hl(0, "lualine_y_separator", { fg = black, bg = black })
    '';
  }
]
