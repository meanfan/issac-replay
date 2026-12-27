-- Replay Studio, Repentance / Repentance+. Offline, one player.
local mod = RegisterMod("Replay Studio", 1)
local Tape = include("scripts.replay_studio.tape")
local Archive = include("scripts.replay_studio.archive")
local UI = include("scripts.replay_studio.ui")
local game = Game()
local C = ModCallbacks
local s = {mode="off"}
local pending
local keys = {}
local function notify(msg, warning)
    s.message, s.timer, s.warning = msg, warning and 330 or 180, warning
    Isaac.DebugString("[Replay Studio] "..msg)
end

local function supported()
    return game:GetNumPlayers() == 1 and game.Challenge == 0 and game:GetVictoryLap() == 0
end

local function live()
    local seed = game:GetSeeds():GetStartSeedString():gsub("%s","")
    return {seed=seed:sub(1,4).." "..seed:sub(5),hero=Isaac.GetPlayer(0):GetPlayerType(),
        difficulty=game.Difficulty, parent=0, fork=0}
end

local function newRecording(info, writer, id)
    s.mode, s.info, s.writer, s.id = "record", info, writer, id
    s.reader, s.source = nil, nil
end

local function save(reason)
    if s.mode ~= "record" then return false end
    local w, meta = s.writer, s.info
    if w.frames <= meta.fork then
        if reason=="manual" then notify("尚无新操作可保存") end
        return false
    end
    local record = {id=s.id or (s.db.serial+1), seed=meta.seed, hero=meta.hero,
        difficulty=meta.difficulty, frames=w.frames, tape=Tape.snapshot(w),
        marks=table.concat(w.checks,";"), parent=meta.parent, fork=meta.fork, reason=reason}
    if not Archive.commit(mod,s.db,record) then
        notify("保存失败，请检查模组数据文件和游戏日志",true)
        return false
    end
    s.id, s.selected, s.confirm = record.id, 1, nil
    notify("已保存 #"..record.id.."   "..record.seed.."   "..UI.time(w.frames))
    return true
end

local function release(msg)
    s.mode, s.reader, s.source, s.menu, s.confirm = "pass",nil,nil,false,nil
    pending = nil
    notify(msg,true)
end

local function takeover(atEnd)
    if s.mode ~= "play" then return end
    local run, reader = s.source, s.reader
    local info = {seed=run.seed, hero=run.hero, difficulty=run.difficulty,
        parent=run.id, fork=reader.done}
    newRecording(info,Tape.branch(reader,run))
    s.menu, s.confirm = false, nil
    notify((atEnd and "回放结束" or "已接管").."   #"..run.id.."  "..UI.time(info.fork).."   新操作另存")
end

local function onStart(_, continued)
    local request = pending
    pending = nil
    s = {mode="pass", selected=1, timer=0}
    if not supported() then s.mode="off" return end
    s.db = Archive.open(mod)
    if s.db.locked then
        release("回放库格式异常，已保护原文件并停止写入")
        return
    end
    local now = live()
    if request and (request.phase=="hero" or request.phase=="seed") then
        local run = request.run
        if continued or now.difficulty ~= run.difficulty or now.hero ~= run.hero then
            release("角色或难度不符，已停止回放")
        elseif now.seed == run.seed then
            s.mode, s.source, s.reader = "play",run,Tape.reader(run)
            notify("回放 #"..run.id.."   Esc 暂停    F8 接管")
        elseif request.phase == "hero" then
            -- Never issue another restart from inside a game-start callback.
            pending = {phase="reseed",run=run}
            s.mode = "loading"
        else
            release("种子不符，已停止回放")
        end
        return
    end
    if continued then
        -- A continued game is usable only if we recorded its beginning.
        local r = s.db.runs[1]
        if r and r.reason=="exit" and r.seed==now.seed and r.difficulty==now.difficulty then
            local ok, prior = pcall(Archive.prepare,r,Tape)
            if ok then
                newRecording(prior,Tape.writer(prior.tape,prior.frames,prior.checks),prior.id)
                notify("继续录制 #"..r.id.."    F6 回放库")
                return
            end
        end
        notify("本局没有开局记录，未录制    F6 回放库")
        return
    end
    newRecording(now,Tape.writer())
    notify("录制中    F6 回放库    F9 保存")
end

local function onUpdate()
    if s.mode=="off" or s.mode=="ended" then return end
    if not supported() then
        s, pending = {mode="off"}, nil
        return
    end
    if s.mode=="record" then
        local player, w = Isaac.GetPlayer(0), s.writer
        Tape.append(w,Tape.sample(Tape.controller(player.ControllerIndex)))
        if w.frames % 30 == 0 then w.checks[#w.checks+1] = Tape.checkpoint(game,player) end
    elseif s.mode=="play" then
        local r = s.reader
        local finished = Tape.advance(r)
        if r.done % 30 == 0 then
            local expected = s.source.checks[r.done // 30]
            local actual = Tape.checkpoint(game,Isaac.GetPlayer(0))
            if not Tape.matches(expected,actual) then
                Isaac.DebugString("[Replay Studio] #"..s.source.id.." tick "..r.done.." expected "..expected.." got "..actual)
                release("回放在 "..UI.time(r.done).." 不同步，已归还控制")
                return
            end
        end
        if finished then
            if s.source.reason=="death" or s.source.reason=="win" then
                s.mode, s.source, s.reader = "pass",nil,nil
                notify("回放完毕，已归还控制")
            else
                takeover(true)
            end
        end
    end
end

local function onInput(_, entity, hook, action)
    -- Never intercept pause, menus, console, restart, or another entity's AI.
    if s.mode~="play" or not Tape.allowed(action) then return end
    if entity and entity.Type ~= EntityType.ENTITY_PLAYER then return end
    if game:IsPaused() or game:GetNumPlayers() ~= 1 then return end
    return Tape.input(s.reader.state,hook,action)
end

local function onEnd(_, died)
    if s.mode=="off" then return end
    if s.mode=="record" then save(died and "death" or "win") end
    s.mode, s.menu, s.confirm, pending = "ended",false,nil,nil
end

local function onExit(_, shouldSave)
    if s.mode=="record" and shouldSave then save("exit") end
    if pending and pending.phase~="hero" and pending.phase~="seed" then pending=nil end
    s = {mode="off"}
end

local function selectPlay()
    local item = s.db.runs[s.selected]
    if not item then return end
    if game.Difficulty ~= item.difficulty then
        notify("请先进入"..UI.difficulty(item.difficulty).."难度的单人新局",true)
        return
    end
    if item.hero~=live().hero and (item.hero>37 or item.hero==9 or item.hero==30) then
        notify("此角色请先用原角色开局，再选回放",true)
        return
    end
    if s.confirm~="play" then
        s.confirm, s.timer = "play", 0
        return
    end
    s.confirm = nil
    local ok, run = pcall(Archive.prepare,item,Tape)
    if not ok then notify("录像数据异常，已取消重开",true) return end
    s.menu = false
    pending = {phase="queued",run=run}
end

local function switchRun()
    local req = pending
    if not supported() then pending=nil return end
    if req.phase=="queued" and s.mode=="record" and s.id~=req.run.id and
        (s.id or s.writer.frames>=450 or s.info.parent>0) and s.writer.frames>s.info.fork then
        if not save("switch") then pending=nil return end
    end
    local change = req.phase=="queued" and live().hero~=req.run.hero
    req.phase, req.wait = change and "hero" or "seed", 0
    s.mode, s.menu, s.timer = "loading",false,0
    -- Only validated numeric IDs and 4+4 alphanumeric seeds reach the console.
    local command = change and ("restart "..req.run.hero) or ("seed "..req.run.seed)
    Isaac.DebugString("[Replay Studio] "..command)
    Isaac.ExecuteCommand(command)
end

local function deleteItem()
    local item = s.db.runs[s.selected]
    if not item then return end
    if item.id==s.id or (s.source and item.id==s.source.id) then notify("正在使用的录像无法删除",true) return end
    if s.confirm~="delete" then s.confirm,s.timer="delete",0 return end
    s.confirm = nil
    if Archive.commit(mod,s.db,nil,item.id) then
        s.selected = math.max(1,math.min(s.selected,#s.db.runs))
        notify("已删除 #"..item.id)
    else
        notify("删除失败，未更改回放库",true)
    end
end

-- Rising edges survive multiple render calls per logic tick, including pause.
local buttons = {Keyboard.KEY_F6,Keyboard.KEY_F7,Keyboard.KEY_F8,Keyboard.KEY_F9,
    Keyboard.KEY_PAGE_UP,Keyboard.KEY_PAGE_DOWN,Keyboard.KEY_DELETE}
local function readKey()
    local first
    for _,code in ipairs(buttons) do
        local down = Input.IsButtonPressed(code,0) or Input.IsButtonTriggered(code,0)
        if down and not keys[code] then first=first or code end
        keys[code]=down
    end
    return first
end
local function handleKey(k)
    if k==Keyboard.KEY_F8 and s.mode=="play" then takeover(false)
    elseif k==Keyboard.KEY_F9 and s.mode=="record" then save("manual")
    elseif k==Keyboard.KEY_F6 and not s.db.locked then
        s.menu, s.confirm, s.timer = not s.menu,nil,0
    elseif s.menu then
        if k==Keyboard.KEY_F7 then selectPlay()
        elseif k==Keyboard.KEY_DELETE then deleteItem()
        elseif k==Keyboard.KEY_PAGE_UP or k==Keyboard.KEY_PAGE_DOWN then
            local count = #s.db.runs
            local step = k==Keyboard.KEY_PAGE_UP and -1 or 1
            if count>0 then s.selected = (s.selected-1+step)%count+1 end
            s.confirm, s.timer = nil,0
        end
    end
end

local function onRender()
    if s.mode=="off" then return end
    local k = readKey()
    if pending then
        if pending.phase=="queued" and k==Keyboard.KEY_F6 then
            pending=nil
            notify("已取消重放")
        elseif pending.phase=="seed" or pending.phase=="hero" then
            pending.wait = pending.wait+1
            if pending.wait>360 then release("重开超时，请确认游戏支持 seed 命令") end
        end
    elseif k and s.mode~="ended" then handleKey(k) end
    if pending and (pending.phase=="queued" or pending.phase=="reseed") and not game:IsPaused() then
        switchRun()
        return
    end
    UI.draw(s,game:IsPaused(),pending)
    if s.timer>0 then s.timer=s.timer-1 end
end

-- A Lua error must never leave replay input latched.
local function guard(fn)
    return function(...)
        local ok, result = pcall(fn,...)
        if ok then return result end
        s, pending = {mode="off"}, nil
        Isaac.DebugString("[Replay Studio] Stopped: "..tostring(result))
    end
end
mod:AddCallback(C.MC_POST_GAME_STARTED,guard(onStart))
mod:AddCallback(C.MC_POST_GAME_END,guard(onEnd))
mod:AddCallback(C.MC_PRE_GAME_EXIT,guard(onExit))
mod:AddCallback(C.MC_POST_UPDATE,guard(onUpdate))
mod:AddPriorityCallback(C.MC_INPUT_ACTION,CallbackPriority.IMPORTANT,guard(onInput))
mod:AddCallback(C.MC_POST_RENDER,guard(onRender))
mod:AddCallback(C.MC_PRE_MOD_UNLOAD,function(_,other)
    if other==mod then s,pending={mode="off"},nil end
end)
Isaac.DebugString("[Replay Studio] 1.0.0 loaded")
