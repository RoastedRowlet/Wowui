local _, ns = ...

-- ---------------------------------------------------------------------------
-- Lua errors and warnings this session, per addon. Read from the list that
-- already holds them all, load-time ones included: BugGrabber's when it is
-- installed, else the game's own error window. See DESIGN-NOTES.md: Errors.
-- ---------------------------------------------------------------------------
local Errors = {}
ns.Errors = Errors

local MAX_TEXT = 240  -- characters kept of an addon's first error

local function isSecret(v)
    if type(issecretvalue) ~= "function" then return false end
    local ok, s = pcall(issecretvalue, v)
    return ok and s == true
end

local function plainText(v)
    if type(v) ~= "string" or isSecret(v) then return nil end
    return v
end

local function isAddonFolder(name)
    if not (C_AddOns and C_AddOns.GetAddOnInfo) then return false end
    local ok, n = pcall(C_AddOns.GetAddOnInfo, name)
    return ok and n ~= nil
end

-- Error rows that are not an addon: no source found, or Blizzard's own code.
Errors.UNKNOWN = "?"
Errors.GAME = "@game"

local function isBlizzard(name) return name:find("^Blizzard_") ~= nil end

-- The addon whose code broke Blizzard's, from the error's taint clause. Never a
-- shared library host: that only names whose copy of the library ran.
local function taintOf(text)
    local t = text:match("tainted by '([^']+)'")
    if t and not isBlizzard(t) and isAddonFolder(t) and not ns.IsSharedHost(t) then return t end
    return nil
end

-- The folder in an AddOns path, else a leading folder name (warnings, trimmed
-- paths) that is a real installed addon. In Blizzard's code, the taint clause.
local function sourceOf(text)
    local f = text:match("[Aa][Dd][Dd][Oo][Nn][Ss][/\\]([^/\\:%]\"]+)[/\\]")
    if f and not isBlizzard(f) then return f end
    if not f then
        f = text:match("^LUA_WARNING: ([^/\\:%s]+)[/\\]") or text:match("^([^/\\:%s%[]+)[/\\]")
            or text:match("%[string \"@([^/\\\"]+)[/\\]")
        if f and not isBlizzard(f) then return isAddonFolder(f) and f or nil end
    end
    return taintOf(text) or (f and Errors.GAME) or nil
end

-- A row's name and icon as shown. Unknown rows have no icon.
function Errors.Title(name)
    if name == Errors.UNKNOWN then return ns.L.ERRORS_UNKNOWN end
    if name == Errors.GAME then return ns.L.ERRORS_GAME_UI end
    return ns.AddonTitle(name)
end

function Errors.Icon(name)
    if name == Errors.UNKNOWN then return nil end
    if name == Errors.GAME then return ns.ICON_GAME end
    return ns.AddonIcon(name)
end

-- The two kinds of row a list holds, for picking the advice shown under it.
function Errors.Kinds(rows, n)
    local addon, game = false, false
    for i = 1, math.min(n or #rows, #rows) do
        if rows[i].name == Errors.GAME then game = true else addon = true end
    end
    return addon, game
end

-- ---------------------------------------------------------------------------
-- Blocked actions: no list keeps them for us, so they are counted from the
-- event, which any frame may still hear.
-- ---------------------------------------------------------------------------
local blocked = {}
local blockedGen = 0

local blockedWatcher = CreateFrame("Frame")
for _, ev in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
    pcall(blockedWatcher.RegisterEvent, blockedWatcher, ev)
end
blockedWatcher:SetScript("OnEvent", function(_, _, addon, fn)
    blockedGen = blockedGen + 1
    local key = plainText(addon) or "?"
    local row = blocked[key]
    if not row then
        row = { n = 0 }
        blocked[key] = row
    end
    row.n = row.n + 1
    row.last = time()
    row.fn = plainText(fn) or row.fn
end)

-- ---------------------------------------------------------------------------
-- The sources. Each returns entries { text, count, time, warning }.
-- ---------------------------------------------------------------------------
local function fromBugGrabber()
    local bg = rawget(_G, "BugGrabber")
    if type(bg) ~= "table" then return nil end
    local okDB, db = pcall(bg.GetDB, bg)
    local okS, session = pcall(bg.GetSessionId, bg)
    if not okDB or type(db) ~= "table" then return nil end
    local out = {}
    for i = 1, #db do
        local err = db[i]
        if type(err) == "table" and (not okS or err.session == session) then
            out[#out + 1] = { text = plainText(err.message), count = tonumber(err.counter) or 1, time = err.time }
        end
    end
    return out
end

local function fromGameList()
    local sef = rawget(_G, "ScriptErrorsFrame")
    if type(sef) ~= "table" or type(sef.GetErrorData) ~= "function" then return nil end
    -- Blizzard_ScriptErrorsFrame.lua: local WarningMessageType = 1 (not a global).
    local warnType = rawget(_G, "WarningMessageType") or 1
    local out = {}
    for i = 1, 5000 do
        local ok, e = pcall(sef.GetErrorData, sef, i)
        if not ok or type(e) ~= "table" then break end
        local text = plainText(e.message)
        local warning = warnType ~= nil and e.messageType == warnType
        if text and warning then text = "LUA_WARNING: " .. text end
        out[#out + 1] = { text = text, count = tonumber(e.count) or 1, time = plainText(e.time) }
    end
    return out
end

-- A blocked action BugGrabber also logged as an error: counted once, as blocked.
local function isBlockedEcho(text)
    for name, row in pairs(blocked) do
        if name ~= "?" and row.fn and text:find(name, 1, true) and text:find(row.fn, 1, true) then
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Quiet errors: marked seen (per message) or ignored (per addon, until its
-- version changes). Still listed everywhere; only the flash and banner skip them.
-- ---------------------------------------------------------------------------
local SEEN_MAX = 300
local quietGen = 0

local function store(key)
    local data = ns.DB and ns.DB.data
    if not data then return nil end
    if type(data[key]) ~= "table" then data[key] = {} end
    return data[key]
end

-- Addresses in "table: 0000..." change every session, so they are dropped.
local function signature(name, text)
    if not text then return name .. "\1?" end
    return name .. "\1" .. (text:sub(1, 300):gsub("%x%x%x%x%x%x%x%x+", ""))
end

local function versionOf(name)
    if name == Errors.GAME then return (select(2, GetBuildInfo())) or "" end
    if name == Errors.UNKNOWN then return "" end
    return ns.AddonVersion(name) or ""
end

function Errors:IsIgnored(name)
    local ign = store("errorsIgnored")
    local v = ign and ign[name]
    if v == nil then return false end
    if v ~= versionOf(name) then
        ign[name] = nil
        return false
    end
    return true
end

function Errors:SetIgnored(name, on)
    local ign = store("errorsIgnored")
    if not ign then return end
    ign[name] = on and versionOf(name) or nil
    quietGen = quietGen + 1
end

-- A row's name as listed, tagged when the player ignored it.
function Errors.RowTitle(row)
    local t = Errors.Title(row.name)
    return row.ignored and string.format(ns.L.ERRORS_IGNORED_TAG, t) or t
end

local lastSigs = {}

-- Errors the player hovered the button over, this session only: the menu's
-- Mark as Seen is the lasting version. DESIGN-NOTES.md: Quiet errors.
local acked = {}

-- Per-addon rows sorted by count then name, the total, and which list was read.
-- row.fresh counts the errors neither seen nor ignored.
function Errors:Collect()
    wipe(lastSigs)
    local entries, source = fromBugGrabber(), "buggrabber"
    if not entries then entries, source = fromGameList(), "game" end
    if not entries then return {}, 0, nil end

    local seen = store("errorsSeen") or {}
    local byName, total = {}, 0
    for i = 1, #entries do
        local e = entries[i]
        if not (e.text and source == "buggrabber" and isBlockedEcho(e.text)) then
            local name = (e.text and sourceOf(e.text)) or Errors.UNKNOWN
            local row = byName[name]
            if not row then
                row = { name = name, n = 0, fresh = 0, ignored = self:IsIgnored(name) or nil }
                byName[name] = row
            end
            row.n = row.n + e.count
            total = total + e.count
            local sig = signature(name, e.text)
            if not row.ignored then
                lastSigs[#lastSigs + 1] = sig
                if not seen[sig] and not acked[sig] then row.fresh = row.fresh + e.count end
            end
            -- A file that failed to load is the root cause of what follows, so
            -- its warning is the message shown, wherever it sits in the list.
            local isLoadWarning = e.text and e.text:find("^LUA_WARNING:") ~= nil
            if e.text and (not row.first or (isLoadWarning and not row.firstIsWarning)) then
                row.first = (e.text:sub(1, MAX_TEXT):gsub("[\r\n]+", " "))
                row.firstIsWarning = isLoadWarning or nil
            end
            if e.time then row.last = e.time end
        end
    end

    local rows = {}
    for _, row in pairs(byName) do rows[#rows + 1] = row end
    table.sort(rows, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.name < b.name
    end)
    return rows, total, source
end

-- Both lists only grow in a session and a repeat bumps a count in place, so a
-- new entry, a session change or a quiet change is all that alters Fresh().
local gameN = 0
local function listKey()
    local bg = rawget(_G, "BugGrabber")
    if type(bg) == "table" then
        local okDB, db = pcall(bg.GetDB, bg)
        if okDB and type(db) == "table" then
            local okS, session = pcall(bg.GetSessionId, bg)
            return "b" .. tostring(okS and session) .. ":" .. #db .. ":" .. tostring(db[#db])
        end
    end
    local sef = rawget(_G, "ScriptErrorsFrame")
    if type(sef) ~= "table" or type(sef.GetErrorData) ~= "function" then return "-" end
    if gameN > 0 then
        local ok, e = pcall(sef.GetErrorData, sef, gameN)
        if not (ok and type(e) == "table") then gameN = 0 end
    end
    while true do
        local ok, e = pcall(sef.GetErrorData, sef, gameN + 1)
        if not (ok and type(e) == "table") then break end
        gameN = gameN + 1
    end
    return "g" .. gameN
end

local memoKey, memoFresh, memoTop

-- Errors neither seen nor ignored, and the worst row holding some. Cheap enough
-- for the button's once a second check: Collect() runs only when the key moves.
function Errors:Fresh()
    local key = listKey() .. "/" .. quietGen .. "/" .. blockedGen
    if key ~= memoKey then
        memoKey, memoFresh, memoTop = key, 0, nil
        local rows = self:Collect()
        for i = 1, #rows do
            if rows[i].fresh > 0 then
                memoFresh = memoFresh + rows[i].fresh
                memoTop = memoTop or rows[i]
            end
        end
    end
    return memoFresh, memoTop
end

-- Hovering the button: every error listed now stops flashing until the next
-- login; a different one starts it again.
function Errors:Acknowledge()
    if self:Fresh() == 0 then return false end
    self:Collect()
    for i = 1, #lastSigs do acked[lastSigs[i]] = true end
    quietGen = quietGen + 1
    return true
end

-- Every error listed now stops flashing; a different one starts it again.
-- Ignored addons are left out, so their errors return if the ignore lapses.
function Errors:MarkSeen()
    local seen = store("errorsSeen")
    if not seen then return end
    self:Collect()
    local now = time()
    for i = 1, #lastSigs do seen[lastSigs[i]] = now end
    local keys = {}
    for k in pairs(seen) do keys[#keys + 1] = k end
    if #keys > SEEN_MAX then
        table.sort(keys, function(a, b)
            if seen[a] ~= seen[b] then return seen[a] < seen[b] end
            return a < b
        end)
        for i = 1, #keys - SEEN_MAX do seen[keys[i]] = nil end
    end
    quietGen = quietGen + 1
end

-- Names the ignore menu offers: rows listed now, then ones ignored earlier.
function Errors:IgnoreChoices()
    local out, have = {}, {}
    local rows = self:Collect()
    for i = 1, #rows do
        out[#out + 1], have[rows[i].name] = rows[i].name, true
    end
    local ign = store("errorsIgnored") or {}
    local extra = {}
    for name in pairs(ign) do
        if not have[name] and self:IsIgnored(name) then extra[#extra + 1] = name end
    end
    table.sort(extra)
    for i = 1, #extra do out[#out + 1] = extra[i] end
    return out
end

function Errors:Blocked()
    local rows = {}
    for name, row in pairs(blocked) do
        rows[#rows + 1] = { name = name, n = row.n, last = row.last, fn = row.fn }
    end
    table.sort(rows, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.name < b.name
    end)
    return rows
end

-- For a harness: forget blocked actions seen so far.
function Errors:Reset() wipe(blocked) end
