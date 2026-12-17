{ ... }:
{
  home.file.".config/nvim/lua/notes/migrate.lua".text = ''
-- notes/migrate.lua — dry-run migration report and verified apply.
local M = {}
local vault = require("notes.vault")
local parser = require("notes.parser")
local cfg = require("notes.config")

local uv = vim.uv or vim.loop

local function ensure_dir(path)
  vim.fn.mkdir(path, "p")
end

local function strip_cr(line)
  return (line:gsub("\r$", ""))
end

local function normalize_heading(text)
  return vim.trim(text or ""):gsub("%s+#*$", ""):lower()
end

local function normalize_anchor(anchor)
  return vim.trim(anchor or ""):gsub("^#+", ""):gsub("-", " "):lower()
end

local function heading_exists(path, anchor, heading_cache)
  if not anchor or anchor == "" then return true end
  local map = heading_cache[path]
  if not map then
    map = {}
    local ok, lines = pcall(vim.fn.readfile, path, "b")
    if ok and lines then
      for _, h in ipairs(parser.headings(lines)) do
        local norm = normalize_heading(h.text)
        map[norm] = true
        map[norm:gsub("[^%w%p%s]", "")] = true
      end
    end
    heading_cache[path] = map
  end
  local needle = normalize_anchor(anchor)
  return map[needle] == true or map[needle:gsub("[^%w%p%s]", "")] == true
end

local function build_file_index(notes_files)
  local by_name = {}
  local root = vault.root()
  for _, p in ipairs(notes_files) do
    local base = vim.fn.fnamemodify(p, ":t")
    local lower = base:lower()
    by_name[lower] = by_name[lower] or {}
    by_name[lower][#by_name[lower] + 1] = p
  end
  return { root = root, by_name = by_name }
end

local function url_decode(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

local function strip_md_title(target)
  -- [text](https://example.com "title") -> [https://example.com](https://example.com)
  local t = vim.trim(target or "")
  if t:sub(1, 1) == "<" then
    local inner = t:match("^<([^>]+)>")
    if inner then return inner end
  end
  local url = t:match("^(%S+)%s+[\"'].*[\"']$")
  if url then return url end
  return t
end

local function resolve_for_migration(raw_target, current_path, file_index, heading_cache)
  local target = strip_md_title(raw_target):gsub("\\ ", " ")
  if target == "" then return nil, "empty target" end

  if parser.is_url(target) or target:match("^mailto:") or target:match("^file:") or target:match("^tg:") or target:match("^data:") then
    return target, nil
  end
  if target:sub(1, 2) == "//" then
    return "https:" .. target, nil
  end

  local path_part, anchor = target:match("^(.-)#(.+)$")
  path_part = vim.trim(path_part or target)

  if path_part == "" then
    if heading_exists(current_path, anchor, heading_cache) then
      return "#" .. anchor, nil
    end
    return nil, "missing heading #" .. tostring(anchor)
  end

  local decoded = url_decode(path_part)
  local candidates = {}
  local seen = {}
  local function push(p)
    local norm = vim.fn.fnamemodify(p, ":p"):gsub("/+$", "")
    if not seen[norm] then
      seen[norm] = true
      candidates[#candidates + 1] = norm
    end
  end

  local function add_variants(part)
    if part:sub(1, 1) == "/" or part:match("^%a:[/\\]") then
      push(part)
      if not part:match("%.%w+$") then push(part .. ".md") end
    else
      if current_path then
        local rel = vim.fn.fnamemodify(current_path, ":h") .. "/" .. part
        push(rel)
        if not rel:match("%.%w+$") then push(rel .. ".md") end
      end
      local vr = vault.join(file_index.root, part)
      push(vr)
      if not vr:match("%.%w+$") then push(vr .. ".md") end
    end
  end

  add_variants(path_part)
  if decoded ~= path_part then add_variants(decoded) end

  local found = nil
  for _, p in ipairs(candidates) do
    local ok, st = pcall(uv.fs_stat, p)
    if ok and st and st.type == "file" then
      found = p
      break
    end
  end

  if not found then
    local name = vim.fn.fnamemodify(decoded, ":t")
    if name ~= "" then
      local needle = name:match("%.md$") and name or (name .. ".md")
      local matches = file_index.by_name[needle:lower()]
      if matches and #matches == 1 then
        found = matches[1]
      elseif matches and #matches > 1 then
        return nil, "ambiguous target (" .. #matches .. " matches)"
      end
    end
  end

  if not found then
    return nil, "target not found"
  end

  if anchor and anchor ~= "" and found:match("%.md$") then
    if not heading_exists(found, anchor, heading_cache) then
      return nil, "missing heading #" .. anchor
    end
  end

  local canonical = vault.rel(found)
  if anchor and anchor ~= "" then
    canonical = canonical .. "#" .. anchor
  end
  return canonical, nil
end

local function format_new_link(link, canonical_addr)
  local title = link.text or ""
  if title == "" then title = canonical_addr end
  if link.type == "md_image" or link.type == "embed" then
    return string.format("![[%s][%s]]", title, canonical_addr)
  end
  if link.type == "wiki" or link.type == "md" then
    return string.format("[[%s][%s]]", title, canonical_addr)
  end
  return nil
end

local function frontmatter_end(lines)
  if not lines[1] or strip_cr(lines[1]) ~= "---" then return 0 end
  for i = 2, #lines do
    local s = strip_cr(lines[i])
    if s == "---" or s == "..." then return i end
  end
  return 0
end

function M.scan(opts)
  opts = opts or {}
  local notes_files = vault.scan_notes(opts)
  local file_index = build_file_index(notes_files)
  local heading_cache = {}

  local report = {
    files = {},
    unresolved_items = {},
    scanned = #notes_files,
    total = 0,
    candidates = 0,
    existing = 0,
    unresolved = 0,
  }

  for _, path in ipairs(notes_files) do
    local ok, lines = pcall(vim.fn.readfile, path, "b")
    if ok and lines then
      local rel = vault.rel(path)
      local fm_end = frontmatter_end(lines)
      local in_code = false
      local fence_char, fence_len = nil, 0
      local file = {
        path = path,
        rel = rel,
        digest = vim.fn.sha256(table.concat(lines, "\n")),
        items = {},
      }

      for i, raw_line in ipairs(lines) do
        if i > fm_end then
          local line = strip_cr(raw_line)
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
            for _, link in ipairs(parser.links_in_line(line)) do
              if link.type == "new" or link.type == "new_embed" then
                report.existing = report.existing + 1
              elseif link.type == "wiki" or link.type == "embed" or link.type == "md" or link.type == "md_image" then
                local addr, err = resolve_for_migration(link.target, path, file_index, heading_cache)
                if not addr then
                  report.unresolved = report.unresolved + 1
                  report.unresolved_items[#report.unresolved_items + 1] = {
                    rel = rel,
                    lnum = i,
                    raw = link.raw,
                    target = link.target,
                    reason = err,
                  }
                else
                  local new_raw = format_new_link(link, addr)
                  if new_raw and new_raw ~= link.raw then
                    report.candidates = report.candidates + 1
                    file.items[#file.items + 1] = {
                      lnum = i,
                      col_start = link.col_start,
                      col_end = link.col_end,
                      old = link.raw,
                      new = new_raw,
                      target = link.target,
                      resolved = addr,
                      type = link.type,
                    }
                  end
                end
              end
            end
          end
        end
      end

      if #file.items > 0 then
        report.total = report.total + 1
        report.files[#report.files + 1] = file
      end
    end
  end

  return report
end

function M.write_report(report)
  ensure_dir(cfg.migration.report_dir)
  local ts = os.date("%Y%m%d-%H%M%S")
  local json_path = vault.join(cfg.migration.report_dir, "report-" .. ts .. ".json")
  local md_path = vault.join(cfg.migration.report_dir, "report-" .. ts .. ".md")
  vim.fn.writefile({ vim.json.encode(report) }, json_path)

  local lines = {
    "# Notes migration report",
    "",
    "- Time: " .. os.date("%Y-%m-%d %H:%M:%S"),
    "- Files scanned: " .. tostring(report.scanned or 0),
    "- Files with candidates: " .. tostring(report.total or 0),
    "- Link candidates: " .. tostring(report.candidates or 0),
    "- Already in new syntax: " .. tostring(report.existing or 0),
    "- Unresolved / skipped: " .. tostring(report.unresolved or 0),
    "",
  }
  if #(report.unresolved_items or {}) > 0 then
    lines[#lines + 1] = "## Unresolved links (skipped)"
    for _, u in ipairs(report.unresolved_items) do
      lines[#lines + 1] = string.format("- `%s:L%d` `%s` (%s)", u.rel, u.lnum, u.raw, u.reason or "unresolved")
    end
    lines[#lines + 1] = ""
  end
  for _, f in ipairs(report.files or {}) do
    lines[#lines + 1] = "## " .. f.rel
    for _, it in ipairs(f.items) do
      lines[#lines + 1] = string.format("- L%d `%s` => `%s`", it.lnum, it.old, it.new)
    end
    lines[#lines + 1] = ""
  end
  vim.fn.writefile(lines, md_path)
  return { json = json_path, markdown = md_path }
end

function M.apply(report)
  local snapshots = {}
  for _, f in ipairs(report.files or {}) do
    local ok, lines = pcall(vim.fn.readfile, f.path, "b")
    if not ok or not lines then
      error("Notes migration aborted: cannot read " .. tostring(f.rel or f.path))
    end
    if f.digest and vim.fn.sha256(table.concat(lines, "\n")) ~= f.digest then
      error("Notes migration aborted: file modified since scan: " .. tostring(f.rel or f.path))
    end
    snapshots[f.path] = lines
  end

  local changed_files = 0
  local changed_links = 0
  for _, f in ipairs(report.files or {}) do
    local lines = snapshots[f.path]
    local out = {}
    local dirty = false
    for i, raw_line in ipairs(lines) do
      local has_cr = raw_line:sub(-1) == "\r"
      local newline = has_cr and raw_line:sub(1, -2) or raw_line
      local items = {}
      for _, it in ipairs(f.items) do
        if it.lnum == i then items[#items + 1] = it end
      end
      if #items > 0 then
        table.sort(items, function(a, b) return (a.col_start or 0) > (b.col_start or 0) end)
        for _, it in ipairs(items) do
          if it.old and it.new and it.col_start and it.col_end then
            if newline:sub(it.col_start, it.col_end) == it.old then
              newline = newline:sub(1, it.col_start - 1) .. it.new .. newline:sub(it.col_end + 1)
              dirty = true
              changed_links = changed_links + 1
            end
          end
        end
      end
      out[#out + 1] = has_cr and (newline .. "\r") or newline
    end
    if dirty then
      vim.fn.writefile(out, f.path, "b")
      changed_files = changed_files + 1
    end
  end
  return { files = changed_files, links = changed_links }
end

return M

'';
}
