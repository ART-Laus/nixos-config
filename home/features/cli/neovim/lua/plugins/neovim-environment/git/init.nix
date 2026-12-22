# neovim_environment/git/init.nix — контроллер состояния и буферов Git.
{ ... }:
{
  home.file.".config/nvim/lua/git/init.lua".text = ''
-- git/init.lua — контроллер Git status (Magit-like).

local config = require("git.config")
local repo = require("git.repo")
local ui = require("git.ui")
local actions = require("git.actions")

local M = {}

local states = {}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Git" })
end

local function map(buf, keys, fn, modes)
  if keys == nil then return end
  local list = type(keys) == "table" and keys or { keys }
  modes = modes or { "n" }
  for _, lhs in ipairs(list) do
    for _, mode in ipairs(modes) do
      vim.keymap.set(mode, lhs, fn, { buffer = buf, nowait = true, silent = true })
    end
  end
end

local function bind(buf)
  local km = config.keymaps
  local function S(fn)
    return function()
      local st = states[buf]
      if st then fn(M, st) end
    end
  end
  local function A(name, ...)
    local args = { ... }
    return S(function(ctrl, st)
      local fn = actions[name]
      if fn then fn(ctrl, st, table.unpack(args)) end
    end)
  end

  map(buf, km.refresh, S(function(c, s) c.refresh(s.buf) end))
  map(buf, km.quit, S(function(c, s) c.close(s.buf) end))
  map(buf, km.help, function() actions.help() end)

  map(buf, km.next, A("move", 1))
  map(buf, km.prev, A("move", -1))
  map(buf, km.next_section, A("next_section"))
  map(buf, km.prev_section, A("prev_section"))

  map(buf, km.stage, A("stage"))
  map(buf, km.unstage, A("unstage"))
  map(buf, km.stage_all, A("stage_all"))
  map(buf, km.unstage_all, A("unstage_all"))
  map(buf, km.discard, A("discard"))

  map(buf, km.commit, A("commit", false))
  map(buf, km.amend, A("commit", true))
  map(buf, km.push, A("push"))
  map(buf, km.pull, A("pull"))
  map(buf, km.branch, A("branch"))
  map(buf, km.log, A("log"))
  map(buf, km.stash, A("stash"))
  map(buf, km.stash_pop, A("stash_pop"))

  map(buf, km.enter, A("visit", "edit"))
  map(buf, km.vsplit, A("visit", "vsplit"))
  map(buf, km.tab, A("visit", "tab"))
  map(buf, km.toggle_inline_diff, A("toggle_inline_diff"))
end

function M.is_active(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  return states[buf] ~= nil
end

function M.get_state(buf)
  return states[buf or vim.api.nvim_get_current_buf()]
end

function M.close(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local st = states[buf]
  if not st then return end
  local wins = vim.fn.win_findbuf(buf)
  if #wins > 0 then
    -- try to go to previous window/buffer
    pcall(vim.api.nvim_win_close, wins[1], true)
  end
  if vim.api.nvim_buf_is_valid(buf) then
    states[buf] = nil
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

function M.refresh(buf)
  local st = states[buf or vim.api.nvim_get_current_buf()]
  if not st then return end
  local status, err = repo.status(st.root)
  if not status then
    notify(err or "git status failed", vim.log.levels.ERROR)
    return
  end
  st.status = status
  ui.render(st)
  -- keep cursor on a sensible line
  local win = vim.fn.bufwinid(st.buf)
  if win ~= -1 then
    local cur = vim.api.nvim_win_get_cursor(win)
    local total = vim.api.nvim_buf_line_count(st.buf)
    if cur[1] > total then cur[1] = math.max(1, total) end
    pcall(vim.api.nvim_win_set_cursor, win, cur)
  end
end

local function find_existing(root)
  for buf, st in pairs(states) do
    if st.root == root and vim.api.nvim_buf_is_valid(buf) then
      return buf, st
    end
  end
  return nil, nil
end

function M.open(path)
  local cwd = path
  if not cwd or cwd == "" then
    local name = vim.api.nvim_buf_get_name(0)
    if name ~= "" and not name:match("^git://") then
      cwd = vim.fn.fnamemodify(name, ":p:h")
    else
      cwd = vim.fn.getcwd()
    end
  end
  local root = repo.root(cwd)
  if not root then
    notify("Not a git repository: " .. tostring(cwd), vim.log.levels.WARN)
    return
  end

  local existing_buf, _ = find_existing(root)
  if existing_buf then
    local win = vim.fn.bufwinid(existing_buf)
    if win ~= -1 then
      vim.api.nvim_set_current_win(win)
    else
      vim.api.nvim_set_current_buf(existing_buf)
    end
    M.refresh(existing_buf)
    return
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "gitstatus"
  vim.bo[buf].modifiable = false
  pcall(vim.api.nvim_buf_set_name, buf, "git://status/" .. vim.fn.fnamemodify(root, ":t"))

  local st = {
    buf = buf,
    root = root,
    status = nil,
    line_info = {},
  }
  states[buf] = st

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      states[buf] = nil
    end,
  })

  bind(buf)
  vim.api.nvim_set_current_buf(buf)
  ui.apply_winopts(vim.api.nvim_get_current_win())
  M.refresh(buf)

  -- place cursor on first file/section
  local win = vim.api.nvim_get_current_win()
  for lnum = 1, vim.api.nvim_buf_line_count(buf) do
    local info = st.line_info[lnum]
    if info and (info.kind == "file" or info.kind == "section") then
      pcall(vim.api.nvim_win_set_cursor, win, { lnum, 0 })
      break
    end
  end
end

function M.setup()
  require("git.commands").setup(M)
end

return M
'';
}
