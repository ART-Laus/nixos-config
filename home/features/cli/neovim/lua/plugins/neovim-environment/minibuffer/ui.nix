# neovim_environment/minibuffer/ui.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/ui.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/ui.lua".text = ''
-- minibuffer/ui.lua — визуальный слой.
-- Три бесшовных floating-окна, прижатых к нижней границе редактора:
--   [ список результатов ]
--   [ title ][ строка ввода ]
-- Без рамок, без статуслайнов, фон прозрачный (winhighlight ссылается на
-- highlight-группы темы, а не на NormalFloat).

local M = {}

local ns = vim.api.nvim_create_namespace("minibuffer")

local function hlexpr(...)
  local parts = {}
  for _, p in ipairs({ ... }) do
    if p then
      parts[#parts + 1] = p
    end
  end
  return table.concat(parts, ",")
end

local function scratch_buf(label)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].undolevels = -1
  vim.bo[buf].modifiable = true
  vim.bo[buf].filetype = "minibuffer"
  pcall(vim.api.nvim_buf_set_name, buf, string.format("minibuffer://%s/%d", label, buf))
  return buf
end

local function open_float(buf, opts)
  local win = vim.api.nvim_open_win(buf, opts.enter == true, {
    relative = "editor",
    row = opts.row,
    col = opts.col,
    width = math.max(1, opts.width),
    height = math.max(1, opts.height),
    style = "minimal",
    border = "none",
    focusable = opts.focusable ~= false,
    zindex = opts.zindex or 100,
    noautocmd = true,
  })
  vim.wo[win].wrap = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].cursorline = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].spell = false
  vim.wo[win].list = false
  vim.wo[win].winbar = ""
  vim.wo[win].statusline = ""
  vim.wo[win].scrolloff = 0
  vim.wo[win].sidescrolloff = 0
  vim.wo[win].winhighlight = opts.winhighlight
  return win
end

local function max_list_height()
  return math.max(1, math.min(require("minibuffer.config").height, vim.o.lines - 4))
end

--- Создать окна и буферы сессии.
function M.open(state)
  state.list_buf = scratch_buf("list")
  state.prompt_buf = scratch_buf("prompt")
  state.title_buf = scratch_buf("title")

  vim.bo[state.list_buf].modifiable = false

  state.list_win = open_float(state.list_buf, {
    enter = false,
    row = 0,
    col = 0,
    width = vim.o.columns,
    height = 1,
    focusable = false,
    zindex = 100,
    winhighlight = hlexpr(
      "Normal:MinibufferNormal",
      "NormalNC:MinibufferNormal",
      "EndOfBuffer:MinibufferNormal"
    ),
  })

  state.title_win = open_float(state.title_buf, {
    enter = false,
    row = 0,
    col = 0,
    width = 1,
    height = 1,
    focusable = false,
    zindex = 101,
    winhighlight = hlexpr(
      "Normal:MinibufferTitle",
      "NormalNC:MinibufferTitle",
      "EndOfBuffer:MinibufferTitle"
    ),
  })

  state.prompt_win = open_float(state.prompt_buf, {
    enter = true,
    row = 0,
    col = 0,
    width = 1,
    height = 1,
    focusable = true,
    zindex = 101,
    winhighlight = hlexpr(
      "Normal:MinibufferInput",
      "NormalNC:MinibufferInput",
      "EndOfBuffer:MinibufferInput",
      "CursorLine:MinibufferInput",
      "Search:MinibufferMatch",
      "IncSearch:MinibufferMatch"
    ),
  })

  M.layout(state)
end

local function ensure_list_win(state)
  if state.list_win and vim.api.nvim_win_is_valid(state.list_win) then
    return state.list_win
  end
  if not (state.list_buf and vim.api.nvim_buf_is_valid(state.list_buf)) then
    state.list_buf = scratch_buf("list")
    vim.bo[state.list_buf].modifiable = false
  end
  state.list_win = open_float(state.list_buf, {
    enter = false,
    row = 0,
    col = 0,
    width = vim.o.columns,
    height = 1,
    focusable = false,
    zindex = 100,
    winhighlight = hlexpr(
      "Normal:MinibufferNormal",
      "NormalNC:MinibufferNormal",
      "EndOfBuffer:MinibufferNormal"
    ),
  })
  return state.list_win
end

--- Пересчитать геометрию (при открытии, смене провайдера, VimResized).
function M.layout(state)
  if not (state.prompt_win and vim.api.nvim_win_is_valid(state.prompt_win)) then
    return
  end

  local cols = vim.o.columns
  local prompt_row = vim.o.lines - 1

  local max_h = max_list_height()
  local items = state.items or {}
  local has_hint = (state.status and state.status ~= "") or (state.hint and state.hint ~= "")
  local show_list = (not state.prompt_only) or (#items > 0) or has_hint
  local list_h = 1
  if #items > 0 then
    list_h = math.max(1, math.min(#items, max_h))
  end

  local title_text = (state.title or "Minibuffer") .. ": "
  local title_w = vim.fn.strdisplaywidth(title_text)

  local has_title = title_w > 0 and title_w < cols - 4
  if not has_title then
    title_w = 0
  end

  if has_title then
    if not (state.title_win and vim.api.nvim_win_is_valid(state.title_win)) then
      if not (state.title_buf and vim.api.nvim_buf_is_valid(state.title_buf)) then
        state.title_buf = scratch_buf("title")
        vim.api.nvim_buf_set_lines(state.title_buf, 0, -1, false, { title_text })
        vim.bo[state.title_buf].modifiable = false
      end
      state.title_win = open_float(state.title_buf, {
        enter = false,
        row = prompt_row,
        col = 0,
        width = title_w,
        height = 1,
        focusable = false,
        zindex = 101,
        winhighlight = hlexpr(
          "Normal:MinibufferTitle",
          "NormalNC:MinibufferTitle",
          "EndOfBuffer:MinibufferTitle"
        ),
      })
    end
    vim.api.nvim_win_set_config(state.title_win, {
      relative = "editor",
      row = prompt_row,
      col = 0,
      width = title_w,
      height = 1,
    })
    vim.api.nvim_win_set_config(state.prompt_win, {
      relative = "editor",
      row = prompt_row,
      col = title_w,
      width = cols - title_w,
      height = 1,
    })
  else
    if state.title_win and vim.api.nvim_win_is_valid(state.title_win) then
      pcall(vim.api.nvim_win_close, state.title_win, true)
      state.title_win = nil
    end
    vim.api.nvim_win_set_config(state.prompt_win, {
      relative = "editor",
      row = prompt_row,
      col = 0,
      width = cols,
      height = 1,
    })
  end

  if show_list then
    ensure_list_win(state)
    vim.api.nvim_win_set_config(state.list_win, {
      relative = "editor",
      row = prompt_row - list_h,
      col = 0,
      width = cols,
      height = list_h,
    })
  elseif state.list_win and vim.api.nvim_win_is_valid(state.list_win) then
    pcall(vim.api.nvim_win_close, state.list_win, true)
    state.list_win = nil
  end
end

--- Отрисовать список и счётчик. Не трогает содержимое строки ввода.
function M.render(state)
  local buf = state.list_buf
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end

  local win_h = 1
  if state.list_win and vim.api.nvim_win_is_valid(state.list_win) then
    win_h = vim.api.nvim_win_get_height(state.list_win)
  end

  local entries = state.items or {}
  local total = #entries
  local sel = math.max(1, math.min(state.sel or 1, math.max(total, 1)))

  local offset = state.offset or 1
  if sel < offset then
    offset = sel
  end
  if sel > offset + win_h - 1 then
    offset = sel - win_h + 1
  end
  offset = math.max(1, math.min(offset, math.max(1, total - win_h + 1)))
  state.offset = offset

  local lines = {}
  local marks = {}

  if total == 0 then
    if state.prompt_only then
      lines[1] = state.status or state.hint or ""
    else
      lines[1] = state.status or "No matches"
    end
    marks[#marks + 1] = { 0, 0, -1, "MinibufferDim" }
  else
    for i = offset, math.min(offset + win_h - 1, total) do
      local e = entries[i]
      local marked = (i == sel)
      local prefix = marked and "> " or (e.current and "\226\151\143 " or "  ") -- 227 151 143 = ●
      local line = prefix .. (e.display or e.value or "")
      local row = #lines
      lines[#lines + 1] = line

      if marked then
        marks[#marks + 1] = { row, 0, -1, "MinibufferSelection" }
      end

      if e.dim_prefix and e.dim_prefix > 0 then
        marks[#marks + 1] = { row, #prefix, #prefix + e.dim_prefix, "MinibufferDim" }
      end

      local positions = e.positions or {}
      local base = #prefix + (e.match_offset or 0)
      for _, pos in ipairs(positions) do
        local start_col = base + pos - 1
        local end_col = math.min(start_col + 1, #line)
        if start_col < #line then
          marks[#marks + 1] = { row, start_col, end_col, "MinibufferMatch" }
        end
      end
    end
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

  for _, m in ipairs(marks) do
    local row, start_col, end_col, group = m[1], m[2], m[3], m[4]
    if end_col == -1 then
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, start_col, {
        line_hl_group = group,
        hl_eol = false,
      })
    else
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, start_col, {
        end_col = end_col,
        hl_group = group,
      })
    end
  end

  M.render_counter(state)
end

--- Счётчик "sel/total" или пользовательский статус справа в строке ввода.
function M.render_counter(state)
  local buf = state.prompt_buf
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local text = state.counter_text
  if not text or text == "" then
    local total = #(state.items or {})
    if total == 0 then
      return
    end
    text = string.format("%d/%d", state.sel or 1, total)
  end
  pcall(vim.api.nvim_buf_set_extmark, buf, ns, 0, 0, {
    virt_text = { { text, "MinibufferCounter" } },
    virt_text_pos = "right_align",
    hl_eol = false,
  })
end

--- Обновить текст заголовка (без пересоздания окна).
function M.set_title(state, title)
  state.title = title
  if state.title_buf and vim.api.nvim_buf_is_valid(state.title_buf) then
    vim.bo[state.title_buf].modifiable = true
    vim.api.nvim_buf_set_lines(state.title_buf, 0, -1, false, { title .. ": " })
    vim.bo[state.title_buf].modifiable = false
  end
  M.layout(state)
end

function M.close(state)
  if state.list_win and vim.api.nvim_win_is_valid(state.list_win) then
    pcall(vim.api.nvim_win_close, state.list_win, true)
  end
  if state.title_win and vim.api.nvim_win_is_valid(state.title_win) then
    pcall(vim.api.nvim_win_close, state.title_win, true)
  end
  if state.prompt_win and vim.api.nvim_win_is_valid(state.prompt_win) then
    pcall(vim.api.nvim_win_close, state.prompt_win, true)
  end

  for _, key in ipairs({ "list_buf", "title_buf", "prompt_buf" }) do
    local buf = state[key]
    if buf and vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
    state[key] = nil
  end

  state.list_win, state.title_win, state.prompt_win = nil, nil, nil
end

return M
'';
}
