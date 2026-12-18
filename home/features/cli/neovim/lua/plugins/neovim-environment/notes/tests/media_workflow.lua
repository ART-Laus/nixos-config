-- Real decoders, synthetic files, no audio device, no vault writes.
local api = vim.api
local root = vim.fn.tempname()
vim.fn.mkdir(root .. '/Meta/Attachments','p')
vim.fn.mkdir(root .. '/Ideas','p')
local function fixture(file, args)
  local argv = vim.list_extend({'ffmpeg','-loglevel','error','-nostdin'},args)
  table.insert(argv, root .. '/Meta/Attachments/' .. file)
  local r = vim.system(argv):wait(10000)
  assert(r.code == 0,r.stderr)
end
local function wait(name, fn)
  assert(vim.wait(5000,fn,15),name)
end
local function run()
  for _, ext in ipairs({'png','gif','jpg','webp'}) do
    fixture('имя (1).'..ext,{'-f','lavfi','-i','testsrc2=size=160x80','-frames:v','1'})
  end
  local tone = {'-f','lavfi','-i','sine=duration=12','-c:a','libopus'}
  fixture('a.ogg',tone)
  fixture('b.opus',tone)
  fixture('clip.mp4',{'-f','lavfi','-i','testsrc2=size=160x160:rate=15',
    '-f','lavfi','-i','sine=duration=3','-shortest','-c:v','mpeg4'})
  local note = root..'/Ideas/Test.md'
  local lines = {'![](../Meta/attachments/имя%20(1).png)','![[имя (1).gif]]',
    '[[photo][Meta/Attachments/имя (1).jpg]]', '<img src="имя (1).webp">',
    '[Голосовое сообщение](../Meta/attachments/a.ogg)', '![['..root..'/Meta/Attachments/b.opus]]',
    '[Кружочек](../Meta/attachments/clip.mp4)', '9. Первый'}
  vim.fn.writefile(lines,note)
  package.loaded['minibuffer.providers'] = {register=function() end}
  local picker
  package.loaded.minibuffer={open=function(p) picker=p end}
  vim.g.mapleader=' '
  require('notes').setup({vault_path=root,media={audio_output='null'}})
  vim.cmd.edit(note)
  local b = api.nvim_get_current_buf()
  local tick = api.nvim_buf_get_changedtick(b)
  local wins,bufs = api.nvim_list_wins(),api.nvim_list_bufs()
  local function key(lhs) assert(vim.fn.maparg(lhs,'n',false,true).callback,lhs)() end
  local function at(row) api.nvim_win_set_cursor(0,{row,0}) end
  local function frame()
    local ns = api.nvim_get_namespaces().notes_media_visual
    assert(ns,'missing visual backend')
    for _,m in ipairs(api.nvim_buf_get_extmarks(b,ns,0,-1,{details=true})) do
      if m[4].virt_lines then return m[4].virt_lines,m[2] end
    end
  end
  local function screen()
    vim.cmd.redraw()
    local text={}
    for y=1,math.min(vim.o.lines-2,22) do
      for x=1,math.min(vim.o.columns,80) do text[#text+1]=vim.fn.screenstring(y,x) end
    end
    return table.concat(text)
  end
  assert(screen():find('имя (1).png',1,true),'rendered filename')
  assert(screen():find('a.ogg',1,true),'voice filename before playback')
  assert(vim.fn.maparg('<CR>','n',false,true).buffer~=1)
  assert(vim.fn.maparg('<CR>','i',false,true).desc=='Notes: smart list enter')
  assert(vim.fn.maparg(' nw<CR>','n',false,true).callback)
  assert(vim.fn.maparg(' nW','n',false,true).desc=='Notes: delete table column')
  for row=1,4 do
    at(row); key('gf')
    wait('frame '..row,frame)
    local f,r = frame()
    assert(r==row-1 and #f>1 and #f[1]>1 and f[1][1][2])
    assert(math.abs(#f[1]/#f-4)<0.6,'aspect ratio')
    if row==1 then
      assert(screen():find('▄',1,true),'visible image')
      vim.cmd('normal! Gzt'); assert(not screen():find('▄',1,true),'scrolled out')
      vim.cmd('normal! ggzt'); assert(screen():find('▄',1,true),'scrolled back')
    end
    vim.o.columns=32; vim.cmd('doautocmd VimResized')
    wait('resize',function() return frame() and #frame()[1]<=32 end)
    vim.o.columns=80; vim.cmd('doautocmd VimResized')
    key(' nwx'); assert(not frame())
  end
  key(' nl'); picker.load(nil,function(entries) picker.action(nil,entries[1]) end)
  wait('outgoing media',frame); key(' nwx')
  at(2); require('notes.actions').open_link_in_split(); wait('no split',frame); key(' nwx')
  at(3); require('notes.actions').open_link_in_tab(); wait('no tab',frame); key(' nwx')
  at(5); key(' n<CR>')
  local media = require('notes.media')
  local function state() return media.state() end
  wait('audio',function() return state().position>0.1 and state().duration>10 end)
  assert(media.status():find('a.ogg',1,true) and media.status():find('0:12',1,true))
  at(8); key(' nwp'); wait('paused',function() return state().phase=='paused' end)
  key(' nwl'); wait('seek',function() return state().position>=4 end)
  key(' nwh'); wait('back',function() return state().position<2 end)
  key(' nwj'); wait('volume',function() return state().volume==95 end)
  key(' nwk'); wait('volume',function() return state().volume==100 end)
  key(' nwn'); wait('next voice',function() return (state().path or ''):match('b.opus$') and state().phase=='playing' end)
  key(' nwb'); wait('previous voice',function() return (state().path or ''):match('a.ogg$') and state().phase=='playing' end)
  assert(vim.deep_equal(wins,api.nvim_list_wins()) and vim.deep_equal(bufs,api.nvim_list_bufs()))
  vim.cmd.enew(); wait('background audio',function() return state().position>0.3 end)
  api.nvim_set_current_buf(b)
  key(' nwq'); assert(state().phase=='idle')
  at(7); key('gf'); wait('video',frame)
  local first=frame()
  wait('moving video',function() return frame() and not vim.deep_equal(first,frame()) end)
  key(' nwp'); wait('pause video',function() return state().phase=='paused' end)
  key(' nwx'); assert(not frame()); key(' nww'); wait('restore frame',frame)
  key(' nwp'); wait('EOF',function() return state().phase=='idle' and not frame() end)
  assert(api.nvim_buf_get_changedtick(b)==tick and not vim.bo.modified and vim.deep_equal(lines,api.nvim_buf_get_lines(b,0,-1,false)))
  at(1); key('gf'); wait('image',frame)
  api.nvim_buf_set_lines(b,0,0,false,{'intro'})
  vim.cmd('doautocmd TextChanged'); assert(select(2,frame())==1)
  api.nvim_buf_set_lines(b,1,2,false,{'removed'})
  vim.cmd('doautocmd TextChanged'); assert(not frame())
  at(9); api.nvim_feedkeys(vim.keycode('A<CR>Второй<CR>Третий<Esc>'),'x',false)
  assert(vim.deep_equal(api.nvim_buf_get_lines(b,8,-1,false),{'9. Первый','10. Второй','11. Третий'}))
  assert(vim.deep_equal(vim.fn.readfile(note),lines))
  at(3); key('gf'); wait('preview before wipe',frame)
  api.nvim_buf_delete(b,{force=true})
  vim.cmd('doautocmd VimLeavePre')
end
local ok,err=xpcall(run,debug.traceback)
vim.fn.delete(root,'rf')
assert(ok,err)
print('notes media workflow OK')
