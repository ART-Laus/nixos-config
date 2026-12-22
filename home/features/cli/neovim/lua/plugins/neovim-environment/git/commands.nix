# neovim_environment/git/commands.nix — команды и глобальные клавиши.
{ ... }:
{
  home.file.".config/nvim/lua/git/commands.lua".text = ''
-- git/commands.lua — :Git, :GitStatus и глобальная клавиша.

local config = require("git.config")

local M = {}

function M.register_global_keymaps(_ctrl)
  local km = config.global_keymaps or {}
  if km.status then
    vim.keymap.set("n", km.status, "<cmd>Git<CR>", {
      noremap = true,
      silent = true,
      desc = "Git: status (Magit-like)",
    })
  end
end

function M.setup(ctrl)
  vim.api.nvim_create_user_command("Git", function(opts)
    local arg = vim.trim(opts.args or "")
    if arg == "" or arg == "status" then
      ctrl.open()
    elseif arg == "refresh" then
      local st = ctrl.get_state()
      if st then ctrl.refresh(st.buf) else ctrl.open() end
    elseif arg == "close" then
      ctrl.close()
    else
      -- convenience: `:Git log` etc open status then run action
      ctrl.open()
      local st = ctrl.get_state()
      if st then
        local actions = require("git.actions")
        if arg == "log" then actions.log(ctrl, st)
        elseif arg == "push" then actions.push(ctrl, st)
        elseif arg == "pull" then actions.pull(ctrl, st)
        elseif arg == "stash" then actions.stash(ctrl, st)
        elseif arg == "branch" then actions.branch(ctrl, st)
        else
          vim.notify("Git: unknown subcommand: " .. arg, vim.log.levels.WARN)
        end
      end
    end
  end, {
    nargs = "?",
    complete = function()
      return { "status", "refresh", "close", "log", "push", "pull", "stash", "branch" }
    end,
    desc = "Git status (Magit-like)",
  })

  vim.api.nvim_create_user_command("GitStatus", function()
    ctrl.open()
  end, { desc = "Git status (Magit-like)" })

  M.register_global_keymaps(ctrl)
end

return M
'';
}
