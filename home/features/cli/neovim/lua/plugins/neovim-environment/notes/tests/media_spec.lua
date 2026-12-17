-- media_spec.lua — parser + resolver + ui regression tests (source Lua).
local failures, checks = {}, 0
local function ok(c, m) checks = checks + 1; if not c then failures[#failures + 1] = m end end
local function eq(a, b, m)
  ok(a == b, string.format('%s: expected %s got %s', m, vim.inspect(b), vim.inspect(a)))
end

local media = require('notes.media')
local parse = { lines = media.parse_lines, line = media.parse_line }
local resolve = media.resolve

-- ── parser: attachment formats ────────────────────────────────────────────
local lines = {
  '![[photo.png]]',
  '![[audio_1.ogg|alias]]',
  '![|300](../Meta/attachments/photo_56.jpg)',
  '[Голосовое сообщение](../Meta/attachments/audio_228.ogg)',
  '![](https://example.com/pic.webp)',
  '<video src="../files/clip.mp4"></video>',
  '![[IMG_5054.mp4]]',
  'inline `![[not-an-attachment.png]]` ignored',
  '![photo](img_with spaces.png)',
  '[[not-media-note.pdf]]',
  'prefix ![[one.ogg]] middle ![[two.mp3]] suffix',
}
local all = parse.lines(lines)
eq(#all, 10, 'media attachments found')
local kinds = {}
for _, a in ipairs(all) do kinds[a.kind] = (kinds[a.kind] or 0) + 1 end
eq(kinds.image, 4, 'image attachments count')
eq(kinds.audio, 4, 'audio attachments count')
eq(kinds.video, 2, 'video attachments count')
eq(all[1].target, 'photo.png', 'wiki target')
ok(all[1].target ~= nil, 'wiki target present')
eq(all[1].line, 1, 'wiki line')
eq(all[2].target, 'audio_1.ogg', 'wiki alias strips alias')
eq(all[3].target, '../Meta/attachments/photo_56.jpg', 'md image target')
eq(all[4].target, '../Meta/attachments/audio_228.ogg', 'md link target')
ok(all[5].target:match('^https://'), 'url target kept')
eq(all[6].target, '../files/clip.mp4', 'HTML src')
eq(all[7].target, 'IMG_5054.mp4', 'mp4 embed target')
eq(all[8].target, 'img_with spaces.png', 'spaces target')
eq(all[9].target, 'one.ogg', 'first inline')
eq((all[10] or {}).target, 'two.mp3', 'second inline attachment')
eq(#parse.lines({'~~~md','![[demo.png]]','~~~','`<img src="x.jpg">`'}),0,'skip code')
eq(#parse.line([[<AUDIO SRC='x.opus'> <source src="y.oga"> <img src=a.gif>]]),3,'HTML variants')

-- ── resolve paths ────────────────────────────────────────────────────────
local root = '/home/artlaus/Documents/ALN'
local cur = root .. '/Ideas/test.md'
eq(resolve.resolve_path('photo.png', cur), root .. '/Ideas/photo.png', 'relative to note')
eq(resolve.resolve_path('Meta/Attachments/x.png', cur), root .. '/Ideas/Meta/Attachments/x.png', 'relative keeps folder scope; find() covers vault search')
eq(resolve.resolve_path(root .. '/abs.png', cur), root .. '/abs.png', 'absolute kept')
eq(resolve.resolve_path('sub dir/Music 01.mp3', cur), root .. '/Ideas/sub dir/Music 01.mp3', 'spaces kept')
eq(resolve.resolve_path('../Meta/Attachments/a.ogg', cur), root .. '/Meta/Attachments/a.ogg', 'parent relative')
eq(resolve.resolve_path('https://x/y.png', cur), 'https://x/y.png', 'url untouched')

-- ── resolve existing files ───────────────────────────────────────────────
local tmp = vim.fn.tempname() .. '-media-spec'
vim.fn.mkdir(tmp .. '/sub', 'p')
vim.fn.writefile({ 'x' }, tmp .. '/pic.png')
vim.fn.writefile({ 'x' }, tmp .. '/sub/a.ogg')
local note = tmp .. '/note.md'
vim.fn.writefile({ '![[pic.png]]', '![[a.ogg]]' }, note)
eq(resolve.exists(tmp .. '/pic.png'), true, 'exists pic')
eq(resolve.exists(tmp .. '/missing.png'), false, 'missing file')
eq(resolve.find('pic.png', note, tmp), tmp .. '/pic.png', 'find by exact path')
eq(resolve.find('a.ogg', note, tmp), tmp .. '/sub/a.ogg', 'find by basename')
eq(resolve.find('missing.png', note, tmp), nil, 'not found')
vim.fn.mkdir(tmp .. '/Meta/Attachments','p')
vim.fn.writefile({'x'},tmp .. '/Meta/Attachments/a.ogg')
eq(resolve.find('a.ogg', note, tmp),nil,'ambiguous basenames do not play a random file')
eq(resolve.find('../Meta/attachments/a.ogg',tmp..'/sub/n.md',tmp),tmp..'/Meta/Attachments/a.ogg','Telegram export case')
eq(resolve.find('Meta/Attachments/a.ogg',tmp..'/sub/n.md',tmp),tmp..'/Meta/Attachments/a.ogg','vault relative')
eq(resolve.find('/missing/abs/a.ogg',note,tmp),nil,'never substitute another absolute path')
vim.fn.writefile({'x'},tmp .. '/sub/и (1)#.ogg')
eq(resolve.find('sub/и%20(1)%23.ogg',note,tmp),tmp..'/sub/и (1)#.ogg','encoded filename')
vim.fn.delete(tmp, 'rf')

-- ── parse inline on one line ─────────────────────────────────────────────
local inline = parse.line('a ![[x.png|200]] b [v](clips/v.mp4) c ![[voice.oga]]')
eq(#inline, 3, 'three inline attachments')
eq(inline[1].s, 3, 'inline first col')
eq(inline[2].kind, 'video', 'inline video kind')
eq(inline[3].kind, 'audio', 'oga audio kind')

-- ── UI: formatting and item lookup ───────────────────────────────────────
local fake = {
  { line = 1, kind = 'audio', target = 'a.ogg', s = 1, e = 12 },
  { line = 3, kind = 'image', target = 'p.png', s = 3, e = 12 },
}
eq(media.ui.format_time(0), '0:00', 'time zero')
eq(media.ui.format_time(65.4), '1:05', 'time minutes')
eq(media.ui.format_time(3661), '1:01:01', 'time hours')
eq(media.ui.format_time(nil), '0:00', 'time nil')
eq(media.ui.progress_bar(0, 10, 5), '□□□□□', 'progress empty')
eq(media.ui.progress_bar(5, 10, 5), '■■■□□', 'progress half')
eq(media.ui.progress_bar(10, 10, 5), '■■■■■', 'progress full')
eq(media.at(fake, 0, 4).target, 'a.ogg', 'find media by cursor')
eq(media.at(fake, 2, 5).target, 'p.png', 'find image by cursor')
eq(media.at(fake, 1, 0), nil, 'no media on empty line')

-- ── keymap collision check against existing Notes mappings ───────────────
local occupied = {}
for _, k in ipairs({ 'c','B','I','X','U','1','2','3','4','5','6','x','Q','A','V','v','P','C','e','F','J','K','H','L','D','W','S','R','j','h','{','}','z','Z','+','-','>','<','O','q','f','g','d','b','o','n','t','l','i','r','m','M' }) do
  occupied[k] = true
end
for _, k in ipairs(media.keys) do
  ok(not occupied[k], 'media key conflicts with Notes: ' .. k)
end
-- no Alt bindings required
for _, k in ipairs(media.keys) do
  ok(not k:match('<A%-'), 'no alt binding: ' .. k)
end

if #failures > 0 then
  io.stderr:write('media spec FAILED:\n  ' .. table.concat(failures, '\n  ') .. '\n')
  vim.cmd('cquit 1')
else
  print('notes media spec: ' .. checks .. ' checks OK')
end
vim.cmd('qa!')
