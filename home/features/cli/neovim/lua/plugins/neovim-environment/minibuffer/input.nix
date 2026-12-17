# neovim_environment/minibuffer/input.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/input.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/input.lua".text = ''
-- minibuffer/input.lua — обработка ввода и клавиатуры.

local M = {}

local cfg = require("minibuffer.config")
local clipboard = require("minibuffer.clipboard")

local function prompt_line(state)
  if not (state.prompt_buf and vim.api.nvim_buf_is_valid(state.prompt_buf)) then
    return ""
  end
  return vim.api.nvim_buf_get_lines(state.prompt_buf, 0, -1, false)[1] or ""
end

function M.get_query(state)
  return prompt_line(state)
end

--- Установить текст запроса, не порождая рекурсивный TextChangedI.
function M.set_query(state, text)
  if not (state.prompt_buf and vim.api.nvim_buf_is_valid(state.prompt_buf)) then
    return
  end
  state.ignore_change = true
  vim.bo[state.prompt_buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.prompt_buf, 0, -1, false, { text or "" })
  local win = state.prompt_win
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_set_cursor, win, { 1, #(text or "") })
  end
  state.ignore_change = false
end

function M.clear(state)
  M.set_query(state, "")
  if state.on_query then
    state.on_query("")
  end
end

function M.home(state)
  if state.prompt_win and vim.api.nvim_win_is_valid(state.prompt_win) then
    pcall(vim.api.nvim_win_set_cursor, state.prompt_win, { 1, 0 })
  end
end

function M.finish(state)
  if state.prompt_win and vim.api.nvim_win_is_valid(state.prompt_win) then
    local line = prompt_line(state)
    pcall(vim.api.nvim_win_set_cursor, state.prompt_win, { 1, #line })
  end
end

--- Вставить текст в позицию курсора в строке ввода (без исполнения).
function M.insert(state, text)
  if not (state.prompt_buf and vim.api.nvim_buf_is_valid(state.prompt_buf)) then
    return
  end
  text = tostring(text or ""):gsub("\r\n", " "):gsub("[\r\n]", " ")
  if text == "" then
    return
  end
  local line = prompt_line(state)
  local win = state.prompt_win
  local col = #line
  if win and vim.api.nvim_win_is_valid(win) then
    col = vim.api.nvim_win_get_cursor(win)[2]
  end
  col = math.max(0, math.min(col, #line))
  local new = line:sub(1, col) .. text .. line:sub(col + 1)

  state.ignore_change = true
  vim.bo[state.prompt_buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.prompt_buf, 0, -1, false, { new })
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_set_cursor, win, { 1, col + #text })
  end
  state.ignore_change = false

  if state.on_query then
    state.on_query(new)
  end
end

local function handle_paths(state, res)
  local files, dirs, missing, other = {}, {}, {}, {}
  for _, item in ipairs(res.entries or {}) do
    if item.type == "file" or item.type == "link" then
      files[#files + 1] = item
    elseif item.type == "directory" then
      dirs[#dirs + 1] = item
    elseif item.type == "missing" then
      missing[#missing + 1] = item
    else
      other[#other + 1] = item
    end
  end

  local existing = #files + #dirs + #other
  if existing == 0 and #missing > 0 then
    M.insert(state, res.text or missing[1].path)
    vim.notify("minibuffer: путь не существует: " .. missing[1].path, vim.log.levels.WARN)
    return
  end

  if existing == 1 and #dirs == 1 then
    if state.use_directory then
      state.use_directory(dirs[1].path)
    end
    return
  end

  if existing == 1 and #files == 1 then
    if state.use_file then
      state.use_file(files[1].path)
    end
    return
  end

  local list = {}
  for _, group in ipairs({ files, dirs, other }) do
    for _, item in ipairs(group) do
      list[#list + 1] = item
    end
  end

  if #missing > 0 then
    vim.notify(
      "minibuffer: " .. #missing .. " путь(ей) не найден(о) и пропущен(о)",
      vim.log.levels.WARN
    )
  end

  if #list == 1 then
    if list[1].type == "directory" then
      if state.use_directory then
        state.use_directory(list[1].path)
      end
    elseif state.use_file then
      state.use_file(list[1].path)
    end
    return
  end

  if #list > 1 and state.use_entries then
    state.use_entries(list)
  end
end

--- Вставить системный clipboard: текст, файл, каталог или несколько путей.
function M.paste(state)
  if not state.active or state.closing then
    return
  end
  clipboard.read(function(res)
    if not state.active or state.closing then
      return
    end
    res = res or { kind = "error", message = "clipboard: пустой ответ" }
    if res.kind == "error" then
      vim.notify("minibuffer: " .. (res.message or "clipboard недоступен"), vim.log.levels.ERROR)
      return
    end
    if res.kind == "empty" then
      vim.notify("minibuffer: clipboard пуст", vim.log.levels.WARN)
      return
    end
    if res.kind == "text" then
      M.insert(state, res.text)
      return
    end
    if res.kind == "paths" then
      handle_paths(state, res)
    end
  end)
end

local function map(state, modes, lhs, fn)
  vim.keymap.set(modes, lhs, fn, {
    buffer = state.prompt_buf,
    silent = true,
    nowait = true,
    desc = "Minibuffer",
  })
end

--- Навесить клавиши и autocmds на сессию.
function M.attach(state)
  local km = cfg.keymaps

  if state.prompt_mode == "choice" then
    vim.bo[state.prompt_buf].modifiable = false
    map(state, { "n" }, km.close, function()
      if state.on_close then
        state.on_close()
      end
    end)
    map(state, { "n" }, km.cancel, function()
      if state.on_close then
        state.on_close()
      end
    end)
    for lhs, fn in pairs(state.choice_keys or {}) do
      local key_fn = fn
      map(state, { "n" }, lhs, function()
        if state.active and not state.closing then
          key_fn()
        end
      end)
    end

    local group = vim.api.nvim_create_augroup("MinibufferInput" .. state.id, { clear = true })
    state.augroup = group
    vim.api.nvim_create_autocmd({ "BufLeave" }, {
      group = group,
      buffer = state.prompt_buf,
      callback = function()
        if state.active and not state.closing then
          vim.schedule(function()
            if state.active and not state.closing and state.on_close then
              state.on_close()
            end
          end)
        end
      end,
    })
    vim.api.nvim_create_autocmd("VimResized", {
      group = group,
      callback = function()
        if not state.active then
          return
        end
        local ui = require("minibuffer.ui")
        ui.layout(state)
        ui.render(state)
      end,
    })
    pcall(vim.cmd, "stopinsert")
    return
  end

  map(state, { "i", "n" }, km.next, function()
    if state.on_move then
      state.on_move(1)
    end
  end)
  map(state, { "i", "n" }, km.prev, function()
    if state.on_move then
      state.on_move(-1)
    end
  end)
  map(state, { "i", "n" }, km.select, function()
    if state.on_select then
      state.on_select()
    end
  end)
  map(state, { "i", "n" }, km.close, function()
    if state.on_close then
      state.on_close()
    end
  end)
  map(state, { "i", "n" }, km.cancel, function()
    if state.on_close then
      state.on_close()
    end
  end)
  map(state, { "i", "n" }, km.clear, function()
    M.clear(state)
  end)
  map(state, { "i", "n" }, km.home, function()
    M.home(state)
  end)
  map(state, { "i", "n" }, km.finish, function()
    M.finish(state)
  end)

  if km.paste and km.paste ~= "" then
    map(state, { "n" }, km.paste, function()
      M.paste(state)
    end)
  end
  if km.paste_insert and km.paste_insert ~= "" then
    map(state, { "i" }, km.paste_insert, function()
      M.paste(state)
    end)
  end
  if km.paste_insert_alt and km.paste_insert_alt ~= "" then
    map(state, { "i" }, km.paste_insert_alt, function()
      M.paste(state)
    end)
  end

  if state.prompt_mode == "prompt" then
    map(state, { "i", "n" }, "<Up>", function()
      if state.history_open and state.on_move then
        state.on_move(-1)
      elseif state.on_history then
        state.on_history(1)
      end
    end)
    map(state, { "i", "n" }, "<Down>", function()
      if state.history_open and state.on_move then
        state.on_move(1)
      elseif state.on_history then
        state.on_history(-1)
      end
    end)
    map(state, { "i", "n" }, "<M-h>", function()
      if state.on_toggle_history then
        state.on_toggle_history()
      end
    end)
    for lhs, fn in pairs(state.prompt_keymaps or {}) do
      local key_fn = fn
      map(state, { "i", "n" }, lhs, function()
        if state.active and not state.closing then
          key_fn()
        end
      end)
    end
  else
    -- Переключение режимов без закрытия Minibuffer.
    for name, lhs in pairs(km.modes or {}) do
      if lhs and lhs ~= "" then
        local mode = name
        map(state, { "i", "n" }, lhs, function()
          if state.switch_provider then
            state.switch_provider(mode)
          end
        end)
      end
    end

    -- Прямое переключение области поиска.
    for id, lhs in pairs(km.scopes or {}) do
      if lhs and lhs ~= "" then
        local scope_id = id
        map(state, { "i", "n" }, lhs, function()
          if state.set_scope_id then
            state.set_scope_id(scope_id)
          end
        end)
      end
    end

    -- Циклическое переключение области поиска.
    if km.scope_cycle and km.scope_cycle ~= "" then
      map(state, { "i", "n" }, km.scope_cycle, function()
        if state.cycle_scope then
          state.cycle_scope(1)
        end
      end)
    end
  end

  local group = vim.api.nvim_create_augroup("MinibufferInput" .. state.id, { clear = true })
  state.augroup = group

  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChangedP", "TextChanged" }, {
    group = group,
    buffer = state.prompt_buf,
    callback = function()
      if state.ignore_change or state.closing or not state.active then
        return
      end
      local query = prompt_line(state)
      vim.schedule(function()
        if state.active and not state.closing and state.on_query then
          state.on_query(query)
        end
      end)
    end,
  })

  vim.api.nvim_create_autocmd({ "BufLeave" }, {
    group = group,
    buffer = state.prompt_buf,
    callback = function()
      if state.active and not state.closing then
        vim.schedule(function()
          if state.active and not state.closing and state.on_close then
            state.on_close()
          end
        end)
      end
    end,
  })

  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      if not state.active then
        return
      end
      local ui = require("minibuffer.ui")
      ui.layout(state)
      ui.render(state)
    end,
  })

  vim.cmd("startinsert")
  -- В редких случаях (смена окна/буфера в момент открытия) startinsert
  -- применяется только после возврата в главный цикл.
  vim.schedule(function()
    if state.active and not state.closing and vim.api.nvim_get_mode().mode ~= "i" then
      pcall(vim.cmd, "startinsert")
    end
  end)
end

function M.detach(state)
  if state.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, state.augroup)
    state.augroup = nil
  end
end

return M
'';
}
