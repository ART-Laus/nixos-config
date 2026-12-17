{ ... }:
{
  home.file.".config/nvim/lua/notes/parser.lua".text = ''
-- notes/parser.lua — parse markdown links/headings (compat + new syntax).
local M = {}

local function is_url(s)
  return type(s) == "string" and s:match("^%a[%w+.-]*://") ~= nil
end

M.is_url = is_url

local function inline_code_ranges(line)
  local ranges = {}
  local i = 1
  while i <= #line do
    local s, e = line:find("`+", i)
    if not s then break end
    local ticks = line:sub(s, e)
    local s2, e2 = line:find(ticks, e + 1, true)
    if s2 then
      ranges[#ranges + 1] = { s = s, e = e2 }
      i = e2 + 1
    else
      i = e + 1
    end
  end
  return ranges
end

local function in_ranges(ranges, s, e)
  e = e or s
  for _, r in ipairs(ranges) do
    if s <= r.e and e >= r.s then return true end
  end
  return false
end

local function covered_by(out, s, e)
  for _, l in ipairs(out) do
    if s <= l.col_end and e >= l.col_start then return true end
  end
  return false
end

-- Find links in a line. Returns list of {type, col_start, col_end, text, target, raw}
function M.links_in_line(line)
  local out = {}
  if type(line) ~= "string" or line == "" then return out end
  line = line:gsub("\r$", "")

  local code = inline_code_ranges(line)

  local function add(item)
    if not in_ranges(code, item.col_start, item.col_end) and not covered_by(out, item.col_start, item.col_end) then
      out[#out + 1] = item
    end
  end

  -- New syntax: [[Title][addr]] (optionally ! prefix for embed/image)
  local i = 1
  while i <= #line do
    local s1, e1, bang, title, addr = line:find("(!?)%[%[([^%]]*)%]%[([^%]]+)%]%]", i)
    if not s1 then break end
    add({
      type = bang == "!" and "new_embed" or "new",
      col_start = s1,
      col_end = e1,
      text = title,
      target = addr,
      raw = line:sub(s1, e1),
    })
    i = e1 + 1
  end

  -- Obsidian embeds: ![[...]]
  i = 1
  while i <= #line do
    local s1, e1, inner = line:find("!%[%[([^%]]+)%]%]", i)
    if not s1 then break end
    if not line:sub(s1, e1):find("%]%[", 1, true) then
      local target, alias = inner:match("^(.-)|(.+)$")
      target, alias = target or inner, alias or inner
      add({ type = "embed", col_start = s1, col_end = e1, text = alias, target = target, raw = line:sub(s1, e1) })
    end
    i = e1 + 1
  end

  -- Obsidian wikilinks: [[...]]
  i = 1
  while i <= #line do
    local s1, e1, inner = line:find("%[%[([^%]]+)%]%]", i)
    if not s1 then break end
    local raw = line:sub(s1, e1)
    local prev = s1 > 1 and line:sub(s1 - 1, s1 - 1) or ""
    if prev ~= "!" and not raw:find("%]%[", 1, true) then
      local target, alias = inner:match("^(.-)|(.+)$")
      target, alias = target or inner, alias or inner
      add({ type = "wiki", col_start = s1, col_end = e1, text = alias, target = target, raw = raw })
    end
    i = e1 + 1
  end

  -- Markdown links/images: !?[text](target) with balanced parentheses
  i = 1
  while i <= #line do
    local open_b = line:find("[", i, true)
    if not open_b then break end
    local bang = (open_b > 1 and line:sub(open_b - 1, open_b - 1) == "!")
    local s1 = bang and (open_b - 1) or open_b
    if in_ranges(code, s1, open_b) or covered_by(out, s1, open_b) then
      i = open_b + 1
    else
      local close_b = line:find("]", open_b + 1, true)
      if close_b and line:sub(close_b + 1, close_b + 1) == "(" then
        local text = line:sub(open_b + 1, close_b - 1)
        if not text:find("[", 1, true) then
          local p = close_b + 2
          local depth = 1
          local close_p = nil
          while p <= #line do
            local ch = line:sub(p, p)
            if ch == "\\" then
              p = p + 2
            elseif ch == "(" then
              depth = depth + 1
              p = p + 1
            elseif ch == ")" then
              depth = depth - 1
              if depth == 0 then
                close_p = p
                break
              end
              p = p + 1
            else
              p = p + 1
            end
          end
          if close_p and close_p > close_b + 2 then
            local target = line:sub(close_b + 2, close_p - 1)
            add({
              type = bang and "md_image" or "md",
              col_start = s1,
              col_end = close_p,
              text = text,
              target = target,
              raw = line:sub(s1, close_p),
            })
            i = close_p + 1
          else
            i = open_b + 1
          end
        else
          i = open_b + 1
        end
      else
        i = open_b + 1
      end
    end
  end

  -- Bare URLs (simple)
  i = 1
  while i <= #line do
    local s1, e1, url = line:find("(%a[%w+.-]*://[^%s%])>\"']+)", i)
    if not s1 then break end
    add({ type = "url", col_start = s1, col_end = e1, text = url, target = url, raw = url })
    i = e1 + 1
  end

  table.sort(out, function(a, b) return a.col_start < b.col_start end)
  return out
end

function M.headings(lines)
  local out = {}
  local in_code = false
  local fence_char, fence_len = nil, 0
  for i, raw_line in ipairs(lines or {}) do
    local line = raw_line:gsub("\r$", "")
    local ticks = line:match("^%s*(`+)")
    local tildes = not ticks and line:match("^%s*(~+)") or nil
    local f = ticks or tildes
    if f and #f >= 3 then
      local ch = f:sub(1, 1)
      if not in_code then
        in_code, fence_char, fence_len = true, ch, #f
      elseif ch == fence_char and #f >= fence_len and line:match("^%s*" .. ch .. "+%s*$") then
        in_code, fence_char, fence_len = false, nil, 0
      end
    elseif not in_code then
      local hashes, text = line:match("^(#+)%s+(.+)$")
      if hashes and #hashes <= 6 then
        text = text:gsub("%s+#*%s*$", "")
        out[#out + 1] = { line = i, level = #hashes, text = text }
      end
    end
  end
  return out
end

function M.link_at_col(line, col0)
  -- col0 is 0-based byte col
  local col1 = col0 + 1
  for _, l in ipairs(M.links_in_line(line)) do
    if col1 >= l.col_start and col1 <= l.col_end then return l end
  end
  return nil
end

return M

'';
}
