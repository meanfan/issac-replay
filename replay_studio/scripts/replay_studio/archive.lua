-- SaveData is scoped to the selected game slot. Never read it at mod load time.
-- Only plain data crosses the file boundary. Imported text is never executed.
local json = require("json")
local Archive = {}
local outcomes = {death=true, win=true, exit=true, manual=true, switch=true}
local function number(n, lo, hi)
    return type(n)=="number" and n>=lo and n<=hi and n==math.floor(n)
end

local function validate(r, serial)
    assert(type(r)=="table" and number(r.id,1,serial), "bad replay id")
    assert(type(r.seed)=="string" and r.seed:match("^[A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9] [A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9]$"), "bad seed")
    assert(number(r.hero,0,65535) and number(r.difficulty,0,3) and outcomes[r.reason], "bad run metadata")
    assert(number(r.frames,1,2147483647) and number(r.parent,0,serial) and number(r.fork,0,r.frames), "bad timeline")
    assert(type(r.tape)=="string" and r.tape:match("^[%x:;,=%.%+%-]+$"), "bad tape")
    assert(type(r.marks)=="string" and not r.marks:find("[^%d,;%-]"), "bad marks")
end

local function loadBook(mod)
    if not mod:HasData() then return {format="IRP1",serial=0,runs={}} end
    local raw = mod:LoadData()
    if raw == "" then return {format="IRP1",serial=0,runs={}} end
    local db, last = json.decode(raw)
    assert(not last or raw:sub(last):match("^%s*$"), "trailing bytes")
    assert(type(db)=="table" and db.format=="IRP1" and number(db.serial,0,2147483647)
        and type(db.runs)=="table", "unsupported library")
    local seen = {}
    for i,r in pairs(db.runs) do
        assert(number(i,1,#db.runs), "invalid index")
        validate(r,db.serial)
        assert(not seen[r.id], "duplicate id")
        seen[r.id] = true
    end
    return db
end

function Archive.open(mod)
    local ok, db = pcall(loadBook, mod)
    if not ok then
        Isaac.DebugString("[Replay Studio] Library protected: " .. tostring(db))
        return {runs={}, locked=true}
    end
    return db
end

-- Assemble the two long, restricted-ASCII fields directly. The game's JSON
-- encoder otherwise calls Lua once per byte for every old run on every save.
local function serialize(db)
    local items = {}
    for i,r in ipairs(db.runs) do
        validate(r,db.serial)
        local meta = json.encode({id=r.id,hero=r.hero,difficulty=r.difficulty,seed=r.seed,
            frames=r.frames,reason=r.reason,parent=r.parent,fork=r.fork})
        items[i] = meta:sub(1,-2)..',"tape":"'..r.tape..'","marks":"'..r.marks..'"}'
    end
    return '{"format":"IRP1","serial":'..db.serial..',"runs":['..table.concat(items,",")..']}'
end

-- Commit the in-memory change only after the file was written and read back.
function Archive.commit(mod, db, replacement, remove)
    if db.locked then return false end
    local new = {format="IRP1",serial=db.serial,runs={}}
    if replacement then
        new.serial = math.max(new.serial,replacement.id)
        new.runs[1] = replacement
    end
    for _,r in ipairs(db.runs) do
        if r.id ~= remove and (not replacement or r.id ~= replacement.id) then
            new.runs[#new.runs+1] = r
        end
    end
    local ok, err = pcall(function()
        local raw = serialize(new)
        mod:SaveData(raw)
        assert(mod:LoadData()==raw, "readback mismatch")
    end)
    if not ok then
        Isaac.DebugString("[Replay Studio] Save error: "..tostring(err))
        return false
    end
    db.runs, db.serial = new.runs, new.serial
    return true
end

function Archive.prepare(record, tape)
    -- Only unpack one selected recording. Avoid a huge JSON array of points.
    local run = {}
    for k,v in pairs(record) do run[k] = v end
    run.checks = {}
    for mark in run.marks:gmatch("[^;]+") do run.checks[#run.checks+1] = mark end
    tape.verify(run)
    return run
end

return Archive
