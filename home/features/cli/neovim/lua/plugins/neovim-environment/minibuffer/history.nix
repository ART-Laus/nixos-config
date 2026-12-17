# neovim_environment/minibuffer/history.nix — раздельная история запросов по категориям.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/history.lua".text = ''
-- minibuffer/history.lua — независимые истории запросов по категориям.
-- Каждая категория хранится отдельно и никогда не смешивается с другими.

local M = {}

local MAX_ITEMS = 100
local store = nil

local function history_path()
  return vim.fn.stdpath("state") .. "/minibuffer_history.json"
end

local function load_store()
  if store ~= nil then
    return store
  end
  store = {}
  local path = history_path()
  local ok, lines = pcall(vim.fn.readfile, path)
  if ok and type(lines) == "table" and #lines > 0 then
    local ok_dec, data = pcall(vim.json.decode, table.concat(lines, "\n"))
    if ok_dec and type(data) == "table" then
      for cat, list in pairs(data) do
        if type(cat) == "string" and type(list) == "table" then
          local clean = {}
          for _, v in ipairs(list) do
            if type(v) == "string" and v ~= "" then
              clean[#clean + 1] = v
            end
          end
          store[cat] = clean
        end
      end
    end
  end
  return store
end

local function save_store()
  if not store then
    return
  end
  local path = history_path()
  pcall(vim.fn.mkdir, vim.fn.fnamemodify(path, ":h"), "p")
  local ok_enc, raw = pcall(vim.json.encode, store)
  if ok_enc and type(raw) == "string" then
    pcall(vim.fn.writefile, { raw }, path)
  end
end

--- Вернуть список запросов категории (новые первыми).
function M.list(category)
  if not category or category == "" then
    return {}
  end
  local s = load_store()
  local src = s[category] or {}
  local out = {}
  for i = 1, #src do
    out[i] = src[i]
  end
  return out
end

--- Вернуть последний запрос категории или nil.
function M.last(category)
  local list = M.list(category)
  return list[1]
end

--- Добавить запрос в категорию (дедупликация с поднятием наверх).
function M.push(category, value)
  if not category or category == "" then
    return
  end
  value = tostring(value or "")
  if value == "" then
    return
  end
  local s = load_store()
  local list = s[category] or {}
  local next_list = { value }
  for _, existing in ipairs(list) do
    if existing ~= value and #next_list < MAX_ITEMS then
      next_list[#next_list + 1] = existing
    end
  end
  s[category] = next_list
  save_store()
end

--- Очистить историю одной категории.
function M.clear(category)
  if not category or category == "" then
    return
  end
  local s = load_store()
  s[category] = nil
  save_store()
end

--- Список известных категорий.
function M.categories()
  local s = load_store()
  local cats = {}
  for k in pairs(s) do
    cats[#cats + 1] = k
  end
  table.sort(cats)
  return cats
end

return M
'';
}
