# neovim_environment/minibuffer/actions.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/actions.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/actions.lua".text = ''
-- minibuffer/actions.lua — действия над выбранным результатом.
-- Каждая функция возвращает замыкание (state, entry), которое контроллер
-- вызывает уже после закрытия интерфейса и восстановления окна.

local M = {}

local function focus_origin(state)
  local win = state.origin_win
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_set_current_win, win)
  end
end

--- Открыть файл (опционально — на строке/колонке).
function M.edit_file(path, lnum, col)
  return function(state)
    focus_origin(state)
    local st = (vim.uv or vim.loop).fs_stat(path)
    if st and st.type == "directory" then
      local ok_d, dired = pcall(require, "dired")
      if ok_d and dired and dired.open then
        dired.open(path)
        return
      end
      pcall(vim.cmd, "edit " .. vim.fn.fnameescape(path))
      return
    end
    local old_hidden = vim.o.hidden
    vim.o.hidden = true
    local ok, err = pcall(vim.cmd, "edit " .. vim.fn.fnameescape(path))
    vim.o.hidden = old_hidden
    if not ok then
      vim.notify("minibuffer: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    if lnum then
      local last = vim.api.nvim_buf_line_count(0)
      lnum = math.max(1, math.min(lnum, last))
      local line = vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false)[1] or ""
      local c = math.max(0, math.min((col or 1) - 1, math.max(0, #line - 1)))
      pcall(vim.api.nvim_win_set_cursor, 0, { lnum, c })
      pcall(vim.cmd, "normal! zz")
    end
  end
end

--- Переключить текущий буфер.
function M.open_buffer(bufnr)
  return function(state)
    focus_origin(state)
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      pcall(vim.api.nvim_set_current_buf, bufnr)
    end
  end
end

--- Открыть справку по тегу.
function M.open_help(tag)
  return function(state)
    focus_origin(state)
    local ok, err = pcall(vim.cmd, "help " .. vim.fn.fnameescape(tag))
    if not ok then
      vim.notify("minibuffer: " .. tostring(err), vim.log.levels.ERROR)
    end
  end
end

--- Перейти к строке текущего буфера.
function M.goto_line(lnum)
  return function(state)
    focus_origin(state)
    local last = vim.api.nvim_buf_line_count(0)
    lnum = math.max(1, math.min(lnum or 1, last))
    pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
    pcall(vim.cmd, "normal! zz")
  end
end

--- Выполнить сочетание клавиш из списка keymaps.
function M.feed_keys(lhs)
  return function()
    local keys = vim.api.nvim_replace_termcodes(lhs, true, false, true)
    vim.api.nvim_feedkeys(keys, "m", false)
  end
end

return M
'';
}
