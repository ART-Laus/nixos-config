-- notes/tests/spec.lua — headless specs for the Notes component.
--
-- Run:  bash notes/tests/run.sh
--
-- Covers: link parser (new + compat syntax), safe strikethrough scanner,
-- link resolution, derived index/backlinks, migration scan/apply (dry-run
-- semantics) and rename-with-link-updates. No user vault files are touched:
-- every filesystem test runs inside a temporary vault.

local failures, checks = {}, 0

local function ok(cond, msg)
  checks = checks + 1
  if not cond then failures[#failures + 1] = msg end
end

local function eq(a, b, msg)
  ok(a == b, string.format("%s: expected %s, got %s", msg, vim.inspect(b), vim.inspect(a)))
end

local parser = require("notes.parser")
local strike = require("notes.strike")
local vault = require("notes.vault")
local links = require("notes.links")
local index = require("notes.index")
local migrate = require("notes.migrate")
local cfg = require("notes.config")

-- ── parser ────────────────────────────────────────────────────────────────

local function types(line)
  local out = {}
  for _, l in ipairs(parser.links_in_line(line)) do
    out[#out + 1] = l.type .. "=" .. tostring(l.target)
  end
  return table.concat(out, ",")
end

eq(types("[[Title][Ideas/Main.md#Head]]"), "new=Ideas/Main.md#Head", "new syntax")
eq(types("![[Pic][Meta/Attachments/img/a.png]]"), "new_embed=Meta/Attachments/img/a.png", "new embed")
eq(types("[[Note|Alias]]"), "wiki=Note", "wiki alias target")
eq(types("![[Note]]"), "embed=Note", "wiki embed")
eq(types("[text](https://a.b/c)"), "md=https://a.b/c", "markdown link")
eq(types("![alt](img/a.png)"), "md_image=img/a.png", "markdown image")

-- alias text is kept separately from the target
local alias_link
for _, l in ipairs(parser.links_in_line("[[Note|Alias]]")) do alias_link = l end
eq(alias_link.text, "Alias", "wiki alias text")

-- bare URL inside a markdown link must not be reported twice
eq(types("[x](https://a.b/c) and https://d.e/f"), "md=https://a.b/c,url=https://d.e/f", "no duplicate url")

local function sub(line, s, e)
  return line:sub(s, e)
end

-- columns are 1-based and cover the raw link
local l1 = parser.links_in_line("a [[T][x]] b")[1]
eq(sub("a [[T][x]] b", l1.col_start, l1.col_end), "[[T][x]]", "span covers raw")
eq(parser.link_at_col("a [[T][x]] b", 3).target, "x", "link_at_col")

-- headings: fenced code is ignored
local hs = parser.headings({ "# A", "text", "## B", "```", "# hidden", "```", "### C" })
eq(#hs, 3, "headings count")
eq(hs[2].text, "B", "heading text")
eq(hs[3].level, 3, "heading level")

-- ── strikethrough safety ──────────────────────────────────────────────────

local function span_count(line)
  return #strike.spans_in_line(line)
end

eq(span_count("~~gone~~"), 1, "tilde strike")
eq(span_count("_gone_"), 1, "underscore strike")
eq(span_count("/gone/"), 1, "slash strike")
eq(span_count("a _gone_ b"), 1, "underscore with spaces")

-- must NOT match
eq(span_count("foo_bar_baz"), 0, "snake_case untouched")
eq(span_count("CONSTANT_NAME"), 0, "constant untouched")
eq(span_count("path/to/file"), 0, "path untouched")
eq(span_count("see /usr/bin/nvim"), 0, "absolute path untouched")
eq(span_count("https://example.com/a/b"), 0, "url untouched")
eq(span_count("`/not/strike/`"), 0, "inline code untouched")
eq(span_count("[t](/not/strike/)"), 0, "link destination untouched")
eq(span_count("[[T][/not/strike/]]"), 0, "new link addr untouched")
eq(span_count("</tag>"), 0, "html tag untouched")

-- fenced code blocks are skipped entirely
eq(#strike.spans_in_buffer({ "```", "_x_", "```", "_y_" }), 1, "fenced block skipped")

-- unwrap / wrap round-trip
local line = "keep _this_ here"
local sp = strike.span_at(line, 7)
ok(sp ~= nil, "span_at finds underscore span")
eq(strike.unwrap_at(line, 7), "keep this here", "unwrap_at")
eq(strike.wrap_range("ab", 1, 2, "~~"), "~~ab~~", "wrap_range")

-- ── temporary vault: resolve / index / migration / rename ────────────────

local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/Ideas", "p")
vim.fn.mkdir(root .. "/Meta/Attachments/img", "p")
cfg.vault_path = root

local old = root .. "/Ideas/Old.md"
vim.fn.writefile({ "# Old", "body" }, old)
vim.fn.writefile({
  "ref [[Ideas/Old]]",
  "ref [[Old]]",
  "ref [x](Ideas/Old.md)",
  "ref [[Title][Ideas/Old.md]]",
}, root .. "/Ideas/Other.md")
vim.fn.writefile({ "![a](Meta/Attachments/img/a.png)" }, root .. "/Ideas/Img.md")

-- resolve
local r = links.resolve("Ideas/Old.md", root .. "/Ideas/Other.md")
eq(r.type, "file", "resolve type")
eq(r.exists, true, "resolve exists")
eq(r.path, old, "resolve path")

local r2 = links.resolve("Old", root .. "/Ideas/Other.md")
eq(r2.exists, true, "resolve by basename")

local r3 = links.resolve("https://example.com", root .. "/Ideas/Other.md")
eq(r3.type, "url", "resolve url")

local r4 = links.resolve("Ideas/Missing.md", root .. "/Ideas/Other.md")
eq(r4.exists, false, "resolve missing")

-- index / backlinks
index.invalidate()
index.build()
local bl = index.backlinks_for(old)
ok(#bl >= 4, "backlinks found: " .. #bl)

-- migration: dry-run must not modify files
local before = table.concat(vim.fn.readfile(root .. "/Ideas/Other.md"), "\n")
local report = migrate.scan()
ok(report.candidates > 0, "migration candidates")
ok(report.total > 0, "migration files")
eq(table.concat(vim.fn.readfile(root .. "/Ideas/Other.md"), "\n"), before, "scan is read-only")

-- apply: only converts link syntax, nothing else
local res = migrate.apply(report)
ok(res.files > 0 and res.links > 0, "apply changed something")
local after = table.concat(vim.fn.readfile(root .. "/Ideas/Other.md"), "\n")
ok(after:find("[[Title][Ideas/Old.md]]", 1, true) ~= nil, "new syntax written")
ok(after:find("ref ", 1, true) ~= nil, "surrounding text preserved")

-- idempotency: second scan finds nothing left to convert
local second = migrate.scan()
eq(second.candidates, 0, "migration is idempotent")

-- rename with link updates
local new_path = root .. "/Ideas/New.md"
vim.fn.rename(old, new_path)
local notes = require("notes")
notes._update_links_on_rename(old, new_path)
local renamed = table.concat(vim.fn.readfile(root .. "/Ideas/Other.md"), "\n")
ok(renamed:find("Ideas/New.md", 1, true) ~= nil, "rename updated links")
-- display titles are user-authored and must stay untouched; only targets change
local stale = false
for _, l in ipairs(parser.links_in_line(renamed)) do
  if (l.target or ""):find("Old", 1, true) then stale = true end
end
ok(not stale, "no stale link target left after rename")

-- ── report ────────────────────────────────────────────────────────────────

if #failures == 0 then
  print(string.format("notes spec: %d checks OK", checks))
else
  print(string.format("notes spec: %d/%d FAILED", #failures, checks))
  for _, f in ipairs(failures) do print("  - " .. f) end
  vim.cmd("cquit 1")
end
