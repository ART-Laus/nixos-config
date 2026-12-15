-- RED/GREEN smoke for Dired 1:1 query-replace / raw isearch enhancements.
local gen = os.getenv("GEN")
assert(gen, "GEN env var required")
local lua = gen .. "/home-files/.config/nvim/lua"
local base = lua .. "/dired"

package.path = lua .. "/?.lua;" .. lua .. "/?/init.lua;" .. package.path

local failures = {}
local function check(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print("PASS", name)
  else
    print("FAIL", name, tostring(err))
    failures[#failures + 1] = name
  end
end

check("state.reveal_entry exists", function()
  local dstate = require("dired.state")
  assert(type(dstate.reveal_entry) == "function", "reveal_entry not implemented")
end)

check("isearch searches raw entries", function()
  local f = io.open(base .. "/search.lua", "r")
  assert(f, "search.lua not found")
  local text = f:read("*a")
  f:close()
  local start = text:find("function M.isearch", 1, true)
  assert(start, "M.isearch not found")
  local finish = text:find("\nfunction M.isearch_repeat", start, true) or #text
  local body = text:sub(start, finish)
  assert(body:find("raw_entries", 1, true), "isearch body does not reference raw_entries")
end)

check("query-replace has full key set", function()
  local f = io.open(base .. "/search.lua", "r")
  assert(f, "search.lua not found")
  local text = f:read("*a")
  f:close()
  local start = text:find("local function run_replace_session", 1, true)
  assert(start, "run_replace_session not found")
  local finish = text:find("\nfunction M.undo_last_replace", start, true) or #text
  local body = text:sub(start, finish)
  for _, key in ipairs({ '["y"]', '["n"]', '["!"]', '["a"]', '["s"]', '["e"]', '["l"]', '["q"]', '["<C-r>"]' }) do
    assert(body:find(key, 1, true), "missing key " .. key)
  end
end)

if #failures > 0 then
  print("DIRED_1_1_SMOKE_FAILED " .. #failures)
  os.exit(1)
end
print("DIRED_1_1_SMOKE_PASSED")
