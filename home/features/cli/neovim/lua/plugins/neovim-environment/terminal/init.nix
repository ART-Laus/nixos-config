# neovim_environment/terminal/init.nix — контроллер терминала (нижний сплит).
{ ... }:
{
  home.file.".config/nvim/lua/terminal/init.lua".text = ''
-- terminal/init.lua — простой терминал в нижнем сплите текущего окна.
-- Не создаёт новый "рабочий" буфер для редактирования: открывает терминальный
-- буфер в split снизу и переиспользует его.

local config = require("terminal.config")

local M = {}

local state = {
  buf = nil,
  win = nil,
  last_win = nil,
}

local function is_valid_buf(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function is_valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function is_term_buf(buf)
  return is_valid_buf(buf) and vim.bo[buf].buftype == "terminal"
end

local function current_file_dir()
  local name = vim.api.nvim_buf_get_name(0)
  if name == "" or name:match("^%w+://") then
    return vim.fn.getcwd()
  end
  local dir = vim.fn.fnamemodify(name, ":p:h")
  if dir == "" then return vim.fn.getcwd() end
  return dir
end

local function term_cwd()
  if config.use_cwd then
    return vim.fn.getcwd()
  end
  return current_file_dir()
end

local function apply_win_opts(win)
  if not is_valid_win(win) then return end
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].winfixheight = true
  vim.wo[win].spell = false
end

local function find_term_window()
  if is_valid_win(state.win) and vim.api.nvim_win_get_buf(state.win) == state.buf then
    return state.win
  end
  if not is_valid_buf(state.buf) then return nil end
  local wins = vim.fn.win_findbuf(state.buf)
  for _, w in ipairs(wins) do
    if is_valid_win(w) then
      state.win = w
      return w
    end
  end
  return nil
end

local function focus_origin()
  if is_valid_win(state.last_win) then
    pcall(vim.api.nvim_set_current_win, state.last_win)
    return
  end
  -- fallback: pick any non-terminal window
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].buftype ~= "terminal" then
      pcall(vim.api.nvim_set_current_win, w)
      return
    end
  end
end

function M.is_open()
  return find_term_window() ~= nil
end

function M.close()
  local win = find_term_window()
  if win then
    pcall(vim.api.nvim_win_close, win, true)
  end
  state.win = nil
end

function M.open(opts)
  opts = opts or {}
  local existing = find_term_window()
  if existing then
    if not opts.focus then
      return existing
    end
    vim.api.nvim_set_current_win(existing)
    if opts.insert then vim.cmd("startinsert") end
    return existing
  end

  local cur = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_get_current_buf()
  if vim.bo[cur_buf].buftype ~= "terminal" then
    state.last_win = cur
  end

  local height = tonumber(opts.height or config.height) or 12
  local pos = opts.position or config.position or "belowright"
  vim.cmd(string.format("%s %dsplit", pos, height))
  local win = vim.api.nvim_get_current_win()
  state.win = win

  local function spawn(buf_win)
    local cwd = opts.cwd or term_cwd()
    local cmd = opts.cmd or config.shell or vim.o.shell
    vim.cmd("enew")
    local buf = vim.api.nvim_get_current_buf()
    state.buf = buf
    vim.bo[buf].buflisted = false
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "terminal"

    local ok, job = pcall(vim.fn.termopen, cmd, { cwd = cwd })
    if not ok then
      vim.notify("Terminal: failed to start: " .. tostring(job), vim.log.levels.ERROR, { title = "Terminal" })
      pcall(vim.api.nvim_win_close, buf_win, true)
      state.buf = nil
      return nil
    end

    vim.api.nvim_create_autocmd("TermClose", {
      buffer = buf,
      callback = function()
        if not is_valid_buf(buf) then return end
        vim.b[buf].terminal_job_exited = true
      end,
    })
    return buf
  end

  if is_term_buf(state.buf) and not vim.b[state.buf].terminal_job_exited then
    vim.api.nvim_win_set_buf(win, state.buf)
  else
    if is_valid_buf(state.buf) and vim.b[state.buf].terminal_job_exited then
      pcall(vim.api.nvim_buf_delete, state.buf, { force = true })
      state.buf = nil
    end
    local buf = spawn(win)
    if not buf then return nil end
  end

  apply_win_opts(win)
  vim.cmd("resize " .. tostring(height))

  if opts.insert ~= false then
    vim.cmd("startinsert")
  end
  return win
end

function M.toggle(opts)
  opts = opts or {}
  if M.is_open() then
    -- If we're already in the terminal, close and return focus.
    local cur = vim.api.nvim_get_current_win()
    local term_win = find_term_window()
    if cur == term_win then
      M.close()
      focus_origin()
      return
    end
    -- If terminal is open but unfocused, focus it.
    if term_win then
      vim.api.nvim_set_current_win(term_win)
      vim.cmd("startinsert")
      return
    end
  end
  M.open({ insert = true })
end

-- Open a fresh terminal (kills old buffer) when command/cwd must differ.
function M.open_new(opts)
  opts = opts or {}
  if is_valid_buf(state.buf) then
    local wins = vim.fn.win_findbuf(state.buf)
    for _, w in ipairs(wins) do pcall(vim.api.nvim_win_close, w, true) end
    pcall(vim.api.nvim_buf_delete, state.buf, { force = true })
  end
  state.buf, state.win = nil, nil
  return M.open(opts)
end

function M.setup()
  require("terminal.commands").setup(M)

  -- QoL: Esc leaves terminal-mode to normal-mode; <leader>t still toggles.
  vim.api.nvim_create_autocmd("TermOpen", {
    group = vim.api.nvim_create_augroup("NeovimEnvironmentTerminal", { clear = true }),
    callback = function(ev)
      local buf = ev.buf
      vim.bo[buf].buflisted = false
      vim.keymap.set("t", "<Esc>", [[<C-\><C-n>]], { buffer = buf, silent = true, desc = "Terminal: normal mode" })
      vim.keymap.set("t", "<C-h>", [[<C-\><C-n><C-w>h]], { buffer = buf, silent = true })
      vim.keymap.set("t", "<C-j>", [[<C-\><C-n><C-w>j]], { buffer = buf, silent = true })
      vim.keymap.set("t", "<C-k>", [[<C-\><C-n><C-w>k]], { buffer = buf, silent = true })
      vim.keymap.set("t", "<C-l>", [[<C-\><C-n><C-w>l]], { buffer = buf, silent = true })
    end,
  })
end

return M
'';
}
