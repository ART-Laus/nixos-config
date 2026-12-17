-- render_spec.lua — full Obsidian renderer regression spec.
-- Runs against source Lua extracted by run.sh.

local render = require("notes.render")
local path = "/home/artlaus/Documents/ALN/Ideas/New Interface Markdown Typography Test.md"

vim.cmd("edit " .. vim.fn.fnameescape(path))
local buf = vim.api.nvim_get_current_buf()
assert(vim.api.nvim_buf_is_valid(buf), "test note buffer")

local ok, err = pcall(render.render, buf)
assert(ok, "renderer must not throw: " .. tostring(err))

local ns = vim.api.nvim_get_namespaces()["notes_render"]
assert(ns, "renderer namespace exists")

local marks = vim.api.nvim_buf_get_extmarks(buf, ns, { 0, 0 }, { -1, 0 }, { details = true })
assert(#marks > 200, "many extmarks expected, got " .. #marks)

local groups = {}
local overlays = 0
local lines = {}
for _, m in ipairs(marks) do
  local d = m[4] or {}
  if d.hl_group then groups[d.hl_group] = (groups[d.hl_group] or 0) + 1 end
  if d.line_hl then groups[d.line_hl] = (groups[d.line_hl] or 0) + 1 end
  if d.virt_text then
    overlays = overlays + 1
    for _, chunk in ipairs(d.virt_text) do
      if chunk[2] then groups[chunk[2]] = (groups[chunk[2]] or 0) + 1 end
    end
  end
  lines[m[2] + 1] = true
end

for _, g in ipairs({
  "NotesH1", "NotesH2", "NotesBold", "NotesItalic", "NotesInlineCode",
  "NotesStrike", "NotesBullet", "NotesListNumber", "NotesLink",
  "NotesTableBorder", "NotesCodeBlock",
}) do
  assert(groups[g], "missing highlight group " .. g)
end
assert(overlays > 0, "expected overlay rendering, got " .. tostring(overlays))

-- Inline constructs are all recognised.
local sample = "**b** *i* ***bi*** ~~s~~ `c` ==h== [[note|alias]] "
  .. "[x](https://example.com) ![[a.png]] #tag [^1] H~2~ X^2^ \\(E mc2\\)"
local spans = render.parse_inline(sample)
local kinds = {}
for _, sp in ipairs(spans) do kinds[sp.kind] = true end
for _, k in ipairs({
  "bold", "italic", "bolditalic", "strike", "code", "highlight",
  "wikilink", "link", "image", "tag", "footnote", "sub", "sup", "math",
}) do
  assert(kinds[k], "inline parser missing " .. k)
end

-- Synthetic buffer covers constructs missing from the typography test file.
local tmp_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(tmp_buf, "/home/artlaus/Documents/ALN/.notes-render-spec.md")
vim.api.nvim_buf_set_lines(tmp_buf, 0, -1, false, {
  "---", "тема: [биология]", "---",
  "# Заголовок",
  "- [ ] открытая задача",
  "- [x] выполненная задача",
  "> [!note] Важно",
  "> текст цитаты",
  "| a | b |", "| --- | --- |", "| 1 | 2 |",
  "***",
  "H~2~O X^2^ E=mc^2",
  "[^1]: сноска",
  "[ref](https://example.com) ![[picture.png]] [[Заметка|alias]] #тема",
  "\\(E = mc^2\\)",
})
local ok2, err2 = pcall(render.render, tmp_buf)
assert(ok2, "synthetic render must not throw: " .. tostring(err2))
local tmp_marks = vim.api.nvim_buf_get_extmarks(tmp_buf, ns, { 0, 0 }, { -1, 0 }, { details = true })
local tmp_groups = {}
for _, m in ipairs(tmp_marks) do
  local d = m[4] or {}
  if d.hl_group then tmp_groups[d.hl_group] = true end
  if d.line_hl then tmp_groups[d.line_hl] = true end
  if d.virt_text then
    for _, chunk in ipairs(d.virt_text) do
      if chunk[2] then tmp_groups[chunk[2]] = true end
    end
  end
end
for _, g in ipairs({
  "NotesCheckbox", "NotesCheckboxDone", "NotesCalloutIcon",
  "NotesQuoteBar", "NotesFootnote", "NotesSubscript", "NotesSuperscript",
  "NotesMath", "NotesWikilinkIcon", "NotesImageIcon", "NotesTag",
  "NotesTableHeader", "NotesHr", "NotesFrontmatter",
}) do
  assert(tmp_groups[g], "synthetic renderer missing " .. g)
end
vim.api.nvim_buf_delete(tmp_buf, { force = true })

-- Toggle leaves the buffer source untouched.
local before = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
local enabled = render.toggle(buf)
assert(enabled == false, "toggle disables renderer")
assert(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") == before,
  "renderer must never modify source lines")
render.toggle(buf)
render.render(buf)

print("notes render spec: " .. #marks .. " extmarks, " .. overlays .. " overlays OK")
vim.cmd.qa()
