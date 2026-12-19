# neovim_environment/dired/commands.nix — команды, глобальные клавиши и замена netrw.
{ ... }:
{
  home.file.".config/nvim/lua/dired/commands.lua".text = ''
-- dired/commands.lua — :Dired, <leader>e, - и перехват каталогов (замена netrw).

local config = require("dired.config")
local fs = require("dired.fs")

local M = {}

local function open_current_or_cwd(ctrl)
  local st = ctrl.get_state()
  if st and st.dir then
    ctrl.open(st.dir)
    return
  end
  local name = vim.api.nvim_buf_get_name(0)
  if name ~= "" and not name:match("^dired://") and fs.exists(name) then
    ctrl.open(name)
  else
    ctrl.open(vim.fn.getcwd())
  end
end

function M.register_global_keymaps(_)
  if config.global_keymaps.open then
    vim.keymap.set("n", config.global_keymaps.open, "<cmd>Dired<CR>", {
      noremap = true,
      silent = true,
      desc = "Dired: open directory",
    })
  end

  if config.global_keymaps.parent then
    vim.keymap.set("n", config.global_keymaps.parent, "<cmd>Dired<CR>", {
      noremap = true,
      silent = true,
      desc = "Dired: open current directory",
    })
  end
end

function M.setup(ctrl)
  vim.api.nvim_create_user_command("Dired", function(opts)
    local arg = (opts.args or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if arg ~= "" then
      ctrl.open(arg)
    else
      open_current_or_cwd(ctrl)
    end
  end, {
    nargs = "?",
    complete = "dir",
    desc = "Open Dired file manager",
  })

  M.register_global_keymaps(ctrl)

  local group = vim.api.nvim_create_augroup("DiredReplaceNetrw", { clear = true })

  local function maybe_intercept(buf)
    if not (buf and vim.api.nvim_buf_is_valid(buf)) then
      return
    end
    if vim.bo[buf].filetype == "dired" then
      return
    end
    local name = vim.api.nvim_buf_get_name(buf)
    if name == "" or name:match("^dired://") then
      return
    end
    if vim.fn.isdirectory(name) == 1 then
      ctrl.open(name, { replace_buf = buf })
    end
  end

  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function(ev)
      maybe_intercept(ev.buf)
    end,
  })

  local launch_dir = vim.fn.getcwd()
  vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    once = true,
    callback = function()
      local buf = vim.api.nvim_get_current_buf()
      -- При обычном запуске заменяем только пустой стартовый буфер.
      if vim.fn.argc() == 0 and #vim.api.nvim_list_uis() > 0
        and not vim.tbl_contains(vim.v.argv, "-") and vim.v.this_session == ""
        and vim.api.nvim_buf_get_name(buf) == "" and vim.bo.buftype == ""
        and vim.bo.filetype == "" and not vim.bo.modified
        and vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_get_current_line() == "" then
        ctrl.open(launch_dir, { replace_buf = buf })
      else
        maybe_intercept(buf)
      end
    end,
  })
end

return M
'';
}
