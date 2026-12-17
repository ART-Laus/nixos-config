local root = vim.fn.tempname()
vim.fn.mkdir(root .. '/Ideas', 'p')
local function write(path, text)
  assert(vim.fn.writefile(vim.split(text, '\n', {plain=true}), path, 'b') == 0)
end
local function read(path) return table.concat(vim.fn.readfile(path, 'b'), '\n') end
local source = root .. '/Ideas/Source.md'
local target = root .. '/Ideas/Target.md'
local intro = '---\r\ntitle: "[[Target]]"\r\n---\r\n````md\r\n```\r\n[[Target]]\r\n````\r\n'
local tail = ' [[Missing]] [[Target#no]] [[Name][Ideas/Target.md]]'
local before = intro .. '`[[Target]]` [[Target]] [[Target|Title]] [a](https://example.org/a_(b))' .. tail
write(source, before)
write(target, '# Heading')
local providers = {}
package.loaded['minibuffer.providers'] = {register=function(k,v) providers[k]=v end}
local opened
package.loaded.minibuffer = {open=function(p) opened=p end}
vim.g.mapleader = ' '
local notes = require('notes')
notes.setup({vault_path=root})
vim.cmd.edit(source)
vim.bo.filetype='markdown'
local problems = {}
local function test(name, cb)
  local ok, err = pcall(cb)
  if not ok then problems[#problems+1]=name .. ': ' .. tostring(err) end
end
test('outgoing and outline shortcuts', function()
  vim.fn.maparg(' nl','n',false,true).callback()
  assert(opened.title=='Outgoing links', opened.title)
  vim.fn.maparg(' no','n',false,true).callback()
  assert(opened.title=='Headings', opened.title)
end)
test('protected regions and migration', function()
  local m = require('notes.migrate')
  local r = m.scan()
  assert(read(source)==before)
  assert(r.candidates==3, r.candidates .. ' candidates instead of 3')
  assert(r.unresolved==2 and r.existing==1 and r.scanned==2)
  write(source,before..' changed')
  assert(not pcall(m.apply,r) and read(source)==before..' changed')
  write(source,before)
  assert(m.apply(r).links==3)
  assert(read(source)==intro .. '`[[Target]]` [[Target][Ideas/Target.md]] [[Title][Ideas/Target.md]] [[a][https://example.org/a_(b)]]' .. tail)
  assert(m.scan().candidates==0)
end)
test('table keys, numeric sort and restored Enter', function()
  vim.api.nvim_buf_set_lines(0,0,-1,false,{'| n |','|---|','| 12 |','| 3 |','| 5 |','end'})
  vim.api.nvim_win_set_cursor(0,{3,2})
  vim.cmd('doautocmd CursorMoved')
  assert(vim.fn.maparg('<Tab>','n',false,true).buffer==1)
  vim.fn.maparg(' nS','n',false,true).callback()
  assert(vim.api.nvim_get_current_line():match('^| 3 '))
  vim.api.nvim_win_set_cursor(0,{6,0})
  vim.cmd('doautocmd CursorMoved')
  assert(vim.fn.maparg('<CR>','n',false,true).buffer~=1)
end)
test('deduplicated and formatting keymaps', function()
  local removed = { ' np', ' n[', ' n]', ' nk', ' nu', ' nT', ' ns' }
  for _, lhs in ipairs(removed) do
    local m = vim.fn.maparg(lhs, 'n', false, true)
    assert(vim.tbl_isempty(m), 'removed keymap still mapped: ' .. lhs)
  end
  assert(vim.fn.maparg(' n>', 'n', false, true).buffer == 1)
  assert(vim.fn.maparg(' n<', 'n', false, true).buffer == 1)
  assert(vim.fn.maparg(' nW', 'n', false, true).buffer == 1)

  vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'hello world' })
  vim.api.nvim_win_set_cursor(0, { 1, 1 })
  vim.fn.maparg(' nB', 'n', false, true).callback()
  assert(vim.api.nvim_get_current_line() == '**hello** world', vim.api.nvim_get_current_line())
  vim.fn.maparg(' nB', 'n', false, true).callback()
  assert(vim.api.nvim_get_current_line() == 'hello world', vim.api.nvim_get_current_line())

  vim.fn.maparg(' nI', 'n', false, true).callback()
  assert(vim.api.nvim_get_current_line() == '*hello* world', vim.api.nvim_get_current_line())
  vim.fn.maparg(' nI', 'n', false, true).callback()
  assert(vim.api.nvim_get_current_line() == 'hello world', vim.api.nvim_get_current_line())

  vim.fn.maparg(' nX', 'n', false, true).callback()
  assert(vim.api.nvim_get_current_line() == '~~hello~~ world', vim.api.nvim_get_current_line())
  vim.fn.maparg(' nX', 'n', false, true).callback()
  assert(vim.api.nvim_get_current_line() == 'hello world', vim.api.nvim_get_current_line())

  vim.fn.maparg(' nU', 'n', false, true).callback()
  assert(vim.api.nvim_get_current_line() == '<u>hello</u> world', vim.api.nvim_get_current_line())
  vim.fn.maparg(' nU', 'n', false, true).callback()
  assert(vim.api.nvim_get_current_line() == 'hello world', vim.api.nvim_get_current_line())
end)
assert(#problems==0,table.concat(problems,'\n'))
print('notes workflow OK')
