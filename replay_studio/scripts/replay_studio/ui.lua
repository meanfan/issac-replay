local UI = {}
local font = Font()
font:Load("font/cjk/lanapixel.fnt")
local tile = Sprite()
tile:Load("gfx/replay_studio/panel.anm2",true)
tile:Play("Idle",true)
local ink = Color(.065,.055,.10,.97)
local line = Color(.26,.23,.32,1)
local row = Color(.14,.23,.25,1)
local mint = Color(.41,.94,.79,1)
local red = Color(1,.34,.36,1)
local white = KColor(1,.96,.88,1)
local muted = KColor(.75,.72,.80,1)
local accent = KColor(.47,1,.84,1)
local warn = KColor(1,.65,.43,1)
local function box(x,y,w,h,color)
    if w<=0 then return end
    tile.Color, tile.Scale = color, Vector(w/8,h/8)
    tile:Render(Vector(math.floor(x),math.floor(y)))
end
local function write(str,x,y,space,color,align)
    local width = font:GetStringWidthUTF8(str)
    local scale = math.min(1,space/math.max(1,width))
    if align=="center" then x=x+(space-width*scale)/2
    elseif align=="right" then x=x+space-width*scale end
    font:DrawStringScaledUTF8(str,math.floor(x),math.floor(y),scale,scale,color,0,false)
end
local modes = {[0]="普通","困难","贪婪","极贪"}
local endings = {win="通关",death="死亡",exit="中断",manual="手动",switch="切换"}
local heroes = {[0]="以撒","抹大拉","该隐","犹大","???","夏娃","参孙","阿撒泻勒","拉撒路",
    "伊甸","游魂","复活拉撒路","黑犹大","莉莉丝","店主","亚玻伦","遗骸","灵魂","伯大尼","雅各","以扫"}
local tainted = {0,1,2,3,4,5,6,7,8,9,10,13,14,15,16,18,19}
for i,v in ipairs(tainted) do heroes[20+i] = "里"..heroes[v] end
function UI.difficulty(d) return modes[d] or "未知" end
function UI.time(ticks)
    local sec = ticks // 30
    if sec<3600 then return string.format("%02d:%02d",sec//60,sec%60) end
    return string.format("%d:%02d:%02d",sec//3600,(sec//60)%60,sec%60)
end

local function library(s,sw,sh,paused)
    local runs, sel = s.db.runs, s.selected
    local x,y = math.floor((sw-346)/2),math.floor((sh-192)/2)
    box(x-1,y-1,348,194,line)
    box(x,y,346,192,ink)
    box(x,y,346,2,mint)
    write("回放库   /   REPLAY",x+12,y+8,150,accent)
    local status = paused and "已暂停" or "游戏仍在进行"
    write(status.."    "..(#runs==0 and 0 or sel).." / "..#runs,x+160,y+8,174,paused and muted or warn,"right")
    box(x+12,y+26,322,1,line)
    local cols = {13,53,124,170,247,301}
    for i,name in ipairs({"编号","角色","难度","种子","时长","结果"}) do write(name,x+cols[i],y+31,40,muted) end
    local first = math.max(1,math.min(sel-2,#runs-4))
    for i=first,math.min(first+4,#runs) do
        local r, top = runs[i],y+49+(i-first)*18
        local color = i==sel and accent or white
        if i==sel then
            box(x+7,top-2,332,17,row)
            box(x+7,top-2,2,17,mint)
        end
        local cells = {"#"..r.id, heroes[r.hero] or ("ID "..r.hero),UI.difficulty(r.difficulty),
            r.seed,UI.time(r.frames),endings[r.reason]}
        for j,label in ipairs(cells) do
            write(label,x+cols[j],top,(cols[j+1] or 341)-cols[j]-5,color)
        end
    end
    if #runs==0 then
        write("暂无回放",x,y+75,346,white,"center")
        write("新局结束后自动保存，也可按 F9 保存到当前帧",x+12,y+94,322,muted,"center")
    end
    box(x+12,y+140,322,1,line)
    local detail = "PgUp / PgDn 选局     F7 重放     Del 删除"
    local hint = "F6 关闭    F9 保存当前录制"
    if runs[sel] and runs[sel].parent>0 then
        hint="F6 关闭      分支来自 #"..runs[sel].parent.."  "..UI.time(runs[sel].fork)
    end
    if s.confirm=="play" then
        detail="将重开并替换当前进度，无法返回原局"
        hint="再按 F7 开始回放    F6 取消"
    elseif s.confirm=="delete" then
        detail="将永久删除录像 #"..runs[sel].id
        hint="再按 Del 删除    F6 取消"
    elseif s.timer>0 then
        detail=s.message
    end
    write(detail,x+12,y+148,322,(s.confirm or (s.warning and s.timer>0)) and warn or white,"center")
    write(hint,x+12,y+169,322,muted,"center")
end

function UI.draw(s,paused,pending)
    local sw,sh = Isaac.GetScreenWidth(),Isaac.GetScreenHeight()
    if s.menu then library(s,sw,sh,paused) return end
    local message = s.timer>0 and s.message or nil
    if pending then
        message = pending.phase=="queued" and "请解除暂停开始重放    F6 取消" or "正在载入回放..."
    elseif paused and s.mode=="play" then
        message = "F8 接管当前进度    直接继续则恢复回放"
    elseif paused and s.mode=="record" and not message then
        message = "F6 回放库    F9 保存"
    end
    if message then
        local w = math.min(sw-20,font:GetStringWidthUTF8(message)+22)
        box((sw-w)/2,sh-48,w,18,ink)
        write(message,(sw-w)/2+6,sh-46,w-12,s.warning and warn or white,"center")
    end
    if s.mode=="play" then
        local r = s.reader
        local x,y = (sw-212)/2,sh-25
        box(x,y,212,20,ink)
        write("回放 #"..s.source.id,x+6,y+2,55,accent)
        write(UI.time(r.done).." / "..UI.time(r.frames),x+64,y+2,96,white,"center")
        write("F8 接管",x+164,y+2,43,accent,"right")
        box(x,y+18,212,2,line)
        box(x,y+18,math.floor(r.done*212/r.frames),2,mint)
    elseif s.mode=="record" then
        local txt = (s.info.parent>0 and "分支 " or "REC ")..UI.time(s.writer.frames)
        local w=font:GetStringWidthUTF8(txt)+21
        box((sw-w)/2,sh-21,w,16,ink)
        box((sw-w)/2+5,sh-15,4,4,red)
        write(txt,(sw-w)/2+14,sh-20,w-16,white)
    end
end
return UI
