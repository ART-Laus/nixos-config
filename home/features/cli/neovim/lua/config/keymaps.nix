{
  home.file.".config/nvim/lua/core/keymaps.lua".text = ''
    (function()
      local opts = { noremap = true, silent = true }
      local keymap = vim.keymap

      vim.api.nvim_set_keymap("", "<C-s>", "<cmd>w<CR>", opts)
      -- "/" открывает Minibuffer (центральный интерфейс Neovim Environment).
      -- Стандартный поиск остаётся на "." (вперёд) и "," / "?" (назад),
      -- командная строка — на ":".
      -- Итоговая (last-wins) версия "/" ставится в after/plugin/minibuffer.lua,
      -- здесь она нужна для статических проверок.
      vim.keymap.set("n", "/", "<cmd>Minibuffer commands<CR>", { noremap = true, silent = true, desc = "Minibuffer: commands" })
      vim.keymap.set("v", "/", ":", { noremap = true, silent = false })

      keymap.set("n", "=", "<C-a>", { noremap = true, silent = true })
      -- "-" открывает Dired (текущий каталог); <C-x> остаётся стандартным декрементом.
      keymap.set("n", "dw", 'vb"_d')
      keymap.set("n", "<C-a>", "gg<S-v>G")
      keymap.set("n", "cl", "Yp", opts)
      keymap.set("v", "cl", "Yp", opts)
      vim.api.nvim_set_keymap("n", "sl", "^", opts)
      vim.api.nvim_set_keymap("n", "el", "$", opts)
      vim.api.nvim_set_keymap("v", "sl", "^", opts)
      vim.api.nvim_set_keymap("v", "el", "$", opts)
      keymap.set("n", "<A-S-j>", ":m .-2<CR>==", { noremap = true, silent = true })
      keymap.set("n", "<A-S-k>", ":m .+1<CR>==", { noremap = true, silent = true })
      keymap.set("v", "<A-S-j>", ":m '>+1<CR>gv=gv", { noremap = true, silent = true })
      keymap.set("v", "<A-S-k>", ":m '<-2<CR>gv=gv", { noremap = true, silent = true })
      keymap.set("n", "f(", "f(l", { noremap = true, silent = true })
      keymap.set("n", "f]", "f[l", { noremap = true, silent = true })
      keymap.set("n", "f}", "f{l", { noremap = true, silent = true })
      keymap.set("v", "<", "<gv", opts)
      keymap.set("v", ">", ">gv", opts)
      keymap.set("n", ".", "/", { noremap = true })
      keymap.set("n", ",", "?", { noremap = true })
      keymap.set("n", "m", "nzzzv")
      keymap.set("n", "M", "Nzzzv")
      keymap.set("i", "<C-m>", "<Esc>")
      keymap.set("n", "<C-m>", ":nohl<CR>", { desc = "Clear search hl", silent = true })
      -- Buffer navigation (standard Neovim buffer commands)
      keymap.set("n", "<Leader>h", ":bprevious<CR>", { silent = true, desc = "Prev buffer" })
      keymap.set("n", "<Leader>l", ":bnext<CR>", { silent = true, desc = "Next buffer" })
      keymap.set("n", "[b", ":bprevious<CR>", { silent = true, desc = "Prev buffer" })
      keymap.set("n", "]b", ":bnext<CR>", { silent = true, desc = "Next buffer" })
      keymap.set("n", "<Leader>q", ":bdelete<CR>", { silent = true, desc = "Delete buffer" })
      keymap.set("n", "<Leader>lw", "<cmd>set wrap!<CR>", opts)

      local function smart_word_select()
        local mode = vim.fn.mode()
        if mode == "n" then
          vim.api.nvim_feedkeys("viw", "n", true)
        elseif mode == "v" then
          vim.api.nvim_feedkeys("w", "n", true)
        end
      end
      keymap.set({ "n", "v" }, "sw", smart_word_select, { noremap = true, silent = true, desc = "Инкрементальное выделение слов" })

      local function buffer_replace()
        local ok, mb = pcall(require, "minibuffer")
        if not ok then
          vim.notify("minibuffer unavailable", vim.log.levels.ERROR)
          return
        end
        local default = vim.fn.expand("<cword>")
        if default == nil then default = "" end
        mb.prompt({
          title = "Replace in buffer",
          default = default,
          hint = "Шаг 1/2: что заменить (literal)",
          on_submit = function(from)
            if not from or from == "" then return end
            mb.prompt({
              title = "Replace with",
              default = "",
              allow_empty = true,
              hint = "Шаг 2/2: на что заменить",
              on_submit = function(to)
                local pat = "\\V" .. vim.fn.escape(from, "/\\")
                local rep = tostring(to or ""):gsub("\\", "\\\\"):gsub("&", "\\&"):gsub("~", "\\~")
                local ok_cmd, err = pcall(vim.cmd, "%s/" .. pat .. "/" .. rep .. "/g")
                if not ok_cmd then
                  vim.notify("Replace error: " .. tostring(err), vim.log.levels.ERROR)
                else
                  vim.notify("Replaced: " .. from .. " → " .. tostring(to or ""))
                end
              end,
            })
          end,
        })
      end

      keymap.set("n", "<leader>r", buffer_replace, { noremap = true, silent = true, desc = "Replace in buffer (prompt)" })
    end)()
  '';
}
