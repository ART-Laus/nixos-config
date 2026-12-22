# neovim_environment/terminal/commands.nix — команды и глобальные клавиши.
{ ... }:
{
  home.file.".config/nvim/lua/terminal/commands.lua".text = ''
-- terminal/commands.lua — :Terminal / :TermToggle и клавиши.

local config = require("terminal.config")

local M = {}

function M.register_global_keymaps(_ctrl)
  local km = config.global_keymaps or {}
  if km.toggle and km.toggle ~= "" then
    vim.keymap.set({ "n", "t" }, km.toggle, function()
      require("terminal").toggle()
    end, { noremap = true, silent = true, desc = "Terminal: toggle (bottom split)" })
  end
  if km.toggle_alt and km.toggle_alt ~= "" then
    vim.keymap.set({ "n", "t" }, km.toggle_alt, function()
      require("terminal").toggle()
    end, { noremap = true, silent = true, desc = "Terminal: toggle (bottom split)" })
  end
end

function M.setup(ctrl)
  vim.api.nvim_create_user_command("Terminal", function(opts)
    local arg = vim.trim(opts.args or "")
    if arg == "" then
      ctrl.toggle()
    elseif arg == "open" then
      ctrl.open({ insert = true })
    elseif arg == "close" then
      ctrl.close()
    elseif arg == "new" then
      ctrl.open_new({ insert = true })
    else
      -- :Terminal <cmd...>
      ctrl.open_new({ cmd = opts.args, insert = true })
    end
  end, {
    nargs = "*",
    complete = function()
      return { "open", "close", "new" }
    end,
    desc = "Terminal (bottom split)",
  })

  vim.api.nvim_create_user_command("TermToggle", function()
    ctrl.toggle()
  end, { desc = "Terminal: toggle (bottom split)" })

  M.register_global_keymaps(ctrl)
end

return M
'';
}
