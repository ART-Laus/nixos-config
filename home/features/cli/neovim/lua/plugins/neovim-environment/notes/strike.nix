{ ... }:
{
  home.file.".config/nvim/lua/notes/strike.lua".text = ''
-- notes/strike.lua — safe strikethrough spans: ~~text~~, _text_, /text/.
--
-- Safety rules (must never touch paths, URLs, code, identifiers):
--   * fenced code blocks are skipped entirely (handled by spans_in_buffer)
--   * inline code spans, URLs, autolinks, HTML tags, markdown link
--     destinations and wiki/new links are masked out
--   * "/.../" requires word boundaries on both sides, no "/" inside, no "://"
--   * "_..._" requires non-word boundaries on both sides and no "_" inside
--   * spans are single-line and never overlap

local M = {}

local function is_word(c)
  return c ~= "" and c:match("[%w_]") ~= nil
end

local function is_space(c)
  return c == "" or c:match("%s") ~= nil
end

local function is_punct(c)
  return c ~= "" and c:match("%p") ~= nil
end

--- Regions of the line where markers must never be interpreted.
local function mask_regions(line)
  local masked = {}
  local function add(s, e)
    if s and e and e >= s then masked[#masked + 1] = { s = s, e = e } end
  end

  -- inline code spans
  local i = 1
  while true do
    local s, e = line:find("`+", i)
    if not s then break end
    local ticks = line:sub(s, e)
    local s2, e2 = line:find(ticks, e + 1, true)
    if s2 then
      add(s, e2)
      i = e2 + 1
    else
      i = e + 1
    end
  end

  -- URLs
  i = 1
  while true do
    local s, e = line:find("%a[%w+.-]*://[^%s%)%]>\"']+", i)
    if not s then break end
    add(s, e)
    i = e + 1
  end

  -- autolinks <...>
  i = 1
  while true do
    local s, e = line:find("<[^<>%s]+>", i)
    if not s then break end
    add(s, e)
    i = e + 1
  end

  -- markdown link destinations: ( ... ) after ]
  i = 1
  while true do
    local s, e = line:find("%]%(([^%)]*)%)", i)
    if not s then break end
    add(s + 1, e - 1)
    i = e + 1
  end

  -- new link syntax [[Title][addr]]
  i = 1
  while true do
    local s, e = line:find("%[%[[^%]]+%]%[[^%]]+%]%]", i)
    if not s then break end
    add(s, e)
    i = e + 1
  end

  -- wiki links / embeds [[...]]
  i = 1
  while true do
    local s, e = line:find("!?%[%[[^%]]+%]%]", i)
    if not s then break end
    add(s, e)
    i = e + 1
  end

  -- html tags
  i = 1
  while true do
    local s, e = line:find("</?%a[%w%-]*[^<>]*>", i)
    if not s then break end
    add(s, e)
    i = e + 1
  end

  return masked
end

local function in_masked(masked, pos)
  for _, m in ipairs(masked) do
    if pos >= m.s and pos <= m.e then return true end
  end
  return false
end

local function valid_span(line, marker, s, e, masked)
  local len = #marker
  local inner_s, inner_e = s + len, e - 1
  if inner_e < inner_s then return false end
  local inner = line:sub(inner_s, inner_e)
  if inner == "" then return false end
  if inner:match("^%s") or inner:match("%s$") then return false end
  if inner:find("[\r\n]") then return false end

  local left = s > 1 and line:sub(s - 1, s - 1) or ""
  local right = (e + 1 <= #line) and line:sub(e + 1, e + 1) or ""

  if marker == "_" then
    if is_word(left) or is_word(right) then return false end
    if inner:find("_", 1, true) then return false end
  elseif marker == "/" then
    if left == "/" or right == "/" then return false end
    if inner:find("/", 1, true) then return false end
    if inner:find("://", 1, true) then return false end
    if is_word(left) or is_word(right) then return false end
    if left ~= "" and not (is_space(left) or is_punct(left)) then return false end
    if right ~= "" and not (is_space(right) or is_punct(right)) then return false end
  else -- "~~"
    if inner:find("~", 1, true) then return false end
  end

  if in_masked(masked, s) or in_masked(masked, e) or in_masked(masked, inner_s) then
    return false
  end
  return true
end

local function find_marker_spans(line, marker, masked)
  local out = {}
  local len = #marker
  local i = 1
  while i <= #line do
    local s = line:find(marker, i, true)
    if not s then break end
    local e = line:find(marker, s + len, true)
    if not e then break end
    if valid_span(line, marker, s, e, masked) then
      out[#out + 1] = { s = s, e = e + len - 1, marker = marker, inner_s = s + len, inner_e = e - 1 }
      i = e + len
    else
      i = s + 1
    end
  end
  return out
end

--- All strikethrough spans of a single line (1-based byte columns).
function M.spans_in_line(line, opts)
  opts = opts or {}
  if type(line) ~= "string" or line == "" then return {} end
  local masked = mask_regions(line)
  local out = {}
  if opts.tilde ~= false then
    vim.list_extend(out, find_marker_spans(line, "~~", masked))
  end
  if opts.underscore ~= false then
    vim.list_extend(out, find_marker_spans(line, "_", masked))
  end
  if opts.slash ~= false then
    vim.list_extend(out, find_marker_spans(line, "/", masked))
  end
  table.sort(out, function(a, b)
    if a.s ~= b.s then return a.s < b.s end
    return a.e > b.e
  end)
  local res, last_e = {}, 0
  for _, sp in ipairs(out) do
    if sp.s > last_e then
      res[#res + 1] = sp
      last_e = sp.e
    end
  end
  return res
end

--- All spans of a buffer, skipping fenced code blocks.
function M.spans_in_buffer(lines, opts)
  local out = {}
  local in_fence, fence = false, nil
  for i, line in ipairs(lines or {}) do
    local f = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
    if f then
      if not in_fence then
        in_fence, fence = true, f:sub(1, 3)
      elseif f:sub(1, 3) == fence then
        in_fence, fence = false, nil
      end
    elseif not in_fence then
      for _, sp in ipairs(M.spans_in_line(line, opts)) do
        out[#out + 1] = {
          lnum = i, s = sp.s, e = sp.e, marker = sp.marker,
          inner_s = sp.inner_s, inner_e = sp.inner_e,
        }
      end
    end
  end
  return out
end

--- Span covering a 1-based byte column, if any.
function M.span_at(line, col1, opts)
  for _, sp in ipairs(M.spans_in_line(line, opts)) do
    if col1 >= sp.s and col1 <= sp.e then return sp end
  end
  return nil
end

--- Remove the span under the cursor; returns new line or nil.
function M.unwrap_at(line, col1, opts)
  local sp = M.span_at(line, col1, opts)
  if not sp then return nil end
  return line:sub(1, sp.s - 1) .. line:sub(sp.inner_s, sp.inner_e) .. line:sub(sp.e + 1)
end

--- Wrap a text range with a marker; returns new line.
function M.wrap_range(line, s, e, marker)
  marker = marker or "~~"
  return line:sub(1, s - 1) .. marker .. line:sub(s, e) .. marker .. line:sub(e + 1)
end

return M

'';
}
