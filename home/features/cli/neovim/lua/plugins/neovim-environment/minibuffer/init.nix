# neovim_environment/minibuffer/init.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/init.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/init.lua".text = ''
-- minibuffer/init.lua — контроллер: состояние, открытие/закрытие,
-- фильтрация, выбор, переключение режимов/областей, восстановление окна.

local M = {}

local ui = require("minibuffer.ui")
local input = require("minibuffer.input")
local providers = require("minibuffer.providers")
local scopes = require("minibuffer.scopes")
local config = require("minibuffer.config")
local history = require("minibuffer.history")

M.history = history

local state = {
  active = false,
  id = 0,
  sel = 1,
  offset = 1,
  items = {},
  raw = {},
  jobs = {},
  query = "",
}

local function notify(msg, level)
  vim.notify("minibuffer: " .. msg, level or vim.log.levels.WARN)
end

--- Отменить все фоновые процессы и сделать их результаты недействительными.
local function cancel_jobs(state)
  state.load_token = (state.load_token or 0) + 1
  state.grep_token = (state.grep_token or 0) + 1
  state.grep_job = nil
  for job in pairs(state.jobs or {}) do
    pcall(job.kill, job, 15)
  end
  state.jobs = {}
end

--- Запустить загрузку текущего провайдера с новым токеном.
local function start_load(state)
  local provider = state.provider
  if not provider then
    return
  end
  state.load_token = (state.load_token or 0) + 1
  local token = state.load_token
  provider.load(state, function(entries, err)
    vim.schedule(function()
      if not state.active or state.closing or state.load_token ~= token then
        return
      end
      if err then
        state.raw = {}
        state.status = err
        M.refilter()
        return
      end
      state.raw = entries or {}
      if not (provider.keep_status and provider.initial_status) then
        state.status = nil
      end
      M.refilter()
    end)
  end)
end

--- Точка входа: настройка и регистрация команд/клавиш.
function M.setup(opts)
  scopes.capture_launch()
  if opts then
    local merged = vim.tbl_deep_extend("force", config, opts)
    for k in pairs(config) do
      config[k] = nil
    end
    for k, v in pairs(merged) do
      config[k] = v
    end
  end
  require("minibuffer.commands").register(M)
end

function M.is_active()
  return state.active
end

--- Только для диагностики и автоматических тестов.
function M._state()
  return state
end

function M.move(delta)
  if not state.active then
    return
  end
  local n = #state.items
  if n == 0 then
    return
  end
  state.sel = ((state.sel - 1 + delta) % n) + 1
  ui.render(state)
end

function M.refilter()
  if not state.active then
    return
  end
  local provider = state.provider
  local raw = state.raw or {}
  if provider and provider.filter == false then
    state.items = raw
  else
    state.items = providers.filter(raw, state.query, config.max_filtered)
  end
  local n = #state.items
  if n == 0 then
    state.sel, state.offset = 1, 1
  elseif state.sel > n then
    state.sel = n
  end
  ui.layout(state)
  ui.render(state)
end

function M.on_query(query)
  if query ~= state.query then
    state.sel, state.offset = 1, 1
  end
  state.query = query
  local provider = state.provider
  if provider and provider.on_query then
    provider.on_query(state, query)
  else
    M.refilter()
  end
end

--- Закрыть интерфейс и вернуть исходный контекст.
function M.close(opts)
  if not state.active then
    return
  end
  local cancel_cb = (not (opts and opts.submitted)) and state.on_cancel_cb or nil
  local cancel_api = state.prompt_api
  state.active = false
  state.closing = true

  cancel_jobs(state)

  input.detach(state)
  pcall(vim.cmd, "stopinsert")

  local origin = state.origin_win
  ui.close(state)

  if origin and vim.api.nvim_win_is_valid(origin) then
    pcall(vim.api.nvim_set_current_win, origin)
  end

  state.closing = false
  state.provider = nil
  state.provider_name = nil
  state.scope = nil
  state.clipboard_entries = nil
  state.raw, state.items = {}, {}
  state.query = ""
  state.prompt_mode = nil
  state.prompt_only = false
  state.hint = nil
  state.status = nil
  state.counter_text = nil
  state.prompt_keymaps = nil
  state.choice_keys = nil
  state.history_open = false
  state.history_cat = nil
  state.history_idx = 0
  state.history_draft = ""
  state.on_history = nil
  state.on_toggle_history = nil
  state.on_cancel_cb = nil
  state.prompt_api = nil

  if cancel_cb then
    vim.schedule(function()
      pcall(cancel_cb, cancel_api)
    end)
  end
end

--- Выбрать текущий результат. Специальные элементы (режимы, каталоги)
--- обрабатываются без закрытия интерфейса.
function M.select()
  if not state.active then
    return
  end
  local provider = state.provider
  if not provider then
    return
  end

  if provider.direct then
    local direct = provider.direct(state)
    if direct then
      if direct.kind == "directory" then
        M.use_directory(direct.path)
        return
      end
      local origin_win, origin_buf = state.origin_win, state.origin_buf
      M.close()
      vim.schedule(function()
        local ok, err = pcall(
          provider.action,
          { origin_win = origin_win, origin_buf = origin_buf },
          { data = { path = direct.path } }
        )
        if not ok then
          notify(tostring(err), vim.log.levels.ERROR)
        end
      end)
      return
    end
  end

  local entry = state.items[state.sel]
  if not entry then
    return
  end

  local data = entry.data or {}
  if data.provider then
    -- Выбор в палитре команд начинает новый поиск с чистого запроса.
    local opts = { clear_query = true }
    if data.scope_id then
      opts.scope = scopes.make(data.scope_id, { bufnr = state.origin_buf })
    end
    M.switch(data.provider, opts)
    return
  end
  if data.dir and data.path then
    M.use_directory(data.path)
    return
  end

  local origin_win, origin_buf = state.origin_win, state.origin_buf
  M.close()

  if provider.action then
    vim.schedule(function()
      local ok, err = pcall(
        provider.action,
        { origin_win = origin_win, origin_buf = origin_buf },
        entry
      )
      if not ok then
        notify(tostring(err), vim.log.levels.ERROR)
      end
    end)
  end
end

local function reset_session_view(provider)
  if provider.title_fn then
    return provider.title_fn(state)
  end
  return provider.title
end

--- Открыть Minibuffer с указанным источником.
-- name: string provider name, or inline provider table {title, load, action, ...}
function M.open(name, opts)
  local provider
  local provider_name
  if type(name) == "table" then
    provider = name
    provider_name = name.name or name.title or "_inline"
    opts = opts or {}
  else
    provider_name = name
    provider = providers.get(name)
  end
  if not provider then
    notify("неизвестный источник: " .. tostring(provider_name))
    return
  end

  if state.active then
    M.close()
  end

  state.id = state.id + 1
  state.active = true
  state.closing = false
  state.ignore_change = false
  state.prompt_mode = nil
  state.prompt_only = false
  state.hint = nil
  state.counter_text = nil
  state.prompt_keymaps = nil
  state.choice_keys = nil
  state.history_open = false
  state.on_cancel_cb = nil
  state.prompt_api = nil
  state.provider = provider
  state.provider_name = provider_name
  state.sel, state.offset = 1, 1
  state.items, state.raw = {}, {}
  state.query = ""
  state.clipboard_entries = nil

  state.origin_win = vim.api.nvim_get_current_win()
  state.origin_buf = vim.api.nvim_get_current_buf()
  state.origin_tab = vim.api.nvim_get_current_tabpage()

  state.scope = opts and opts.scope
    and scopes.resolve(opts.scope, state.origin_buf)
    or scopes.make(config.files.default_scope, { bufnr = state.origin_buf })
  state.title = (opts and opts.title) or reset_session_view(provider)
  state.status = provider.initial_status

  cancel_jobs(state)
  state.jobs = {}

  state.refilter = M.refilter
  state.on_query = M.on_query
  state.on_move = M.move
  state.on_select = M.select
  state.on_close = M.close
  state.switch_provider = M.switch
  state.set_scope_id = M.set_scope_id
  state.cycle_scope = M.cycle_scope
  state.use_directory = M.use_directory
  state.use_file = M.use_file
  state.use_entries = M.use_entries
  state.track_job = function(job, add)
    if not job then
      return
    end
    state.jobs = state.jobs or {}
    if add then
      state.jobs[job] = true
    else
      state.jobs[job] = nil
    end
  end

  ui.open(state)
  input.set_query(state, "")
  input.attach(state)
  ui.set_title(state, state.title)
  ui.render(state)

  start_load(state)
end

--- Открыть источник и сразу подставить запрос (например, слово под курсором
--- для Grep — аналог бывшего Telescope grep_string).
function M.open_with_query(name, query)
  M.open(name)
  if not state.active then
    return
  end
  query = tostring(query or "")
  if query == "" then
    return
  end
  input.set_query(state, query)
  M.on_query(query)
end

--- Переключить режим, не закрывая интерфейс. Запрос и позиция курсора
--- в строке ввода сохраняются (если не передан clear_query).
function M.switch(name, opts)
  local provider = providers.get(name)
  if not provider then
    notify("неизвестный источник: " .. tostring(name))
    return
  end
  if not state.active then
    M.open(name, opts)
    return
  end

  opts = opts or {}
  state.query = input.get_query(state)
  cancel_jobs(state)

  -- Палитра команд — навигационное меню: показываем её целиком.
  local clear_query = opts.clear_query or name == "commands"
  if clear_query then
    state.query = ""
  end

  state.provider = provider
  state.provider_name = name
  state.sel, state.offset = 1, 1
  state.raw, state.items = {}, {}
  state.status = provider.initial_status
  if opts.scope then
    state.scope = scopes.resolve(opts.scope, state.origin_buf)
  end
  if clear_query then
    input.set_query(state, "")
  end
  state.title = reset_session_view(provider)
  ui.set_title(state, state.title)

  if provider.on_query then
    if state.query ~= "" then
      provider.on_query(state, state.query)
    else
      M.refilter()
    end
  else
    start_load(state)
  end
end

--- Переключить область поиска (Project/Launch/Home/Filesystem/Custom).
function M.set_scope(scope)
  if not state.active then
    return
  end
  local provider = state.provider
  if not provider then
    return
  end
  if state.provider_name ~= "files" and state.provider_name ~= "grep" then
    notify("область поиска используется в Find Files и Grep", vim.log.levels.INFO)
    return
  end

  cancel_jobs(state)
  state.scope = scopes.resolve(scope, state.origin_buf)
  state.raw, state.items = {}, {}
  state.sel, state.offset = 1, 1
  state.status = provider.initial_status
  state.title = reset_session_view(provider)
  ui.set_title(state, state.title)

  if provider.on_query then
    if state.query ~= "" then
      provider.on_query(state, state.query)
    else
      M.refilter()
    end
  else
    start_load(state)
  end
end

function M.set_scope_id(id)
  M.set_scope(scopes.make(id, { bufnr = state.origin_buf }))
end

function M.cycle_scope(delta)
  local current = state.scope and state.scope.id or "project"
  M.set_scope_id(scopes.cycle(current, delta or 1))
end

--- Использовать каталог (например, из clipboard) как область поиска.
function M.use_directory(path)
  if not state.active then
    return
  end
  local scope
  if path == "/" then
    scope = scopes.make("filesystem")
  else
    scope = scopes.make("custom", { root = path })
  end
  if state.provider_name ~= "files" then
    M.switch("files", { scope = scope, clear_query = true })
  else
    M.set_scope(scope)
  end
  notify("Find Files [Custom]: " .. path, vim.log.levels.INFO)
end

--- Вставить один файл в строку ввода; Enter откроет его (direct path).
function M.use_file(path)
  if not state.active then
    return
  end
  if state.provider_name ~= "files" then
    M.switch("files", { clear_query = true })
  end
  input.set_query(state, path)
  M.on_query(path)
  notify("Enter откроет: " .. path, vim.log.levels.INFO)
end

--- Безопасно показать несколько элементов clipboard в отдельном списке.
function M.use_entries(entries)
  if not state.active then
    return
  end
  local list = {}
  for _, item in ipairs(entries or {}) do
    if item.exists then
      local is_dir = item.type == "directory"
      list[#list + 1] = {
        value = item.path,
        display = (is_dir and "[dir] " or "[file] ") .. vim.fn.fnamemodify(item.path, ":~"),
        data = { path = item.path, dir = is_dir },
      }
    end
  end
  if #list == 0 then
    notify("в clipboard нет доступных файлов", vim.log.levels.WARN)
    return
  end
  state.clipboard_entries = list
  M.switch("clipboard", { clear_query = true })
  notify(#list .. " элемент(ов) из clipboard", vim.log.levels.INFO)
end

local function make_prompt_api(session_id)
  local function alive()
    return state.active and not state.closing and state.id == session_id
  end
  return {
    is_active = alive,
    get_query = function()
      return alive() and input.get_query(state) or ""
    end,
    set_query = function(text)
      if not alive() then
        return
      end
      input.set_query(state, text or "")
      state.query = text or ""
    end,
    set_title = function(title)
      if not alive() then
        return
      end
      ui.set_title(state, title or "")
    end,
    set_status = function(text)
      if not alive() then
        return
      end
      state.status = text
      ui.layout(state)
      ui.render(state)
    end,
    set_hint = function(text)
      if not alive() then
        return
      end
      state.hint = text
      ui.layout(state)
      ui.render(state)
    end,
    set_counter = function(text)
      if not alive() then
        return
      end
      state.counter_text = text
      ui.render_counter(state)
    end,
    set_prompt_text = function(text)
      if not alive() then
        return
      end
      local buf = state.prompt_buf
      if buf and vim.api.nvim_buf_is_valid(buf) then
        state.ignore_change = true
        vim.bo[buf].modifiable = true
        local lines = vim.split(tostring(text or ""), "\n", { plain = true })
        if #lines == 0 then lines = { "" } end
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        if state.prompt_mode == "choice" then
          vim.bo[buf].modifiable = false
        end
        state.ignore_change = false
      end
    end,
    close = function(submitted)
      if alive() then
        M.close({ submitted = submitted ~= false })
      end
    end,
  }
end

--- Универсальный режим ввода в Minibuffer (без встроенной логики поиска).
--- Любой компонент (например Dired) передаёт заголовок, подсказку, категорию
--- истории и колбэки on_change / on_submit / on_cancel / keymaps.
function M.prompt(opts)
  opts = opts or {}
  if state.active then
    M.close({ submitted = true })
  end

  state.id = state.id + 1
  local session_id = state.id
  local api = make_prompt_api(session_id)

  state.active = true
  state.closing = false
  state.ignore_change = false
  state.prompt_mode = "prompt"
  state.prompt_only = true
  state.provider = nil
  state.provider_name = nil
  state.scope = nil
  state.sel, state.offset = 1, 1
  state.items, state.raw = {}, {}
  state.query = tostring(opts.default or "")
  state.title = opts.title or "Input"
  state.hint = opts.hint
  state.status = opts.status
  state.counter_text = opts.counter
  state.history_cat = opts.category
  state.history_open = false
  state.history_idx = 0
  state.history_draft = state.query
  state.on_cancel_cb = opts.on_cancel
  state.prompt_api = api

  state.origin_win = vim.api.nvim_get_current_win()
  state.origin_buf = vim.api.nvim_get_current_buf()
  state.origin_tab = vim.api.nvim_get_current_tabpage()

  cancel_jobs(state)
  state.jobs = {}

  local function close_history_picker()
    state.history_open = false
    state.items = {}
    state.sel, state.offset = 1, 1
    ui.layout(state)
    ui.render(state)
  end

  local function open_history_picker()
    local list = history.list(state.history_cat)
    if #list == 0 then
      api.set_status("История категории пуста")
      return
    end
    local items = {}
    for _, v in ipairs(list) do
      items[#items + 1] = { value = v, display = v }
    end
    state.history_open = true
    state.items = items
    state.sel, state.offset = 1, 1
    ui.layout(state)
    ui.render(state)
  end

  state.on_toggle_history = function()
    if state.history_open then
      close_history_picker()
    else
      open_history_picker()
    end
  end

  state.on_history = function(delta)
    if not state.history_cat then
      return
    end
    local list = history.list(state.history_cat)
    if #list == 0 then
      return
    end
    if state.history_idx == 0 then
      state.history_draft = input.get_query(state)
    end
    local next_idx = state.history_idx + delta
    if next_idx < 0 then
      next_idx = 0
    elseif next_idx > #list then
      next_idx = #list
    end
    state.history_idx = next_idx
    local value = next_idx == 0 and state.history_draft or list[next_idx]
    input.set_query(state, value)
    state.query = value
    if opts.on_change then
      opts.on_change(value, api)
    end
  end

  state.on_move = function(delta)
    if state.history_open then
      M.move(delta)
    elseif opts.on_move then
      opts.on_move(delta, api)
    elseif state.history_cat then
      state.on_history(-delta)
    end
  end

  state.on_query = function(q)
    state.query = q
    state.history_idx = 0
    if state.history_open then
      local list = history.list(state.history_cat)
      local filtered = {}
      local needle = q:lower()
      for _, v in ipairs(list) do
        if needle == "" or v:lower():find(needle, 1, true) then
          filtered[#filtered + 1] = { value = v, display = v }
        end
      end
      state.items = filtered
      state.sel, state.offset = 1, 1
      ui.layout(state)
      ui.render(state)
      return
    end
    if opts.on_change then
      opts.on_change(q, api)
    end
  end

  state.on_select = function()
    if state.history_open then
      local entry = state.items[state.sel]
      close_history_picker()
      if entry and entry.value then
        input.set_query(state, entry.value)
        state.query = entry.value
        if opts.on_change then
          opts.on_change(entry.value, api)
        end
      end
      return
    end
    local q = input.get_query(state)
    if q == "" and not opts.allow_empty then
      api.set_status("Пустой запрос")
      return
    end
    if q ~= "" and state.history_cat then
      history.push(state.history_cat, q)
    end
    if not opts.keep_open_on_submit then
      M.close({ submitted = true })
    end
    if opts.on_submit then
      vim.schedule(function()
        opts.on_submit(q, api)
      end)
    end
  end

  state.on_close = function()
    if state.history_open then
      close_history_picker()
      return
    end
    M.close({ submitted = false })
  end

  state.prompt_keymaps = {}
  for lhs, fn in pairs(opts.keymaps or {}) do
    local handler = fn
    state.prompt_keymaps[lhs] = function()
      handler(input.get_query(state), api)
    end
  end

  ui.open(state)
  input.set_query(state, state.query)
  input.attach(state)
  ui.set_title(state, state.title)
  ui.render(state)
  if opts.on_change and opts.trigger_initial_change and state.query ~= "" then
    opts.on_change(state.query, api)
  end
  return api
end

--- Универсальная панель одноклавишного выбора/подтверждения в Minibuffer
--- (например, пошаговая замена y/n/!/a/s/q или подтверждение удаления).
function M.choice(opts)
  opts = opts or {}
  if state.active then
    M.close({ submitted = true })
  end

  state.id = state.id + 1
  local session_id = state.id
  local api = make_prompt_api(session_id)

  state.active = true
  state.closing = false
  state.ignore_change = false
  state.prompt_mode = "choice"
  state.prompt_only = true
  state.provider = nil
  state.provider_name = nil
  state.scope = nil
  state.sel, state.offset = 1, 1
  state.items, state.raw = {}, {}
  state.query = ""
  state.title = opts.title or "Confirm"
  state.hint = opts.hint
  state.status = opts.status
  state.counter_text = opts.counter
  state.on_cancel_cb = opts.on_cancel
  state.prompt_api = api

  state.origin_win = vim.api.nvim_get_current_win()
  state.origin_buf = vim.api.nvim_get_current_buf()
  state.origin_tab = vim.api.nvim_get_current_tabpage()

  cancel_jobs(state)
  state.jobs = {}

  state.on_close = function()
    M.close({ submitted = false })
  end
  state.choice_keys = {}
  for lhs, fn in pairs(opts.keys or {}) do
    local handler = fn
    state.choice_keys[lhs] = function()
      handler(api)
    end
  end

  ui.open(state)
  api.set_prompt_text(opts.prompt_text or "")
  input.attach(state)
  ui.set_title(state, state.title)
  ui.render(state)
  return api
end

--- Выбор элемента из истории указанной категории через Minibuffer.
function M.pick_history(category, opts)
  opts = opts or {}
  local list = history.list(category)
  if #list == 0 then
    M.message(opts.title or "History", "История пуста", vim.log.levels.INFO)
    return
  end

  if state.active then
    M.close({ submitted = true })
  end

  state.id = state.id + 1
  local session_id = state.id
  local api = make_prompt_api(session_id)

  local all_items = {}
  for _, v in ipairs(list) do
    all_items[#all_items + 1] = { value = v, display = v }
  end

  state.active = true
  state.closing = false
  state.ignore_change = false
  state.prompt_mode = "prompt"
  state.prompt_only = false
  state.provider = nil
  state.provider_name = nil
  state.scope = nil
  state.sel, state.offset = 1, 1
  state.raw = all_items
  state.items = all_items
  state.query = ""
  state.title = opts.title or ("History [" .. tostring(category) .. "]")
  state.hint = opts.hint or "Enter: выполнить | <M-e>: редактировать | Esc: отмена"
  state.status = nil
  state.counter_text = nil
  state.history_open = false
  state.on_cancel_cb = opts.on_cancel
  state.prompt_api = api

  state.origin_win = vim.api.nvim_get_current_win()
  state.origin_buf = vim.api.nvim_get_current_buf()
  state.origin_tab = vim.api.nvim_get_current_tabpage()

  cancel_jobs(state)
  state.jobs = {}

  state.on_move = M.move
  state.on_query = function(q)
    state.query = q
    local needle = q:lower()
    local filtered = {}
    for _, item in ipairs(state.raw) do
      if needle == "" or item.value:lower():find(needle, 1, true) then
        filtered[#filtered + 1] = item
      end
    end
    state.items = filtered
    state.sel, state.offset = 1, 1
    ui.layout(state)
    ui.render(state)
  end

  state.on_select = function()
    local entry = state.items[state.sel]
    M.close({ submitted = true })
    if entry and entry.value and opts.on_select then
      vim.schedule(function()
        opts.on_select(entry.value)
      end)
    end
  end

  state.on_close = function()
    M.close({ submitted = false })
  end

  state.prompt_keymaps = {}
  if opts.on_edit then
    state.prompt_keymaps["<M-e>"] = function()
      local entry = state.items[state.sel]
      M.close({ submitted = true })
      if entry and entry.value then
        vim.schedule(function()
          opts.on_edit(entry.value)
        end)
      end
    end
  end

  ui.open(state)
  input.set_query(state, "")
  input.attach(state)
  ui.set_title(state, state.title)
  ui.render(state)
end

--- Сообщение/статус от Minibuffer (без навязывания отдельного окна).
function M.message(title, text, level)
  local prefix = (title and title ~= "") and (title .. ": ") or "minibuffer: "
  vim.notify(prefix .. tostring(text or ""), level or vim.log.levels.INFO)
end

return M
'';
}
