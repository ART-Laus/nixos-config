{ theme, ... }:

let
  c = theme.colors;
in
{
  home.file.".config/nvim/lua/notes/render.lua".text = ''
-- notes/render.lua — full in-buffer Obsidian-like Markdown renderer.
-- Renders every construct from the vault typography test without changing the
-- source buffer: headings, emphasis, code, lists, tasks, quotes, callouts,
-- tables, rules, links, embeds, wikilinks, footnotes, HTML, tags, ==highlight==,
-- sub/superscript and math. Source text stays editable underneath the overlay.

local M = {}
local ns = vim.api.nvim_create_namespace("notes_render")
local states = {}

local function state(buf)
  local s = states[buf]
  if not s then
    s = { enabled = true }
    states[buf] = s
  end
  return s
end

function M.is_enabled(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  return state(buf).enabled
end

function M.enable(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  state(buf).enabled = true
  M.render(buf)
end

function M.disable(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  state(buf).enabled = false
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
end

function M.toggle(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if M.is_enabled(buf) then M.disable(buf) else M.enable(buf) end
  return M.is_enabled(buf)
end

local function add_hl(buf, lnum, group, s, e)
  if not group or not e or e <= s then return end
  local line = vim.api.nvim_buf_get_lines(buf, lnum, lnum + 1, false)[1] or ""
  if s < 0 then s = 0 end
  if e > #line then e = #line end
  if e <= s then return end
  pcall(vim.api.nvim_buf_add_highlight, buf, ns, group, lnum, s, e)
end

local function ext(buf, lnum, s, opts)
  if lnum < 0 or not vim.api.nvim_buf_is_valid(buf) then return end
  opts = opts or {}
  opts.priority = opts.priority or 110
  opts.hl_mode = opts.hl_mode or "combine"
  pcall(vim.api.nvim_buf_set_extmark, buf, ns, lnum, math.max(0, s or 0), opts)
end

local function conceal(buf, lnum, s, e, char)
  if not e or e <= s then return end
  ext(buf, lnum, s, { end_col = e, conceal = char or "", priority = 120 })
end

local function overlay(buf, lnum, col, chunks, priority)
  if not chunks or #chunks == 0 then return end
  ext(buf, lnum, col, {
    virt_text = chunks,
    virt_text_pos = "overlay",
    hl_mode = "replace",
    priority = priority or 130,
  })
end

-- Inline virtual text: participates in the text flow, so it never eats the
-- characters that follow a partially concealed line.
local function inline(buf, lnum, col, chunks, priority)
  if not chunks or #chunks == 0 then return end
  ext(buf, lnum, col, {
    virt_text = chunks,
    virt_text_pos = "inline",
    hl_mode = "replace",
    priority = priority or 130,
  })
end

local function line_hl(buf, lnum, group)
  if not group then return end
  ext(buf, lnum, 0, { end_col = 0, end_row = lnum, hl_group = group, hl_eol = true, priority = 1 })
end

local function display_width(s)
  return vim.fn.strdisplaywidth(s or "")
end

-- ── Inline parser ────────────────────────────────────────────────────────
-- Consumed marks only delimiter characters, so nested emphasis still renders.

local HL = {
  code = "NotesInlineCode",
  bolditalic = "NotesBoldItalic",
  bold = "NotesBold",
  italic = "NotesItalic",
  strike = "NotesStrike",
  highlight = "NotesMarkHighlight",
  underline = "NotesUnderline",
  sub = "NotesSubscript",
  sup = "NotesSuperscript",
  tag = "NotesTag",
  footnote = "NotesFootnote",
  html = "NotesHtml",
  math = "NotesMath",
  link = "NotesLink",
  wikilink = "NotesNewLink",
  image = "NotesImage",
}

local function add_span(out, consumed, s, e, content_s, content_e, kind, extra)
  for i = s, e do consumed[i] = true end
  out[#out + 1] = {
    s = s - 1,
    e = e,
    content_s = content_s - 1,
    content_e = content_e,
    kind = kind,
    extra = extra,
  }
end

local function delimited(line, delim, kind, consumed, out)
  local from = 1
  while true do
    local s = line:find(delim, from, true)
    if not s then break end
    if consumed[s] then
      from = s + 1
    else
      local content_s = s + #delim
      local e = line:find(delim, content_s, true)
      if e and e > content_s and not consumed[e] and not consumed[e + #delim - 1] then
        add_span(out, consumed, s, e + #delim - 1, content_s, e - 1, kind)
        from = e + #delim
      else
        from = s + 1
      end
    end
  end
end

local function bracket_span(line, open, close, kind, consumed, out, extra)
  local from = 1
  while true do
    local s = line:find(open, from, true)
    if not s then break end
    if consumed[s] then
      from = s + 1
    else
      local e = line:find(close, s + #open, true)
      if e and e > s + #open then
        add_span(out, consumed, s, e + #close - 1, s + #open, e - 1, kind, extra)
        from = e + #close
      else
        from = s + 1
      end
    end
  end
end

local function markdown_links(line, consumed, out)
  local from = 1
  while true do
    local s = line:find("[", from, true)
    if not s then break end
    local is_image = s > 1 and line:sub(s - 1, s - 1) == "!"
    local open_s = is_image and s - 1 or s
    if consumed[open_s] then
      from = s + 1
    else
      local mid = line:find("](", s + 1, true)
      if not mid then break end
      local p = mid + 2
      local depth = 1
      local close = nil
      while p <= #line do
        local ch = line:sub(p, p)
        if ch == "\\" then
          p = p + 2
        elseif ch == "(" then
          depth = depth + 1
          p = p + 1
        elseif ch == ")" then
          depth = depth - 1
          if depth == 0 then close = p break end
          p = p + 1
        else
          p = p + 1
        end
      end
      if close and not consumed[close] then
        local content_s = s + 1
        local content_e = mid - 1
        local extra = { url_s = mid, url_e = close, image = is_image, link_s = open_s }
        add_span(out, consumed, open_s, close, content_s, content_e, is_image and "image" or "link", extra)
        from = close + 1
      else
        from = s + 1
      end
    end
  end
end

local function math_spans(line, consumed, out)
  local pairs = { { "\\\\(", "\\\\)" }, { "\\(", "\\)" }, { "\\\\[", "\\\\]" }, { "\\[", "\\]" } }
  for _, p in ipairs(pairs) do
    local from = 1
    while true do
      local s = line:find(p[1], from, true)
      if not s then break end
      if consumed[s] then
        from = s + 1
      else
        local e = line:find(p[2], s + #p[1], true)
        if e and e > s + #p[1] then
          add_span(out, consumed, s, e + #p[2] - 1, s + #p[1], e - 1, "math", { dlen = #p[1] })
          from = e + #p[2]
        else
          from = s + 1
        end
      end
    end
  end
end

local function pattern_spans(line, pat, kind, consumed, out)
  local from = 1
  while true do
    local s, e = line:find(pat, from)
    if not s then break end
    if not consumed[s] then
      add_span(out, consumed, s, e, s, e, kind)
      from = e + 1
    else
      from = s + 1
    end
  end
end

function M.parse_inline(line)
  local consumed = {}
  local spans = {}

  -- Barrier constructs first: their contents are not reinterpreted.
  delimited(line, "`", "code", consumed, spans)
  bracket_span(line, "![[", "]]", "image", consumed, spans)
  bracket_span(line, "[[", "]]", "wikilink", consumed, spans)
  markdown_links(line, consumed, spans)
  math_spans(line, consumed, spans)
  pattern_spans(line, "<https://[^>]+>", "link", consumed, spans)
  pattern_spans(line, "<http://[^>]+>", "link", consumed, spans)
  pattern_spans(line, "<%a[%w%-]*[^>]*>", "html", consumed, spans)
  pattern_spans(line, "</%a[%w%-]*[^>]*>", "html", consumed, spans)
  bracket_span(line, "[^", "]", "footnote", consumed, spans)

  -- Strongest emphasis first, so shared asterisks are consumed once.
  delimited(line, "***", "bolditalic", consumed, spans)
  delimited(line, "___", "bolditalic", consumed, spans)
  delimited(line, "~~", "strike", consumed, spans)
  delimited(line, "==", "highlight", consumed, spans)
  delimited(line, "**", "bold", consumed, spans)
  delimited(line, "__", "bold", consumed, spans)
  delimited(line, "*", "italic", consumed, spans)
  delimited(line, "_", "italic", consumed, spans)
  bracket_span(line, "<u>", "</u>", "underline", consumed, spans)

  -- Tags, footnotes and sub/superscript.
  pattern_spans(line, "#[%w_А-Яа-яЁё/-]+", "tag", consumed, spans)
  pattern_spans(line, "~[^~]+~", "sub", consumed, spans)
  pattern_spans(line, "%^[^%^]+%^", "sup", consumed, spans)

  table.sort(spans, function(a, b) return a.content_s < b.content_s end)
  return spans
end

local function plain_cell(text)
  local spans = M.parse_inline(text)
  local out = {}
  local pos = 1
  for _, sp in ipairs(spans) do
    local cs = sp.content_s + 1
    if cs > pos then out[#out + 1] = text:sub(pos, cs - 1) end
    out[#out + 1] = text:sub(cs, sp.content_e)
    pos = sp.content_e + 1
  end
  if pos <= #text then out[#out + 1] = text:sub(pos) end
  local s = table.concat(out)
  s = s:gsub("\\([\\%[%]%^%~])", "%1")
  return s
end

local function styled_chunks(text, default_hl)
  local chunks = {}
  local spans = M.parse_inline(text)
  local pos = 1
  local function push(part, hl)
    if part == "" then return end
    if chunks[#chunks] and chunks[#chunks][2] == hl then
      chunks[#chunks][1] = chunks[#chunks][1] .. part
    else
      chunks[#chunks + 1] = { part, hl or default_hl }
    end
  end
  for _, sp in ipairs(spans) do
    local cs = sp.content_s + 1
    if cs > pos then push(text:sub(pos, cs - 1), default_hl) end
    local content = text:sub(cs, sp.content_e)
    if sp.kind == "image" or sp.kind == "link" or sp.kind == "wikilink" then
      local label = content
      if sp.kind == "image" then
        label = "󰈟 " .. vim.fn.fnamemodify(content:gsub("|.*$", ""), ":t")
      elseif sp.kind == "wikilink" then
        label = content:match("[^|]+$") or content
        label = "󰉋 " .. label
      end
      push(label, HL[sp.kind])
    else
      push(content, HL[sp.kind] or default_hl)
    end
    pos = sp.content_e + 1
  end
  if pos <= #text then push(text:sub(pos), default_hl) end
  return chunks
end

local function render_inline(buf, lnum, line, base)
  base = base or 0
  local spans = M.parse_inline(line)
  for _, sp in ipairs(spans) do
    local s = sp.s + base
    local e = sp.e + base
    local cs = sp.content_s + base
    local ce = sp.content_e + base
    local kind = sp.kind

    if kind == "code" then
      conceal(buf, lnum, s, cs)
      conceal(buf, lnum, ce, e)
      add_hl(buf, lnum, HL[kind], cs, ce)
    elseif kind == "math" then
      local dlen = sp.extra and sp.extra.dlen or 1
      conceal(buf, lnum, s, s + dlen)
      conceal(buf, lnum, ce, e)
      add_hl(buf, lnum, HL[kind], cs, ce)
    elseif kind == "link" then
      if sp.extra and sp.extra.url_s then
        local label = line:sub(sp.content_s + 1, sp.content_e)
        local target = line:sub(sp.extra.url_s + 2, sp.extra.url_e - 1)
        local ok_m, media = pcall(require, "notes.media")
        local mkind = ok_m and media.kind_of and media.kind_of(target) or nil
        if mkind then
          local fname = vim.uri_decode(vim.fn.fnamemodify((target:gsub("[?#].*$", "")), ":t"))
          local icon = mkind == "audio" and "󰍬 " or (mkind == "video" and "󰕧 " or "󰈟 ")
          local display = label == "" and fname or (label:find(fname, 1, true) and label or (label .. " (" .. fname .. ")"))
          conceal(buf, lnum, s, e)
          add_hl(buf, lnum, "NotesLinkIcon", s, e)
          inline(buf, lnum, s, { { icon, "NotesLinkIcon" }, { display, HL[kind] } }, 140)
        else
          conceal(buf, lnum, s, e)
          add_hl(buf, lnum, HL[kind], cs, ce)
          inline(buf, lnum, s, { { "󰌹 ", "NotesLinkIcon" }, { label, HL[kind] } }, 140)
        end
      else
        add_hl(buf, lnum, HL[kind], s, e)
      end
    elseif kind == "image" then
      local target
      if sp.extra and sp.extra.url_s then
        target = line:sub(sp.extra.url_s + 2, sp.extra.url_e - 1)
      else
        target = line:sub(sp.content_s + 1, sp.content_e):gsub("^.-%]%[", ""):gsub("|.*$", "")
      end
      local ok_m, media = pcall(require, "notes.media")
      local mkind = ok_m and media.kind_of and media.kind_of(target) or "image"
      local icon = mkind == "audio" and "󰍬 " or (mkind == "video" and "󰕧 " or "󰈟 ")
      local name = vim.uri_decode(vim.fn.fnamemodify((target:gsub("[?#].*$", "")), ":t"))
      conceal(buf, lnum, s, e)
      add_hl(buf, lnum, "NotesImageIcon", s, e)
      inline(buf, lnum, s, { { icon, "NotesImageIcon" }, { name, "NotesImage" } }, 140)
    elseif kind == "wikilink" then
      local raw = line:sub(sp.content_s + 1, sp.content_e)
      local title, addr = raw:match("^(.-)%]%[(.-)$")
      local label = title and (title ~= "" and title or addr) or (raw:match("[^|]+$") or raw)
      conceal(buf, lnum, s, e)
      add_hl(buf, lnum, "NotesWikilinkIcon", s, e)
      inline(buf, lnum, s, { { "󰉋 ", "NotesWikilinkIcon" }, { label, "NotesNewLink" } }, 140)
    elseif kind == "sub" or kind == "sup" or kind == "tag" or kind == "footnote" or kind == "html" then
      if kind == "sub" or kind == "sup" then
        conceal(buf, lnum, s, cs)
        conceal(buf, lnum, ce, e)
        add_hl(buf, lnum, HL[kind], cs, ce)
      else
        add_hl(buf, lnum, HL[kind], s, e)
      end
    else
      local dlen = 0
      if kind == "bolditalic" then dlen = 3
      elseif kind == "strike" or kind == "highlight" or kind == "underline" then dlen = 2
      elseif kind == "bold" then dlen = 2
      elseif kind == "italic" then dlen = 1
      end
      if dlen > 0 then
        conceal(buf, lnum, s, s + dlen)
        conceal(buf, lnum, ce, e)
      end
      add_hl(buf, lnum, HL[kind] or "NotesBold", cs, ce)
    end
  end
end

-- ── Block renderers ──────────────────────────────────────────────────────

local function render_heading(buf, lnum, text, base)
  local hashes, content = text:match("^(#+)%s*(.*)$")
  if not hashes then return false end
  local level = math.min(6, #hashes)
  local s = base
  local marker_end = base + #hashes
  if content ~= "" then marker_end = marker_end + 1 end
  conceal(buf, lnum, s, marker_end)
  add_hl(buf, lnum, "NotesH" .. level, marker_end, base + #text)
  vim.api.nvim_buf_add_highlight(buf, ns, "NotesH" .. level, lnum, marker_end, base + #text)
  render_inline(buf, lnum, content, marker_end)
  return true
end

local function render_quote_prefix(buf, lnum, line)
  local pos = 1
  local level = 0
  while true do
    local indent, gt, sp = line:match("^(%s*)(>)( ?)", pos)
    if not gt then break end
    local gt_pos = pos + #indent
    local hide_end = gt_pos + 1 + (#sp > 0 and 1 or 0)
    local bar_hl = level % 2 == 0 and "NotesQuoteBar" or "NotesQuoteBarAlt"
    conceal(buf, lnum, gt_pos - 1, hide_end - 1)
    add_hl(buf, lnum, bar_hl, gt_pos - 1, hide_end - 1)
    inline(buf, lnum, gt_pos - 1, { { #sp > 0 and "│ " or "│", bar_hl } }, 125)
    level = level + 1
    pos = hide_end
  end
  return level, line:sub(pos)
end

local CALLOUT_ICONS = {
  note = "󰋽", info = "󰋼", tip = "󰌷", hint = "󰌷", warning = "󰀦",
  caution = "󰀣", danger = "󰀭", error = "󰀭", bug = "󰘬", example = "󰈺",
  quote = "󰍦", todo = "󰄱", success = "󰄲", question = "󰘂", failure = "󰀭",
  missing = "󰅖", abstract = "󰈟", summary = "󰈟", tldr = "󰈟",
}

local function render_callout(buf, lnum, text, base)
  local typ, content = text:match("^%[!(%w+)%]%s*(.*)$")
  if not typ then return false end
  local icon = CALLOUT_ICONS[typ:lower()] or "󰋽"
  local prefix_len = #text - #content
  conceal(buf, lnum, base, base + prefix_len)
  add_hl(buf, lnum, "NotesCalloutIcon", base, base + prefix_len)
  add_hl(buf, lnum, "NotesCallout", base, base + #text)
  inline(buf, lnum, base, {
    { icon .. " ", "NotesCalloutIcon" },
    { typ:upper() .. "  ", "NotesCalloutTitle" },
  }, 150)
  render_inline(buf, lnum, content, base + prefix_len)
  return true
end

local function render_list(buf, lnum, text, base)
  local indent, marker = text:match("^(%s*)([-*+])%s")
  if not marker then
    local num_indent, num_marker = text:match("^(%s*)(%d+[.)])%s")
    if num_marker then indent, marker = num_indent, num_marker end
  end
  if not marker then return false end
  local indent_col = base + #indent
  local marker_col = indent_col
  local after_col = marker_col + #marker + 1

  local guide_level = math.floor(#indent:gsub("\t", "  ") / 2)
  if #indent > 0 then
    local guide = (indent:gsub("  ", "│ "))
    conceal(buf, lnum, base, indent_col)
    add_hl(buf, lnum, "NotesListGuide", base, indent_col)
    inline(buf, lnum, base, { { guide, "NotesListGuide" } }, 100)
  end

  if marker:match("^%d") then
    -- The literal marker already has the desired shape, including in Insert mode.
    add_hl(buf, lnum, "NotesListNumber", marker_col, marker_col + #marker)
  else
    local levels = { "NotesBullet", "NotesBullet2", "NotesBullet3" }
    local hl = levels[(guide_level % 3) + 1]
    conceal(buf, lnum, marker_col, after_col)
    add_hl(buf, lnum, hl, marker_col, after_col)
    inline(buf, lnum, marker_col, { { "• ", hl } }, 140)
  end

  local rest = text:sub(after_col - base + 1)
  local box, boxspace = rest:match("^%[(.)%](%s?)")
  if box then
    local done = box == "x" or box == "X"
    local icon = done and "󰄲" or (box == "-" and "󰄧" or "󰄱")
    local hl = done and "NotesCheckboxDone" or "NotesCheckbox"
    local consumed = 3 + #boxspace
    conceal(buf, lnum, after_col, after_col + consumed)
    add_hl(buf, lnum, hl, after_col, after_col + consumed)
    inline(buf, lnum, after_col, { { icon .. " ", hl } }, 150)
    add_hl(buf, lnum, done and "NotesTaskDone" or "NotesTask", after_col + consumed, base + #text)
    rest = rest:sub(consumed + 1)
    after_col = after_col + consumed
  end

  render_inline(buf, lnum, rest, after_col)
  return true
end

local function render_hr(buf, lnum, line, win_width)
  local body = vim.trim(line)
  local c = body:match("^([%*%-_])")
  if not c then return false end
  local plain = body:gsub("%s", "")
  local cpat = c == "-" and "%-" or (c == "*" and "%*" or c)
  if #plain < 3 or plain:gsub(cpat, "") ~= "" then return false end
  local indent = #line - #line:match("^%s*")
  conceal(buf, lnum, 0, #line)
  add_hl(buf, lnum, "NotesHr", 0, #line)
  inline(buf, lnum, 0, { { string.rep("─", math.max(3, win_width - indent)), "NotesHr" } }, 130)
  return true
end

local function split_row(line)
  local s = vim.trim(line)
  if s:sub(1, 1) == "|" then s = s:sub(2) end
  if s:sub(-1) == "|" then s = s:sub(1, -2) end
  local cells, cur = {}, {}
  local i = 1
  while i <= #s do
    local ch = s:sub(i, i)
    if ch == "\\" and s:sub(i + 1, i + 1) == "|" then
      cur[#cur + 1] = "|"
      i = i + 2
    elseif ch == "|" then
      cells[#cells + 1] = table.concat(cur)
      cur = {}
      i = i + 1
    else
      cur[#cur + 1] = ch
      i = i + 1
    end
  end
  cells[#cells + 1] = table.concat(cur)
  for j = 1, #cells do cells[j] = vim.trim(cells[j]) end
  return cells
end

local function is_separator(line)
  local s = vim.trim(line)
  if not s:find("|", 1, true) then return false end
  local body = s:gsub("^|", ""):gsub("|$", "")
  local bad = body:gsub("[%s|:%-]", "")
  return bad == "" and body:find("-", 1, true) ~= nil
end

local function render_table(buf, rows, win_width)
  local separator
  for i, row in ipairs(rows) do
    if is_separator(row) then separator = i break end
  end
  if not separator then return false end

  local data_rows = {}
  for i, row in ipairs(rows) do if i ~= separator then data_rows[#data_rows + 1] = row end end
  local header = split_row(rows[1])
  local widths = {}
  for c = 1, #header do widths[c] = display_width(plain_cell(header[c])) end
  for _, row in ipairs(data_rows) do
    local cells = split_row(row)
    for c = 1, math.max(#cells, #widths) do
      local w = display_width(plain_cell(cells[c] or ""))
      widths[c] = math.max(widths[c] or 0, w)
    end
  end
  for c = 1, #widths do widths[c] = math.max(3, widths[c]) end

  for i, row in ipairs(rows) do
    local lnum = (rows._start or 1) + i - 2
    local cells = split_row(row)
    local chunks = {}
    if i == separator then
      chunks[#chunks + 1] = { "├", "NotesTableBorder" }
      for c = 1, #widths do
        chunks[#chunks + 1] = { string.rep("─", widths[c] + 2), "NotesTableBorder" }
        chunks[#chunks + 1] = { c == #widths and "┤" or "┼", "NotesTableBorder" }
      end
    else
      chunks[#chunks + 1] = { "│", "NotesTableBorder" }
      for c = 1, #widths do
        local cell = plain_cell(cells[c] or "")
        local styled = styled_chunks(cells[c] or "", "NotesTableText")
        local sw = 0
        for _, ch in ipairs(styled) do sw = sw + display_width(ch[1]) end
        chunks[#chunks + 1] = { " ", "NotesTableText" }
        for _, ch in ipairs(styled) do chunks[#chunks + 1] = ch end
        chunks[#chunks + 1] = { string.rep(" ", math.max(1, widths[c] - sw)), "NotesTableText" }
        chunks[#chunks + 1] = { " │", "NotesTableBorder" }
      end
      if i == 1 then
        for j, ch in ipairs(chunks) do
          if ch[2] == "NotesTableText" then chunks[j][2] = "NotesTableHeader" end
        end
      end
    end

    local rendered = 0
    for _, ch in ipairs(chunks) do rendered = rendered + display_width(ch[1]) end
    local pad = display_width(row) - rendered
    if pad > 0 then chunks[#chunks + 1] = { string.rep(" ", pad), "NotesTableText" } end
    conceal(buf, lnum, 0, #row)
    overlay(buf, lnum, 0, chunks, 135)
  end
  return true
end

local function render_frontmatter(buf, lines)
  if lines[1] ~= "---" then return 0 end
  local last = 1
  for i = 2, #lines do
    if lines[i]:match("^---%s*$") then last = i break end
  end
  if last == 1 then return 0 end
  conceal(buf, 0, 0, 3)
  overlay(buf, 0, 0, { { "━━━  PROPERTIES  ", "NotesFrontmatter" } }, 120)
  for i = 2, last - 1 do
    local line = lines[i]
    local key, value = line:match("^([%w_А-Яа-яЁё%-]+):%s*(.*)$")
    if key then
      add_hl(buf, i - 1, "NotesPropertyKey", 0, #key)
      add_hl(buf, i - 1, "NotesPropertyValue", #key + 1, #line)
    end
    if line:match("^%s*%-") then add_hl(buf, i - 1, "NotesPropertyValue", 0, #line) end
  end
  conceal(buf, last - 1, 0, 3)
  overlay(buf, last - 1, 0, { { "━━━", "NotesFrontmatter" } }, 120)
  return last
end

local function render_buffer(buf, lines, win_width)
  local skip_until = render_frontmatter(buf, lines)
  local in_fence = false
  local i = 1
  while i <= #lines do
    local lnum = i - 1
    local line = lines[i] or ""
    if i <= skip_until then
      i = i + 1
    elseif line:match("^%s*```") or line:match("^%s*~~~") then
      in_fence = not in_fence
      line_hl(buf, lnum, "NotesFence")
      local lang = vim.trim(line):gsub("^[%`~]+", "")
      if lang ~= "" then
        overlay(buf, lnum, 0, { { in_fence and " " .. lang .. " " or " ", "NotesFenceLabel" } }, 140)
      end
      conceal(buf, lnum, 0, #line)
      i = i + 1
    elseif in_fence then
      line_hl(buf, lnum, "NotesCodeBlock")
      i = i + 1
    elseif line:find("|", 1, true) and i < #lines and is_separator(lines[i + 1]) then
      local rows = {}
      local start = i
      while i <= #lines and (lines[i] or ""):find("|", 1, true) do
        rows[#rows + 1] = lines[i]
        i = i + 1
      end
      rows._start = start
      render_table(buf, rows, win_width)
    elseif render_hr(buf, lnum, line, win_width) then
      i = i + 1
    else
      local _, rest = render_quote_prefix(buf, lnum, line)
      local base = #line - #rest
      if not render_heading(buf, lnum, rest, base)
        and not render_callout(buf, lnum, rest, base)
        and not render_list(buf, lnum, rest, base) then
        render_inline(buf, lnum, rest, base)
      end
      i = i + 1
    end
  end
end

function M.render(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) then return end
  if not state(buf).enabled then return end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or not name:match("%.md$") then return end
  local ok_v, vault = pcall(require, "notes.vault")
  if not ok_v or not vault.is_inside(name) then return end

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local win = vim.fn.bufwinid(buf)
  local win_width = 80
  if win ~= -1 then win_width = vim.api.nvim_win_get_width(win) end
  local ok, err = pcall(render_buffer, buf, lines, win_width)
  if not ok then
    vim.notify("Notes renderer: " .. tostring(err), vim.log.levels.WARN)
  end
end

function M.setup()
  local grp = vim.api.nvim_create_augroup("NotesRender", { clear = true })
  vim.api.nvim_create_autocmd(
    { "BufEnter", "BufWinEnter", "BufReadPost", "TextChanged", "TextChangedI", "InsertLeave", "VimResized", "WinResized" },
    {
      group = grp,
      callback = function(ev)
        if ev.event == "WinResized" then
          for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_loaded(buf) then M.render(buf) end
          end
        else
          M.render(ev.buf)
        end
      end,
    }
  )
end

return M
'';
}
