-- extended spec: tables, outline, properties, templater, registry
local failures, checks = {}, 0
local function ok(c,m) checks = checks + 1 if not c then failures[#failures+1] = m end end
local function eq(a,b,m) ok(a==b, string.format('%s: expected %s got %s', m, vim.inspect(b), vim.inspect(a))) end

package.loaded['minibuffer'] = { open=function() end, prompt=function(o) if o.on_submit then o.on_submit('x') end end, choice=function() end }
package.loaded['minibuffer.providers'] = { register=function() return true end }

local tables = require('notes.tables')
local outline = require('notes.outline')
local properties = require('notes.properties')
local templater = require('notes.templater')
local registry = require('notes.commands_registry')
local cfg = require('notes.config')

-- ── tables ────────────────────────────────────────────────────────────────
local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
  'before',
  '| Name | Age |',
  '|---|---|',
  '| bob | 9 |',
  '| alice | 10 |',
  'after',
})
ok(tables.in_table(buf, 3), 'in_table mid')
ok(not tables.in_table(buf, 1), 'in_table outside')
local first, last = tables.table_range(buf, 4)
eq(first, 2, 'table range first')
eq(last, 5, 'table range last')

-- format aligns columns
vim.api.nvim_set_current_buf(buf)
vim.api.nvim_win_set_cursor(0, {3,0})
ok(tables.format(buf), 'format ok')
local l2 = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1]
eq(l2, '| Name  | Age |', 'format header aligned')
local l5 = vim.api.nvim_buf_get_lines(buf, 4, 5, false)[1]
eq(l5, '| alice | 10  |', 'format data aligned')

-- next cell navigation
vim.api.nvim_win_set_cursor(0, {2, 2})
ok(tables.next_cell(), 'next cell')
eq(vim.api.nvim_win_get_cursor(0)[1], 2, 'same row after next cell')
ok(vim.api.nvim_win_get_cursor(0)[2] >= 8, 'cursor at second cell start')
-- wraps to next row
ok(tables.next_cell(), 'wrap next cell')
eq(vim.api.nvim_win_get_cursor(0)[1], 4, 'moved to next data row')
-- enter at last row appends
vim.api.nvim_win_set_cursor(0, {5, 2})
ok(tables.enter(), 'enter appends row')
eq(#vim.api.nvim_buf_get_lines(buf,0,-1,false), 7, 'row appended')
ok(vim.api.nvim_buf_get_lines(buf,5,6,false)[1]:find('|  ',1,true) ~= nil, 'new row is table row')

-- add/delete row & column
vim.api.nvim_win_set_cursor(0, {4, 2})
ok(tables.add_row_below(), 'add row below')
local nlines = vim.api.nvim_buf_get_lines(buf,0,-1,false)
eq(#nlines, 8, 'row count after add')
ok(tables.delete_row(), 'delete row')
eq(#vim.api.nvim_buf_get_lines(buf,0,-1,false), 7, 'row count after delete')
ok(tables.add_column_right(), 'add column')
local hdr = vim.api.nvim_buf_get_lines(buf,1,2,false)[1]
eq(select(2, hdr:gsub("|", "")), 4, 'three cells after column add')
vim.api.nvim_win_set_cursor(0, {2, 2})
tables.format(buf)
ok(tables.delete_column(), 'delete column')
hdr = vim.api.nvim_buf_get_lines(buf,1,2,false)[1]
eq(select(2, hdr:gsub("|", "")), 3, 'two cells after column delete')

-- sort
vim.api.nvim_buf_set_lines(buf, 1, -1, false, {
  '| Name | Age |',
  '|---|---|',
  '| bob | 9 |',
  '| alice | 10 |',
})
vim.api.nvim_win_set_cursor(0, {4, 2})
ok(tables.sort_column(true), 'sort asc')
eq(vim.api.nvim_buf_get_lines(buf,3,4,false)[1], '| alice | 10  |', 'sorted first')
ok(tables.sort_column(false), 'sort desc')
eq(vim.api.nvim_buf_get_lines(buf,3,4,false)[1], '| bob   | 9   |', 'sorted desc first')

-- ── outline ───────────────────────────────────────────────────────────────
local ob = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(ob, 0, -1, false, {
  '# A',
  'a1',
  '## A1',
  'a2',
  '## A2',
  'a3',
  '# B',
  'b1',
})
vim.api.nvim_set_current_buf(ob)
vim.api.nvim_win_set_cursor(0, {3, 0}) -- ## A1
local f, l, lvl = outline.section_range(ob, 3)
eq(f, 3, 'section first')
eq(l, 4, 'section last')
eq(lvl, 2, 'section level')
-- move section down
ok(outline.move_section(1), 'move section down')
local lines = vim.api.nvim_buf_get_lines(ob, 0, -1, false)
eq(lines[5], '## A1', 'section moved after A2')
eq(lines[6], 'a2', 'A2 body follows')
-- promote whole subtree
vim.api.nvim_win_set_cursor(0, {5, 0})
ok(outline.promote(), 'promote')
lines = vim.api.nvim_buf_get_lines(ob, 0, -1, false)
ok(lines[5]:find('^# ') ~= nil, 'demoted heading became level lower')
-- demote back
vim.api.nvim_win_set_cursor(0, {5, 0})
ok(outline.demote(), 'demote')

-- ── properties ────────────────────────────────────────────────────────────
local pb = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(pb, 0, -1, false, { '# Plain note', 'text' })
properties.set(pb, 'status', 'draft')
local fm = vim.api.nvim_buf_get_lines(pb, 0, 4, false)
eq(fm[1], '---', 'frontmatter created')
eq(fm[2], 'status: draft', 'property written')
eq(fm[3], '---', 'frontmatter closed')
properties.set(pb, 'status', 'published')
eq(vim.api.nvim_buf_get_lines(pb,1,2,false)[1], 'status: published', 'property updated')
properties.set(pb, 'tags', 'a, b c')
eq(vim.api.nvim_buf_get_lines(pb,2,3,false)[1], 'tags: "a, b c"', 'quoted value')
local props = properties.get(pb)
eq(props.status, 'published', 'get property')
eq(props.tags, 'a, b c', 'get quoted property')
ok(properties.delete(pb, 'tags'), 'delete property')
eq(properties.get(pb).tags, nil, 'property gone')

-- ── templater ─────────────────────────────────────────────────────────────
local tb = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(tb)
local ctx = {}
local rendered = templater.render('Hello <% tp.file.title %> on <% tp.date.now("YYYY-MM-DD") %>', { title='MyNote' })
ok(rendered:find('Hello MyNote on %d%d%d%d%-%d%d%-%d%d') ~= nil, 'templater date+title: ' .. rendered)
-- exec blocks dropped
local r2 = templater.render('<%* const x = 1; %>safe', {})
eq(r2, 'safe', 'exec block dropped')
-- unknown expression dropped
local r3 = templater.render('a<% tp.unknown.thing() %>b', {})
eq(r3, 'ab', 'unknown expression dropped')
-- cursor marker
local r4, c4 = templater.render('x<% tp.file.cursor() %>y', {})
ok(r4:find('\1CURSOR1\1', 1, true) ~= nil, 'cursor marker emitted')

-- move token resolution
ctx = { title='T' }
local r5 = templater.render('move <% tp.file.move("Daily/<% tp.date.now(\\"DD.MM.YYYY\\") %>.md") %>', ctx)
ok(ctx.move ~= nil or r5 == 'move ', 'move captured')

-- ── registry ──────────────────────────────────────────────────────────────
local notes_mod = require('notes')
local R = registry.build(notes_mod)
-- every Obsidian hotkey id from the audit resolves
local ids = {
  'editor:toggle-checklist-status','obsidian-tasks-plugin:edit-task','calendar:reveal-active-note',
  'insert-template','callout-integrator:callout-integrate','obsidian-text-format::private:uppercase',
  'obsidian-text-format::private:lowercase','editor:insert-callout','highlightr-plugin:Blue','highlightr-plugin:Cyan',
  'highlightr-plugin:Green','highlightr-plugin:Grey','highlightr-plugin:Orange','highlightr-plugin:Pink',
  'highlightr-plugin:Purple','highlightr-plugin:Red','templater-obsidian:replace-in-file-templater',
  'highlightr-plugin:unhighlight','highlightr-plugin:Yellow','translate:translator-selection-default',
  'editor:toggle-strikethrough','editor:toggle-bullet-list','templater-obsidian:99 - Meta/00 - Templates/(TEMPLATE) alt md link.md',
  'templater-obsidian:99 - Meta/00 - Templates/(TEMPLATE) md link.md','obsidian-excalidraw-plugin:insert-link',
  'obsidian-transcription:obsidian-transcription-transcribe-specific-file-in-view','templater-obsidian:insert-templater',
  'omnisearch:show-modal','obsidian-outliner:indent-list','obsidian-outliner:move-list-item-down',
  'obsidian-outliner:move-list-item-up','obsidian-outliner:system-info','obsidian-outliner:unfold',
  'obsidian-outliner:outdent-list','obsidian-outliner:fold','callout-manager:manage-callouts','editor:insert-link',
  'templater-obsidian:99 - Meta/00 - Templates/Better link inserter.md','shortcuts-extender:heading-1',
  'shortcuts-extender:heading-2','shortcuts-extender:heading-3','shortcuts-extender:heading-4',
  'shortcuts-extender:heading-5','shortcuts-extender:heading-6','shortcuts-extender:shortcut-python-code',
  'obsidian-text-format:heading-lower','daily-notes','quick-explorer:browse-current','quick-explorer:go-first',
  'quick-explorer:go-last','quick-explorer:go-next','quick-explorer:go-prev','neighbouring-files:folder-down',
  'neighbouring-files:folder-up','neighbouring-files:next','neighbouring-files:prev','file-explorer:move-file',
  'app:toggle-left-sidebar','app:toggle-right-sidebar','app:go-back','app:go-forward','workspace:new-tab',
  'editor:open-link-in-new-leaf','editor:open-link-in-new-split','switcher:open',
  'file-explorer:new-file','file-explorer:new-file-in-new-pane',
}
for _, id in ipairs(ids) do
  ok(R[id] ~= nil, 'registry has ' .. id)
  ok(type(R[id].action) == 'function', 'registry action callable: ' .. id)
end
ok(#ids >= 60, 'audit id count sanity')
-- provider builds entries
local prov = registry.provider(notes_mod)
local done_entries
prov.load({}, function(e) done_entries = e end)
ok(#done_entries >= #ids, 'provider lists all commands')

if #failures == 0 then
  print(string.format('notes spec2: %d checks OK', checks))
else
  print(string.format('notes spec2: %d/%d FAILED', #failures, checks))
  for _, f in ipairs(failures) do print('  - ' .. f) end
  vim.cmd('cquit 1')
end
