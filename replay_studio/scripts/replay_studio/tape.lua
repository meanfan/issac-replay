-- One tick per MC_POST_UPDATE. A segment is count:held:edges[,action=value...];
-- All integers are hexadecimal. Store non-binary strengths as round-trip floats.
local Tape = {}
local actions = {0,1,2,3,4,5,6,7,8,9,10,11,13}
local mask = 0x2fff
local fmt, floor = string.format, math.floor
local function allowed(a)
    return a >= 0 and a <= 13 and a ~= 12
end
Tape.allowed = allowed

function Tape.controller(id)
    if Input.GetKeyboardDeviceId then
        -- Rep+ 1.9.7.20+ exposes a device ID, but Input wants a slot.
        if id == -2 or id == 4294967294 then return 0 end
        if id >= 0 and id < 2147483648 then return id + 1 end
    end
    return id
end

function Tape.sample(controller)
    local held, edges, extra = 0, 0, ""
    for _, a in ipairs(actions) do
        local pressed = Input.IsActionPressed(a, controller)
        if pressed then held = held | (1 << a) end
        if Input.IsActionTriggered(a, controller) then edges = edges | (1 << a) end
        local v = Input.GetActionValue(a, controller)
        if v ~= (pressed and 1 or 0) then
            extra = extra .. fmt(",%x=%.9g", a, math.max(0, math.min(v, 1)))
        end
    end
    return fmt("%x:%x", held, edges) .. extra
end

local function decode(state)
    local h, e, rest = state:match("^(%x+):(%x+)(.*)$")
    assert(h and #h <= 4 and #e <= 4, "bad action state")
    local held, edges = tonumber(h,16), tonumber(e,16)
    assert(((held | edges) & ~mask) == 0, "invalid button")
    local strengths = {}
    while rest ~= "" do
        local key, value, tail = rest:match("^,(%x)=([%d%.eE%+%-]+)(.*)$")
        local a, v = key and tonumber(key,16), tonumber(value)
        assert(a and allowed(a) and v and v >= 0 and v <= 1 and not strengths[a], "bad axis")
        strengths[a], rest = v, tail
    end
    return {held=held, edges=edges, strengths=strengths}
end

function Tape.input(state, hook, action)
    local bit = 1 << action
    if hook == InputHook.IS_ACTION_TRIGGERED then return (state.edges & bit) ~= 0 end
    local held = (state.held & bit) ~= 0
    if hook == InputHook.IS_ACTION_PRESSED then return held end
    if hook == InputHook.GET_ACTION_VALUE then return state.strengths[action] or (held and 1 or 0) end
end

function Tape.writer(prefix, frames, checks)
    return {parts={prefix or ""}, frames=frames or 0, count=0, checks=checks or {}}
end

local function segment(n, state)
    return fmt("%x:", n) .. state .. ";"
end

function Tape.append(w, state)
    if w.state ~= state then
        if w.count > 0 then w.parts[#w.parts+1] = segment(w.count, w.state) end
        w.state, w.count = state, 0
    end
    w.count, w.frames = w.count+1, w.frames+1
end

function Tape.snapshot(w)
    local tail = w.count > 0 and segment(w.count, w.state) or ""
    return table.concat(w.parts) .. tail
end

local function fetch(r)
    local stop = assert(r.data:find(";", r.pos, true), "truncated tape")
    assert(stop-r.pos < 512, "invalid segment")
    local n, encoded = r.data:sub(r.pos, stop-1):match("^(%x+):(.+)$")
    assert(n and #n <= 8, "invalid duration")
    n = tonumber(n,16)
    assert(n > 0 and n <= r.frames-r.done, "frame count mismatch")
    r.start, r.pos = r.pos, stop+1
    r.count, r.left = n, n
    r.encoded, r.state = encoded, decode(encoded)
end

function Tape.reader(run)
    local r = {data=run.tape, frames=run.frames, done=0, pos=1}
    fetch(r)
    return r
end

function Tape.advance(r)
    r.done, r.left = r.done+1, r.left-1
    if r.done == r.frames then
        assert(r.left == 0 and r.pos == #r.data+1, "trailing data")
        return true
    end
    if r.left == 0 then fetch(r) end
    return false
end

-- Check the entire selected recording before issuing a command that restarts a run.
function Tape.verify(run)
    local r = Tape.reader(run)
    while true do
        r.done, r.left = r.done + r.left - 1, 1
        if Tape.advance(r) then break end
    end
    assert(#run.checks == floor(run.frames / 30), "checkpoint count mismatch")
    for _, s in ipairs(run.checks) do
        assert(type(s)=="string" and s:match("^%-?%d+"..(",%-?%d+"):rep(11).."$"), "bad checkpoint")
    end
end

-- The cursor points at the next tick, not the last tick that ran. Keep only
-- the consumed part of the current segment. The source record stays immutable.
function Tape.branch(r, run)
    local prefix = r.data:sub(1,r.start-1)
    if r.left < r.count then prefix = prefix .. segment(r.count-r.left,r.encoded) end
    local checks = {}
    for i=1, floor(r.done / 30) do checks[i] = run.checks[i] end
    return Tape.writer(prefix, r.done, checks)
end

function Tape.checkpoint(game, p)
    local level, pos = game:GetLevel(), p.Position
    return table.concat({floor(pos.X+.5),floor(pos.Y+.5),level:GetStage(),level:GetStageType(),
        level:GetCurrentRoomIndex(),p:GetPlayerType(),p:GetHearts(),p:GetSoulHearts(),
        p:GetNumBombs(),p:GetNumKeys(),p:GetNumCoins(),p:GetCollectibleCount()}, ",")
end

function Tape.matches(a, b)
    if a == b then return true end
    local x,y,rest = a:match("^(%-?%d+),(%-?%d+),(.+)$")
    local xx,yy,other = b:match("^(%-?%d+),(%-?%d+),(.+)$")
    return x and xx and rest == other and math.abs(x-xx) <= 4 and math.abs(y-yy) <= 4
end

return Tape
