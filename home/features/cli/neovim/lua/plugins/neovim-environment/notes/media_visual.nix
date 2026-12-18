{ ... }:
{
  home.file.".config/nvim/lua/notes/media_visual.lua".text = ''
-- Both decoders feed the same character-cell surface. Never write ANSI to the UI.
local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('notes_media_visual')
local cfg = require('notes.config')
local current, colors = nil, {}

-- Bound the number of global highlights, including during long video playback.
-- Compose independent upper/lower colors instead of defining a group per pair.
local function color(r,g,b,layer)
  local function quant(v) return math.floor(v/51+0.5)*51 end
  local rgb = quant(r)*65536 + quant(g)*256 + quant(b)
  if math.max(r,g,b)-math.min(r,g,b)<12 then rgb=math.floor(g/17+0.5)*17*65793 end
  local id = rgb*2 + (layer=='bg' and 1 or 0)
  if not colors[id] then
    local name = 'NotesPixel'..id
    api.nvim_set_hl(0,name,{[layer]=rgb})
    colors[id] = api.nvim_get_hl_id_by_name(name)
  end
  return colors[id]
end

local function draw(s)
  if current~=s or not s.frame or s.hidden then return end
  local win = vim.fn.bufwinid(s.buf)
  if win<0 then return end
  local mark = api.nvim_buf_get_extmark_by_id(s.buf,ns,s.id,{})
  if #mark==0 then return end
  local info = vim.fn.getwininfo(win)[1]
  local opts = cfg.media or {}
  local w,h = s.width,s.height
  local scale = math.min(1, math.min(opts.visual_width or 72,math.min(vim.o.columns,info.width)-info.textoff-1)/w,
    math.min(opts.visual_height or 22,info.height-3)*2/h)
  if scale<=0 then return end
  local cols,rows = math.max(1,math.floor(w*scale+0.5)),math.max(1,math.floor(h*scale/2+0.5))
  local function sample(x,y,layer)
    local k = (math.floor(y*h/(rows*2))*w+math.floor(x*w/cols))*3+1
    local r,g,b = s.frame:byte(k,k+2)
    return color(r,g,b,layer)
  end
  local grid = {}
  for y=0,rows-1 do
    local line = {}
    for x=0,cols-1 do
      line[x+1] = {'▄',{sample(x,y*2,'bg'),sample(x,y*2+1,'fg')}}
    end
    grid[y+1]=line
  end
  api.nvim_buf_set_extmark(s.buf,ns,mark[1],mark[2],{id=s.id,virt_lines=grid})
end

function M.refresh() if current then draw(current) end end
function M.reset_colors() colors={}; M.refresh() end
function M.hide()
  local s = current
  current = nil
  if not s then return end
  if s.job and not s.job:is_closing() then s.job:kill(9) end
  if api.nvim_buf_is_valid(s.buf) then api.nvim_buf_clear_namespace(s.buf,ns,0,-1) end
end
function M.visible() return current end
function M.position()
  if current then return api.nvim_buf_get_extmark_by_id(current.buf,ns,current.id,{}) end
end

function M.show(buf,row,col,path,kind)
  M.hide()
  local s = {buf=buf,path=path,kind=kind,id=api.nvim_buf_set_extmark(buf,ns,row,col,{})}
  current=s
  if kind=='video' then return end
  -- A single bounded PPM frame includes dimensions and raw RGB, no temp files.
  local ok,job = pcall(vim.system, {'ffmpeg','-v','error','-nostdin','-protocol_whitelist','file,pipe',
    '-i',path,'-frames:v','1','-vf','scale=96:64:force_original_aspect_ratio=decrease',
    '-f','image2pipe','-vcodec','ppm','pipe:1'}, {timeout=10000}, vim.schedule_wrap(function(r)
    if current~=s then return end
    s.job=nil
    local raw=r.stdout or ""
    local w,h,start = raw:match('^P6\n(%d+) (%d+)\n255\n()')
    if r.code~=0 or not start or #raw-start+1~=w*h*3 then
      M.hide()
      vim.notify('Notes: не удалось прочитать '..path..' '..(r.stderr or ""):sub(1,160),vim.log.levels.WARN)
      return
    end
    s.width,s.height,s.frame=tonumber(w),tonumber(h),raw:sub(start)
    draw(s)
  end))
  if ok then s.job=job else M.hide(); vim.notify('Notes: '..tostring(job),vim.log.levels.ERROR) end
end

-- mpv vo_tct.c: each line ends in SGR reset; a newline terminates a frame.
-- Only accept RGB pairs and lower half blocks, ignore cursor/terminal commands.
function M.video(path,frame)
  local s=current
  if not s or s.kind~='video' or s.path~=path then return end
  local pixels,w = {},nil
  for row in frame:gmatch('(.-)\27%[0m') do
    local top,bottom = {},{}
    for r,g,b,x,y,z in row:gmatch('\27%[48;2;(%d+);(%d+);(%d+)m\27%[38;2;(%d+);(%d+);(%d+)m▄') do
      top[#top+1]=string.char(r,g,b)
      bottom[#bottom+1]=string.char(x,y,z)
    end
    if #top>0 then
      if w and w~=#top then return end
      w=#top
      pixels[#pixels+1]=table.concat(top)
      pixels[#pixels+1]=table.concat(bottom)
    end
  end
  if not w then return end
  s.width,s.height,s.frame=w,#pixels,table.concat(pixels)
  draw(s)
end

function M.conceal(hidden)
  local s=current
  if not s then return end
  s.hidden=hidden
  if not hidden then return draw(s) end
  local p=api.nvim_buf_get_extmark_by_id(s.buf,ns,s.id,{})
  if #p>0 then api.nvim_buf_set_extmark(s.buf,ns,p[1],p[2],{id=s.id}) end
end

return M
'';
}
