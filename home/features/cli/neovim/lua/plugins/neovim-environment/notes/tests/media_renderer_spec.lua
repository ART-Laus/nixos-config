-- media_renderer_spec.lua — renderer backend contract/selection (source Lua).
local failures, checks = {}, 0
local function ok(c, m) checks = checks + 1; if not c then failures[#failures + 1] = m end end
local function eq(a, b, m) ok(a == b, string.format('%s: expected %s got %s', m, vim.inspect(b), vim.inspect(a))) end

local visual = require('notes.media_visual')
local kitty = require('notes.media_renderer_kitty')
local ala = require('notes.media_renderer_alacritty')
local fb = require('notes.media_renderer_fallback')
local cfg = require('notes.config')
local api = vim.api
vim.o.termguicolors = true

for _, r in ipairs({ kitty, ala, fb }) do
  for _, method in ipairs({ 'capabilities', 'available', 'supports', 'render', 'update', 'clear', 'clear_all', 'setup', 'cleanup' }) do
    ok(type(r[method]) == 'function', r.name .. ' missing ' .. method)
  end
  ok(type(r.capabilities()) == 'table', r.name .. ' capabilities table')
end
eq(kitty.supports('audio'), false, 'kitty audio not supported')
ok(kitty.supports('image') and kitty.supports('video'), 'kitty image/video')
eq(ala.supports('audio'), false, 'alacritty audio not supported')
ok(fb.supports('audio'), 'fallback supports audio')
eq(fb.capabilities().graphics, false, 'fallback no graphics cap')

local function cp(s, i) return vim.fn.char2nr(vim.fn.strcharpart(s, i, 1)) end
local seq = kitty.transmit(42, string.rep('\1\2\3', 3000), 100, 100)
ok(select(2, seq:gsub('\27\\', '')) >= 2, 'large image is chunked')
ok(seq:find('a=t,f=24,t=d,i=42,q=2,s=100,v=100', 1, true) ~= nil, 'first chunk carries control data')
ok(seq:find('m=0', 1, true) ~= nil, 'final chunk closes m=0')
ok(seq:find(',m=1', 1, true) ~= nil, 'has continuation chunk')
local small = kitty.transmit(1, string.char(1,2,3), 1, 1)
ok(select(2, small:gsub('\27\\', '')) == 1, 'tiny image single APC')
ok(kitty.virtual_placement(9, 12, 8):find('a=p,U=1,i=9,c=12,r=8', 1, true) ~= nil, 'virtual placement')
ok(kitty.delete_image(9, true):find('a=d,d=I,i=9', 1, true) ~= nil, 'delete frees image data')
ok(kitty.delete_image(9, false):find('a=d,d=i,i=9', 1, true) ~= nil, 'soft delete keeps data')
local cell = kitty.placeholder_cell(0, 0)
eq(cp(cell, 0), 0x10EEEE, 'placeholder codepoint')
eq(cp(cell, 1), 0x0305, 'diacritic 0')
eq(cp(cell, 2), 0x0305, 'diacritic 0 again')
eq(cp(kitty.placeholder_cell(1, 0), 1), 0x030D, 'diacritic 1')
eq(#kitty.DIACRITICS, 297, 'diacritic table size')

-- selection
visual.register('test_kitty_ok', { name = 'tk', available = function() return true end,
  supports = function(_, k) return k ~= 'audio' end, setup = function() end,
  render = function() end, update = function() end, clear = function() end,
  clear_all = function() end, cleanup = function() end, capabilities = function() return {} end })
eq(select(1, visual.select({ renderer = 'test_kitty_ok' })), 'test_kitty_ok', 'manual ok backend')
local unk_name, unk_reason = visual.select({ renderer = 'no_such' })
eq(unk_name, nil, 'unknown backend rejected')
ok((unk_reason or ''):find('неизвестный renderer', 1, true) ~= nil, 'unknown backend message')

local ok_k, ok_a, ok_f = kitty.available, ala.available, fb.available
kitty.available, ala.available, fb.available = function() return false, 'нет' end, function() return false, 'нет' end, fb.available
eq(select(1, visual.select({ renderer = 'auto' })), 'fallback', 'auto falls through to fallback')
local name, reason = visual.select({ renderer = 'alacritty' })
eq(name, nil, 'manual backend not silently replaced')
ok((reason or ''):find('alacritty недоступен', 1, true) ~= nil, 'manual failure message')
cfg.media.allow_fallback = true
local name2, reason2 = visual.select({ renderer = 'alacritty' })
eq(name2, 'fallback', 'allow_fallback downgrades')
ok((reason2 or ''):find('включён fallback', 1, true) ~= nil, 'downgrade is announced')
cfg.media.allow_fallback = false
kitty.available, ala.available, fb.available = ok_k, ok_a, ok_f
visual.reset_backend()

-- kitty render via sink
local out = {}
kitty._sink = function(data) out[#out + 1] = data return true end
local buf = api.nvim_create_buf(false, true)
api.nvim_buf_set_lines(buf, 0, -1, false, { 'anchor line' })
local anchor = { buf = buf, ns = visual.ns_id(), id = api.nvim_buf_set_extmark(buf, visual.ns_id(), 0, 0, {}) }
local media = { id = 1, buf = buf, kind = 'image', path = '/tmp/x.png',
  width = 8, height = 8, frame = string.rep('\255\0\0', 8 * 8), cols = 4, rows = 4, anchor = anchor }
kitty.render(media)
ok(#out > 0, 'kitty render through sink')
local joined = table.concat(out)
ok(joined:find('a=t,f=24', 1, true) ~= nil, 'kitty transmitted image')
ok(joined:find('a=p,U=1', 1, true) ~= nil, 'kitty virtual placement')
out = {}
kitty._sink = function(data) out[#out + 1] = data return true end
kitty.render(media)
ok(table.concat(out):find('a=d,d=I', 1, true) ~= nil, 'kitty cleaned previous image')
kitty.clear_all()
local km = api.nvim_buf_get_extmarks(buf, visual.ns_id(), 0, -1, { details = true })
ok(#km == 1 and km[1][4].virt_lines == nil, 'kitty clear_all clears virt_lines')
kitty._sink = nil

-- alacritty half-block render
local ala_ns = api.nvim_create_namespace('ala_test')
local a_anchor = { buf = buf, ns = ala_ns, id = api.nvim_buf_set_extmark(buf, ala_ns, 0, 0, {}) }
ala.render({ id = 2, buf = buf, kind = 'image', path = '/tmp/x.png',
  width = 8, height = 8, frame = string.rep('\255\0\0', 8 * 8), cols = 4, rows = 4, anchor = a_anchor })
local am = api.nvim_buf_get_extmarks(buf, ala_ns, 0, -1, { details = true })
eq(#am, 1, 'one alacritty extmark')
eq(am[1][4].virt_lines[1][1][1], '▄', 'half block char')
ala.clear_all()

-- fallback label
api.nvim_buf_clear_namespace(buf, ala_ns, 0, -1)
local f_anchor = { buf = buf, ns = ala_ns, id = api.nvim_buf_set_extmark(buf, ala_ns, 0, 0, {}) }
fb.render({ id = 3, buf = buf, kind = 'video', path = '/tmp/кружочек.mp4', width = 100, height = 200, anchor = f_anchor })
local fm = api.nvim_buf_get_extmarks(buf, ala_ns, 0, -1, { details = true })
ok(#fm == 1, 'fallback extmark')
ok(fm[1][4].virt_lines[1][1][1]:find('кружочек.mp4', 1, true), 'fallback label name')

api.nvim_buf_delete(buf, { force = true })
if #failures > 0 then
  io.stderr:write('media renderer spec FAILED:\n  ' .. table.concat(failures, '\n  ') .. '\n')
  vim.cmd('cquit 1')
else
  print('notes media renderer spec: ' .. checks .. ' checks OK')
end
vim.cmd('qa!')
