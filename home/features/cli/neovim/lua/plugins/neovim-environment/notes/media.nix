{ ... }:
{
  home.file.".config/nvim/lua/notes/media.lua".text = ''
-- notes/media.lua — Notes media subsystem: attachment parsing, path
-- resolution, UI helpers and keymap model. Playback lives in media_player,
-- inline image/video rendering in media_visual.

local M = {}
local parser = require("notes.parser")
local vault = require("notes.vault")
local cfg = require("notes.config")
local api = vim.api

local uv = vim.uv or vim.loop

M.IMAGE_EXT = { png = true, jpg = true, jpeg = true, webp = true, gif = true,
  bmp = true, tiff = true, tif = true, avif = true, ico = true }
M.AUDIO_EXT = { ogg = true, oga = true, opus = true, mp3 = true, wav = true,
  flac = true, aac = true, m4a = true, wma = true }
M.VIDEO_EXT = { mp4 = true, webm = true, mkv = true, mov = true, avi = true,
  m4v = true, wmv = true }

--- Attachment kind by target path/url.
function M.kind_of(target)
  local ext = (target or ""):match("%.(%w+)$") or (target or ""):match("%.(%w+)[?#]")
  if not ext then return nil end
  ext = ext:lower()
  if M.IMAGE_EXT[ext] then return "image" end
  if M.AUDIO_EXT[ext] then return "audio" end
  if M.VIDEO_EXT[ext] then return "video" end
  return nil
end

--- Attachments found on one line: { kind, target, s, e, raw }.
--- s/e are 1-based byte columns of the whole source span.
local function clean(target)
  local t = vim.trim(target):gsub('%s+"[^"]*"$', "")
  t = t:match('^<(.*)>$') or t
  return (t:gsub('\\([ ()%[%]#])', '%1'):gsub('&amp;', '&'))
end

local tags = { img=true, audio=true, video=true, source=true }
function M.parse_line(line)
  local out = {}
  if type(line) ~= "string" or line == "" then return out end
  local function add(s,e,target,text)
    target = clean(target)
    local kind = M.kind_of(target)
    if not kind then return end
    for _,a in ipairs(out) do if s<=a.e and e>=a.s then return end end
    out[#out+1] = {s=s,e=e,target=target,kind=kind,raw=line:sub(s,e),text=text}
  end
  local html = line:gsub('(`+)(.-)%1', function(t,x) return string.rep(' ',2*#t+#x) end)
  for s,tag,attrs,e in html:gmatch('()<(%a+)([^>]*)>()') do
    if tags[tag:lower()] then
      local src = attrs:match('%s[Ss][Rr][Cc]%s*=%s*(.+)')
      if src then
        local _,value = src:match([[^(["'])(.-)%1]])
        add(s,e-1,value or src:match('^%S+'):gsub('/$',""))
      end
    end
  end
  for _, l in ipairs(parser.links_in_line(line)) do
    add(l.col_start,l.col_end,l.target,l.text)
  end
  if #out==0 and not line:find('[`%[<]') and line:match('^%s*[/~%.]') then
    add(1,#line,line)
  end
  table.sort(out, function(a, b) return a.s < b.s end)
  return out
end

--- Attachments across buffer lines: adds .line (1-based).
function M.parse_lines(lines)
  local out = {}
  local fence
  for i, line in ipairs(lines or {}) do
    local f = line:match('^%s*(```+)') or line:match('^%s*(~~~+)')
    if f and not fence then fence=f
    elseif f and fence and f:sub(1,#fence)==fence and line:match('^%s*'..f..'%s*$') then fence=nil
    elseif not fence and line:find('%.') then
      for _, a in ipairs(M.parse_line(line)) do
        a.line = i
        out[#out + 1] = a
      end
    end
  end
  return out
end

--- Media attachment under cursor (0-based row/col like nvim_win_get_cursor).
function M.at(atts, row, col)
  for _, a in ipairs(atts or {}) do
    if a.line == row + 1 and col + 1 >= a.s and col + 1 <= a.e then return a end
  end
  return nil
end

--- Attachment list for a buffer.
function M.scan(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  return M.parse_lines(lines)
end

-- ── path resolution ───────────────────────────────────────────────────────
local R = {}

--- Absolute candidate path without touching the filesystem.
function R.resolve_path(target, note_path)
  target = clean(target):gsub('^file:///', '/'):gsub('^~/',uv.os_homedir()..'/')
  if target:match("^%a[%w+.-]*://") then return target end
  local base = note_path and vim.fn.fnamemodify(note_path, ":h") or vault.root()
  return vim.fs.normalize(target:sub(1,1)=='/' and target or vault.join(base,target), {expand_env=false})
end

function R.exists(path)
  if not path or path:match("^%a[%w+.-]*://") then return false end
  local st = uv.fs_stat(path)
  return st ~= nil and st.type=='file' and vim.fn.filereadable(path)==1
end

--- Find a real file: exact path first, then basename search in the vault.
--- Returns absolute path or nil.
function R.find(target, note_path, root)
  root = root or vault.root()
  target = clean(target)
  if target:match('^//') or (parser.is_url(target) and not target:match('^file:///')) then
    return nil,'Поддерживаются локальные файлы: '..target
  end
  local decoded = vim.uri_decode(target)
  if decoded:find('%z') then return nil,'Некорректный путь' end
  for _,name in ipairs({target,decoded}) do
    local p = R.resolve_path(name,note_path)
    if R.exists(p) then return p end
    if not name:match('^[/~]') and not name:match('^file:') then
      local alt = R.resolve_path(name,root..'/_.md')
      if R.exists(alt) then return alt end
      for _,candidate in ipairs({p,alt}) do
        local fixed = candidate:gsub('/[Mm]eta/[Aa]ttachments/', '/Meta/Attachments/')
        if R.exists(fixed) then return fixed end
      end
    end
  end
  if not decoded:find('/',1,true) then
    local matches = {}
    for rel,kind in vim.fs.dir(root,{depth=math.huge,skip=function(dir)
      return not vim.tbl_contains(cfg.migration.exclude_dirs,vim.fs.basename(dir))
    end}) do
      if kind=='file' and vim.fs.basename(rel)==decoded then
        matches[#matches+1]=vault.join(root,rel)
        if #matches==2 then break end
      end
    end
    if #matches>1 then return nil,'Несколько файлов, укажи путь: '..decoded end
    if #matches==1 and R.exists(matches[1]) then return matches[1] end
  end
  return nil,'Файл не найден или недоступен: '..target
end

M.resolve = R

-- ── UI helpers ────────────────────────────────────────────────────────────
local U = {}

function U.format_time(sec)
  if not sec or sec < 0 then sec = 0 end
  sec = math.floor(sec + 0.5)
  local h = math.floor(sec / 3600)
  local m = math.floor((sec % 3600) / 60)
  local s = sec % 60
  if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
  return string.format("%d:%02d", m, s)
end

function U.progress_bar(pos, dur, width)
  width = width or 5
  local filled = 0
  if dur and dur > 0 then
    filled = math.floor(math.min(1, math.max(0, pos / dur)) * width + 0.5)
  end
  return string.rep("■", filled) .. string.rep("□", width - filled)
end

M.ui = U

-- Media controls have a dedicated prefix: plain Enter belongs to tables/C-m.
local visual = require('notes.media_visual')
local ns = api.nvim_create_namespace('notes_media')
local player, active, last_frame
local function warn(msg) vim.notify('Notes: '..msg,vim.log.levels.WARN) end
local function note(buf)
  local name=api.nvim_buf_get_name(buf)
  return name:match('%.md$') and vault.is_inside(name)
end

function M.state() return player and player.state or {phase='idle'} end

function M.status()
  local s=M.state()
  if s.phase=='idle' or not s.path then return "" end
  local icon = s.phase=='paused' and 'Ⅱ' or s.phase=='loading' and '…' or '▶'
  local name = vim.fs.basename(s.path)
  if vim.fn.strchars(name)>26 then name='…'..vim.fn.strcharpart(name,vim.fn.strchars(name)-25) end
  return string.format('%s %s %s %s %s/%s %d%%',s.kind=='video' and 'Видео' or 'Аудио',
    name,icon,U.progress_bar(s.position,s.duration,8),U.format_time(s.position),U.format_time(s.duration),s.volume)
end

local function detach()
  if active and api.nvim_buf_is_valid(active.buf) then api.nvim_buf_clear_namespace(active.buf,ns,0,-1) end
  if visual.visible() and visual.visible().kind=='video' then visual.hide() end
  active,last_frame=nil,nil
end

local function changed()
  local state=M.state()
  if state.phase=='idle' then detach(); return end
  if not active or not api.nvim_buf_is_loaded(active.buf) then return end
  local text=M.status()
  if active.status==text then return end
  active.status=text
  local p=api.nvim_buf_get_extmark_by_id(active.buf,ns,active.id,{})
  if #p>0 then
    api.nvim_buf_set_extmark(active.buf,ns,p[1],p[2],{id=active.id,
      virt_text={{'  '..text,'NotesMedia'}},virt_text_pos='eol'})
  end
end

local function open(buf,a)
  local path,err=R.find(a.target,api.nvim_buf_get_name(buf))
  if not path then return warn(err) end
  local row,col=a.line-1,a.s-1
  if a.kind=='image' then
    local old=visual.visible()
    if old and old.buf==buf and old.path==path then
      local pos=visual.position()
      if pos and pos[1]==row and pos[2]==col then return visual.hide() end
    end
    visual.show(buf,row,col,path,'image')
    local shown=visual.visible()
    if shown then shown.target=a.target end
    return
  end
  if not player then
    player=require('notes.media_player').new({audio_output=(cfg.media or {}).audio_output,
      on_change=changed,on_error=warn,on_frame=function(file,frame)
        if file~=M.state().path then return end
        last_frame=frame
        visual.video(file,frame)
      end})
  end
  detach()
  active={buf=buf,target=a.target,id=api.nvim_buf_set_extmark(buf,ns,row,col,{})}
  if a.kind=='video' then
    visual.show(buf,row,col,path,a.kind)
    local shown=visual.visible()
    if shown then shown.target=a.target end
  end
  player:play(path,a.kind)
end

function M.open_target(target)
  local buf = api.nvim_get_current_buf()
  if not note(buf) then return false end
  local cleaned = clean(target)
  if not M.kind_of(cleaned) then return false end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local at_cursor = M.at(M.parse_lines({ api.nvim_get_current_line() }), 0, col)
  if at_cursor and at_cursor.target == cleaned then
    at_cursor.line = row
    open(buf, at_cursor)
    return true
  end
  for _, a in ipairs(M.scan(buf)) do
    if a.target == cleaned then
      open(buf, a)
      return true
    end
  end
  return false
end

-- Parse only the cursor line on ordinary follow, not a whole chat export.
function M.follow()
  local buf=api.nvim_get_current_buf()
  if not note(buf) then return false end
  local row,col=unpack(api.nvim_win_get_cursor(0))
  local a=M.at(M.parse_lines({api.nvim_get_current_line()}),0,col)
  if not a then return false end
  a.line=row
  open(buf,a)
  return true
end

local function adjacent(step)
  local buf=active and active.buf or api.nvim_get_current_buf()
  if not note(buf) then return warn('Открой заметку с голосовыми сообщениями') end
  local pos=active and api.nvim_buf_get_extmark_by_id(buf,ns,active.id,{})
  local row,col=unpack(pos or {vim.fn.line('.')-1,vim.fn.col('.')-1})
  local list=M.scan(buf)
  for i=step==1 and 1 or #list,step==1 and #list or 1,step do
    local a=list[i]
    if a.kind=='audio' and ((a.line-1-row)*step>0 or (a.line==row+1 and (a.s-1-col)*step>0)) then
      return open(buf,a)
    end
  end
  warn('Нет других аудиовложений в этом направлении')
end

local function restore()
  local v=visual.visible()
  if v and v.hidden then return visual.conceal(false) end
  if active and M.state().kind=='video' then
    local p=api.nvim_buf_get_extmark_by_id(active.buf,ns,active.id,{})
    if #p==0 then return end
    visual.show(active.buf,p[1],p[2],M.state().path,'video')
    local shown=visual.visible()
    if shown then shown.target=active.target end
    if last_frame then visual.video(M.state().path,last_frame) end
  else M.follow() end
end

M.actions = {
  {'open','<CR>','Open attachment',function() if not M.follow() then warn('Под курсором нет медиа') end end},
  {'pause','p','Play / pause',function() if M.state().phase=='idle' then M.follow() else player:toggle() end end},
  {'stop','q','Stop',function() if player then player:stop(); detach() end end},
  {'back','h','Seek −5 s',function() if player then player:seek(-5) end end},
  {'forward','l','Seek +5 s',function() if player then player:seek(5) end end},
  {'down','j','Volume −5',function() if player then player:volume(-5) end end},
  {'up','k','Volume +5',function() if player then player:volume(5) end end},
  {'next','n','Next audio',function() adjacent(1) end},
  {'prev','b','Previous audio',function() adjacent(-1) end},
  {'hide','x','Hide preview',function() visual.conceal(true) end},
  {'show','w','Show preview',restore},
}
M.keys={}
for _,a in ipairs(M.actions) do M.keys[#M.keys+1]='w'..a[2] end

function M.setup()
  local group=api.nvim_create_augroup('NotesMedia',{clear=true})
  local function on(events,fn) api.nvim_create_autocmd(events,{group=group,callback=fn}) end
  on({'BufWinEnter','VimResized','WinResized'},function() visual.refresh() end)
  on('ColorScheme',function() visual.reset_colors() end)
  on({'BufUnload','BufWipeout','TextChanged','TextChangedI','BufReadPost'},function(ev)
    local function invalid(item,p)
      if not item or item.buf~=ev.buf then return false end
      if ev.event=='BufUnload' or ev.event=='BufWipeout' or not p or #p==0 then return true end
      local line=api.nvim_buf_get_lines(ev.buf,p[1],p[1]+1,false)[1]
      local a=M.at(M.parse_lines({line}),0,p[2])
      return not a or a.target~=item.target
    end
    local v=visual.visible()
    if v and v.buf==ev.buf and invalid(v,visual.position()) then visual.hide() end
    if active and active.buf==ev.buf and invalid(active,api.nvim_buf_get_extmark_by_id(ev.buf,ns,active.id,{})) then
      detach()
    end
  end)
  on('VimLeavePre',function()
    detach(); visual.hide(); visual.cleanup()
    if player then player:close(); player=nil end
  end)
end

return M

'';
}
