local _, ns = ...
local L  = ns.L
local DB = ns.DB

local STATE  = ns.STATE
local METRIC = ns.METRIC

-- Hot-path locals.
local GetTime           = GetTime
local time              = time
local floor             = math.floor
local format            = string.format
local collectgarbage    = collectgarbage
local GetOverallMetric  = C_AddOnProfiler.GetOverallMetric
local GetAddOnMetric    = C_AddOnProfiler.GetAddOnMetric
local LastTime          = METRIC.LastTime

local Detector = {}
ns.Detector = Detector

-- Per-session state (file upvalues).
local severity        = 0
local state           = STATE.CALM
local stateEnteredAt  = 0
local graceUntil      = 0
local prevGC          = 0

-- Rolling normal frame time (EMA, ms) and a warm-up gate: a spike versus a
-- struggling machine.
local baselineMs       = 0
local baselineReady    = false
local warmSec          = 0    -- seconds of frames learned since monitoring started
-- Mean frame time per frame, not per second, for slow frames only: scattered
-- slow frames lift the baseline enough to hide themselves. Never used for hitches.
local paceMs           = 0

-- Timestamps of recent hitches, pruned to CLUSTER_WINDOW_SEC (drives "sustained").
local hitchWindow      = {}

-- Touch the overlay only when its state changes.
local lastPushedState    = nil

-- Cached list of addon names + friendly titles, refreshed on load events.
ns.addonList  = ns.addonList  or {}
ns.addonTitle = ns.addonTitle or {}

function Detector:RebuildAddonList()
    local list, titles = {}, {}
    local selfName = ns.ADDON
    local n = C_AddOns.GetNumAddOns()
    for i = 1, n do
        local name, title = C_AddOns.GetAddOnInfo(i)
        -- StutterAlert stays off the blame list; its constant cost is still in the
        -- chronic-cost section.
        if name and name ~= selfName and C_AddOns.IsAddOnLoaded(i) then
            list[#list + 1] = name
            -- Color codes stripped: some addons color their titles.
            titles[name] = (title and title ~= "") and ns.StripColor(title) or name
            ns.AddonVersion(name) -- warm the version cache while we are here
        end
    end
    ns.addonList  = list
    ns.addonTitle = titles
end

-- ---------------------------------------------------------------------------
-- Chronic cost: what addons spend on every frame. Includes StutterAlert itself,
-- unlike the blame list.
-- ---------------------------------------------------------------------------
function Detector:GetChronicCost(topN)
    local rows, sum = {}, 0
    local n = C_AddOns.GetNumAddOns()
    for i = 1, n do
        local name = C_AddOns.GetAddOnInfo(i)
        if name and C_AddOns.IsAddOnLoaded(i) then
            local avg = GetAddOnMetric(name, METRIC.SessionAverageTime)
            if type(avg) == "number" and avg > 0 then
                rows[#rows + 1] = { name = name, ms = avg }
                sum = sum + avg
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.ms ~= b.ms then return a.ms > b.ms end
        return a.name < b.name
    end)
    for i = #rows, (topN or 5) + 1, -1 do rows[i] = nil end
    return rows, sum
end

-- ---------------------------------------------------------------------------
-- Per-addon memory. UpdateAddOnMemoryUsage costs about 50 ms, so call this only
-- inside the loading-screen grace window. See DESIGN-NOTES.md: Memory sampling.
-- ---------------------------------------------------------------------------
local lastMemSample     = 0
local MEM_SAMPLE_GAP_SEC = 60
local ownMemScan        = false -- our own scan, never the tooltip's

function Detector:SampleAddonMemory()
    if type(UpdateAddOnMemoryUsage) ~= "function" or type(GetAddOnMemoryUsage) ~= "function" then
        return
    end

    local now = GetTime()
    if lastMemSample > 0 and (now - lastMemSample) < MEM_SAMPLE_GAP_SEC then return end
    lastMemSample = now

    ownMemScan = true
    local ok = pcall(UpdateAddOnMemoryUsage)
    ownMemScan = false
    if not ok then return end

    local list = ns.addonList
    for i = 1, #list do
        local name = list[i]
        local kb = GetAddOnMemoryUsage(name)
        if type(kb) == "number" and kb > 0 then
            DB:RecordMemory(name, kb)
        end
    end
end

-- Top-k addons by LastTime. Allocates, so call it on hitch frames only.
local function getTopAddons(k)
    local list = ns.addonList
    local top = {}
    for i = 1, #list do
        local name = list[i]
        local ms = GetAddOnMetric(name, LastTime)
        if ms and ms > 0 then
            local pos = #top + 1
            for j = 1, #top do
                if ms > top[j].ms then pos = j break end
            end
            table.insert(top, pos, { name = name, ms = ms })
            top[k + 1] = nil
        end
    end
    return top
end

-- ---------------------------------------------------------------------------
-- Secret values (12.0.7): comparing, arithmetic on, or testing the truth of a
-- secret raises. Records reach SavedVariables, so no secret may enter them; a
-- failed read degrades one field to its default.
local function toBool(v) return v and true or false end
local function plusZero(v) return v + 0 end

local function safeBool(thunk, default)
    local ok, v = pcall(thunk)
    if not ok then return default end
    local ok2, b = pcall(toBool, v) -- truthiness of a secret raises; catch it
    if ok2 then return b end
    return default
end

local function safeNum(thunk, default)
    local ok, v = pcall(thunk)
    if not ok or type(v) ~= "number" then return default end
    if not pcall(plusZero, v) then return default end -- arithmetic raises on a secret number
    return v
end

-- Movement from events: GetUnitSpeed returns a secret number on 12.0.7. These
-- events carry no secret payload.
local isMoving = false
local moveWatcher = CreateFrame("Frame")
moveWatcher:RegisterEvent("PLAYER_STARTED_MOVING")
moveWatcher:RegisterEvent("PLAYER_STOPPED_MOVING")
moveWatcher:SetScript("OnEvent", function(_, event)
    isMoving = (event == "PLAYER_STARTED_MOVING")
end)

-- Network context, declared before buildContext reads it.
-- See DESIGN-NOTES.md: Network and combat logging.
local LAT_SAMPLE_SEC     = 30    -- GetNetStats refreshes about this often
local LAT_MIN_SAMPLES    = 4     -- usual latency needs this many samples first
local LAT_HIGH_FLOOR_MS  = 150   -- a hitch is "high latency" at or above this
local LAT_HIGH_RATIO     = 2     -- and at least this many times the usual
local nextLatSample      = 0

local function worldLatency()
    local _, _, _, lw = GetNetStats()
    return lw
end

local function buildContext()
    local inCombat = safeBool(function() return UnitAffectingCombat("player") end, false)
    local resting  = safeBool(IsResting, false)
    local _, instanceType = IsInInstance()
    local key
    if instanceType == "raid" then
        key = "raid"
    elseif instanceType == "party" then
        key = "dungeon"
    elseif instanceType == "arena" or instanceType == "pvp" then
        key = "pvp"
    elseif instanceType == "scenario" then
        key = "scenario"
    elseif resting then
        key = "city"
    else
        key = "world"
    end

    -- Context shown to the player, never asserted as the cause. Every read goes
    -- through the secret-safe helpers.
    local nameplates = 0
    if C_NamePlate and C_NamePlate.GetNamePlates then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)  -- 12.0.1: no args
        if ok and plates then nameplates = #plates end
    end

    local latencyWorld = safeNum(worldLatency, 0)

    -- nil until the usual latency is known, so early hitches stay uncounted.
    local latencyHigh
    local totals = DB.data and DB.data.totals
    if latencyWorld > 0 and totals and (totals.latN or 0) >= LAT_MIN_SAMPLES then
        local usual = totals.latSum / totals.latN
        latencyHigh = latencyWorld >= math.max(LAT_HIGH_FLOOR_MS, usual * LAT_HIGH_RATIO)
    end

    local fps = floor(safeNum(GetFramerate, 0) + 0.5)
    local groupSize = safeNum(GetNumGroupMembers, 0)

    -- Map id + readable zone name (drives the advice panel's "mostly in <zone>").
    local mapID = safeNum(function() return C_Map and C_Map.GetBestMapForUnit("player") end, nil)
    local zoneName
    if mapID and C_Map and C_Map.GetMapInfo then
        local ok, mi = pcall(C_Map.GetMapInfo, mapID)
        if ok and mi and type(mi.name) == "string" then zoneName = mi.name end
    end

    local ctx = {
        inCombat     = inCombat,
        instanceType = instanceType,
        groupSize    = groupSize,
        mapID        = mapID,
        zone         = zoneName,
        nameplates   = nameplates,
        latencyWorld = latencyWorld,
        latencyHigh  = latencyHigh,
        combatLog    = safeBool(LoggingCombat, nil), -- nil where the API is missing
        fps          = fps,
        moving       = isMoving,
        flying       = safeBool(IsFlying, false),
        mounted      = safeBool(IsMounted, false),
    }
    return ctx, key
end

-- Localized, context-aware label for a stored hitch record.
function ns.ContextLabelFor(rec)
    local key = (rec and rec.ctxKey) or "world"
    local label = L[ns.CONTEXT_LABEL[key] or "CTX_WORLD"]
    if rec and rec.ctx and rec.ctx.inCombat then
        label = format(L.CTX_WITH_COMBAT, label)
    end
    return label
end

function Detector:GetSeverityLabel()
    return L[ns.SEVERITY_LABEL[state] or "SEV_CALM"]
end

-- ---------------------------------------------------------------------------
-- Detection tuning. Not user-configurable, so every install measures the same
-- way and reports stay comparable.
-- ---------------------------------------------------------------------------
local LOADING_TAIL_SEC   = 5     -- a hitch within this long after a zone-in = streaming
local BASELINE_TAU_SEC   = 1.5   -- EMA time-constant for "normal" frame time
local WARMUP_SEC         = 2     -- learn this machine before trusting hitch shape
local SMOOTH_FLOOR_MS    = 33    -- ~30 fps; baseline at/above this = the machine is struggling
local SPIKE_RATIO        = 3     -- frame must reach baseline*this (floored at hitchThresholdMs) to count
local CLUSTER_WINDOW_SEC = 5     -- look-back window for repeated hitches
local CLUSTER_COUNT      = 4     -- this many hitches in the window = sustained, even if baseline lags
local SCENE_UNITS        = 8     -- this many nearby units at hitch time = the engine is loading models/effects
local SLOW_RATIO         = 2     -- a slow frame: over paceMs*this, under the hitch threshold; never logged
local PACE_FRAMES        = 600   -- paceMs averages over about this many frames
local GFX_TAIL_SEC       = 3     -- a hitch this soon after a display rebuild = the rebuild

-- Clockwork: stutters and slow frames that no addon or known cause explains, on
-- a steady timer. Shown only; detection never reads it. DESIGN-NOTES.md: Clockwork.
local CLOCK_MIN_MS       = 25    -- a slow frame at least this long joins the clockwork list
local CLOCK_KEEP         = 25    -- times kept, so up to 24 gaps
local CLOCK_MIN_GAPS     = 8     -- gaps needed before a pattern is claimed
local CLOCK_TOL          = 0.15  -- a gap this close to the median (as a share of it) matches
local CLOCK_SHARE        = 0.7   -- share of gaps that must match
local CLOCK_MIN_SEC      = 0.5   -- shorter periods are frame pacing, not a timer
local CLOCK_MAX_SEC      = 120   -- longer gaps are left out

-- Throttle regime: a frame cap, told apart from a struggling machine by shape
-- (a cap is a metronome). See DESIGN-NOTES.md: Throttle regime.
local THROTTLE_FLOOR_MS  = 40    -- below ~25 fps before a regime is even considered
local THROTTLE_SPREAD    = 0.12  -- (max-min)/mean across the window; a cap sits near 0
local THROTTLE_CONFIRM   = 4     -- consecutive frames that must agree
local THROTTLE_CAP_TOL   = 0.08  -- how near 1000/cap a frame must land to corroborate
local THROTTLE_DROP_RATIO= 0.75  -- normal must have been this much faster than the background cap
local THROTTLE_TAIL_SEC  = 1     -- ignore hitches this long after the regime ends

-- ---------------------------------------------------------------------------
-- Frame-cap console variables. They only corroborate and name a regime the
-- shape already found; an unknown name drops out and the shape decides alone.
-- ---------------------------------------------------------------------------
local CAP_CVARS = { "maxFPSBk", "maxFPS" }

-- Kept apart from CAP_CVARS: see matchingForegroundCap.
local FG_CAP_CVARS = { "maxFPS" }

local function capPeriodMs(name)
    if not (C_CVar and C_CVar.GetCVarInfo) then return nil end
    local ok, value = pcall(C_CVar.GetCVarInfo, name)
    if not ok or value == nil then return nil end
    local fps = tonumber(value)
    -- 0 is how the client spells "no cap".
    if not fps or fps <= 0 then return nil end
    return 1000 / fps
end

-- Which configured cap, if any, this frame length matches. Returns the CVar name
-- and its frame period, or nil.
local function matchingCapIn(list, frameMs)
    for i = 1, #list do
        local name = list[i]
        local periodMs = capPeriodMs(name)
        if periodMs and math.abs(frameMs - periodMs) <= periodMs * THROTTLE_CAP_TOL then
            return name, periodMs
        end
    end
    return nil
end

-- Any configured cap this frame length matches, to name a regime the shape found.
local function matchingCap(frameMs)
    return matchingCapIn(CAP_CVARS, frameMs)
end

-- Only the foreground cap may explain a baseline. Adding the background cap
-- here would call a player struggling at 30 fps "capped" (30 is its default).
-- See DESIGN-NOTES.md: Throttle regime.
local function matchingForegroundCap(frameMs)
    return matchingCapIn(FG_CAP_CVARS, frameMs)
end

-- ---------------------------------------------------------------------------
-- Throttle regime state. The ring holds the last THROTTLE_CONFIRM frame lengths
-- and is written every frame with no allocation.
-- ---------------------------------------------------------------------------
local frameRing      = {}
local frameBanked    = {}    -- seconds each ring frame added to monitoredSec, 0 if none
local frameRingPos   = 0
local frameRingCount = 0

local throttled      = false
local throttleCVar   = nil   -- the cap CVar that corroborated it, if any
local throttleUntil  = 0     -- resume grace: set when the regime ends

local function pushFrame(ms)
    frameRingPos = (frameRingPos % THROTTLE_CONFIRM) + 1
    frameRing[frameRingPos] = ms
    frameBanked[frameRingPos] = 0
    if frameRingCount < THROTTLE_CONFIRM then
        frameRingCount = frameRingCount + 1
    end
end

local function resetFrameRing()
    frameRingPos, frameRingCount = 0, 0
    for i = 1, THROTTLE_CONFIRM do frameRing[i], frameBanked[i] = nil, nil end
end

-- Is the ring a metronome? Returns (isMetronome, mean frame ms), false until the
-- ring is full. Any frame rate counts; callers decide what it means.
local function ringShape()
    if frameRingCount < THROTTLE_CONFIRM then return false end
    local lo, hi, sum = math.huge, 0, 0
    for i = 1, THROTTLE_CONFIRM do
        local v = frameRing[i]
        if not v or v <= 0 then return false end
        if v < lo then lo = v end
        if v > hi then hi = v end
        sum = sum + v
    end
    local mean = sum / THROTTLE_CONFIRM
    if mean <= 0 then return false end
    return ((hi - lo) / mean) <= THROTTLE_SPREAD, mean
end

-- The background cap's period when this metronome sits on it and not on the
-- foreground cap (when both are equal, assume playing). Otherwise nil.
local function backgroundCapPeriod(meanMs)
    local bk = capPeriodMs("maxFPSBk")
    if not bk or math.abs(meanMs - bk) > bk * THROTTLE_CAP_TOL then return nil end

    local fg = capPeriodMs("maxFPS")
    if fg and math.abs(meanMs - fg) <= fg * THROTTLE_CAP_TOL then return nil end
    return bk
end

-- Is this metronome a window nobody is watching? A cap alone proves nothing; a
-- fast normal pinned to a steady period does. Before a normal exists, only a
-- slow match to the background cap counts. See DESIGN-NOTES.md: Throttle regime.
local function isUnwatched(meanMs)
    local bk = backgroundCapPeriod(meanMs)
    if baselineReady and baselineMs > 0 then
        if bk then return baselineMs < bk * THROTTLE_DROP_RATIO end
        return meanMs >= THROTTLE_FLOOR_MS and baselineMs < meanMs * THROTTLE_DROP_RATIO
    end
    return bk ~= nil and meanMs >= THROTTLE_FLOOR_MS
end

-- Monitored seconds the ring's frames actually added. Moved to throttledSec on
-- entering a regime; frames that were in a grace window never counted.
local function bankedSeconds()
    local sum = 0
    for i = 1, THROTTLE_CONFIRM do sum = sum + (frameBanked[i] or 0) end
    return sum
end

-- ---------------------------------------------------------------------------
-- Non-addon cause: the locale key of the likeliest cause. What happened on the
-- frame comes before what the player was doing. Latency and average FPS are
-- never causes. See DESIGN-NOTES.md: Cause ladder.
-- ---------------------------------------------------------------------------
local gfxChangeAt = -math.huge

local function classifyNonAddon(gcThisFrame, ctx, events)
    -- 1. The game rebuilt its display: a graphics or window setting changed.
    if GetTime() - gfxChangeAt <= GFX_TAIL_SEC then
        return "HEADLINE_GFX_CHANGE"
    end

    -- 2. Interface code loaded on this frame, usually a window's first open.
    if events and events.loaded then
        return "HEADLINE_WINDOW_LOAD"
    end

    -- 3. The game's performance tooltip scanned addon memory on this frame.
    if events and events.perfTip then
        return "HEADLINE_PERF_TOOLTIP"
    end

    -- 4. Asset streaming shortly after a loading screen / zone change.
    if GetTime() < (graceUntil + LOADING_TAIL_SEC) then
        return "HEADLINE_LOADING"
    end

    -- 5. Lua memory cleanup ran on this exact frame.
    if gcThisFrame then
        return "HEADLINE_GC"
    end

    -- 6. A click on this frame and no addon charged: the clicked window's work.
    if events and events.clicked then
        return "HEADLINE_CLICK_UI"
    end

    -- 7. Machine struggling: ordinary frames are already slow. A foreground cap
    --    explains the baseline, not this frame, so it falls through.
    if baselineMs >= SMOOTH_FLOOR_MS and not matchingForegroundCap(baselineMs) then
        return "HEADLINE_SUSTAINED"
    end

    -- 8. Busy scene: many units nearby, so the engine is loading their models
    --    and effects this frame.
    if ctx and ctx.nameplates and ctx.nameplates >= SCENE_UNITS then
        return "HEADLINE_SCENE"
    end

    -- 9. Sustained by clustering: a run of hitches even if the baseline lags.
    if #hitchWindow >= CLUSTER_COUNT then
        return "HEADLINE_SUSTAINED"
    end

    -- 10. In combat but not a big pull: spell visuals, particles, and projected
    --     effects loading this frame.
    if ctx and ctx.inCombat then
        return "HEADLINE_COMBAT_FX"
    end

    -- 11. Travelling: the engine is streaming terrain. Mounted and standing
    --     still streams nothing, so a mount alone does not count.
    if ctx and (ctx.flying or ctx.moving) then
        return "HEADLINE_STREAMING"
    end

    -- 12. Otherwise: an isolated engine spike (a one-off model/effect/asset load).
    return "HEADLINE_ENGINE"
end

-- ---------------------------------------------------------------------------
-- Event ring: what was dispatched on the frame that hitched. Double buffered:
-- the hitch's events are always in the PREVIOUS bucket, never the current one.
-- See DESIGN-NOTES.md: Event ring.
-- ---------------------------------------------------------------------------
local EVENT_CAP  = 128  -- per-frame slots; beyond this we only count the overflow
local EVENT_KEEP = 5    -- distinct events kept on a stored hitch record

local function newBucket()
    return { n = 0, over = 0, prefix = {} }
end

-- The first named frame under the mouse, walking up from what was clicked. A
-- name is a fact; which addon owns it is not, so it is shown, never blamed.
local function clickedFrameName()
    local f
    if _G.GetMouseFoci then
        local foci = _G.GetMouseFoci()
        f = foci and foci[1]
    elseif _G.GetMouseFocus then
        f = _G.GetMouseFocus()
    end
    for _ = 1, 12 do
        if type(f) ~= "table" or type(f.GetName) ~= "function" then return nil end
        local name = f:GetName()
        local secret = type(issecretvalue) == "function" and issecretvalue(name)
        if not secret and type(name) == "string" and name ~= "" then
            -- The root frames are no window: unnamed frames climb to UIParent,
            -- and a click on the game world is WorldFrame.
            if name == "UIParent" or name == "WorldFrame" then return nil end
            return name
        end
        if type(f.GetParent) ~= "function" then return nil end
        f = f:GetParent()
    end
    return nil
end

local evCur, evPrev = newBucket(), newBucket()

-- The game's tooltip on the main menu button scans every addon's memory about
-- once a second, billed to no addon. The first scan of a hover runs before the
-- tooltip shows, hence the mouse test. DESIGN-NOTES.md: performance tooltip.
local function perfTooltipOpen()
    local tip, btn = GameTooltip, MainMenuMicroButton
    if not btn then return false end
    if tip and tip:IsShown() and tip:GetOwner() == btn then return true end
    return btn.IsMouseOver ~= nil and btn:IsMouseOver() == true
end

if type(UpdateAddOnMemoryUsage) == "function" then
    hooksecurefunc("UpdateAddOnMemoryUsage", function()
        if ownMemScan then return end
        local ok, open = pcall(perfTooltipOpen)
        if ok and open then evCur.perfTip = true end -- marked like a click
    end)
end

local eventWatcher = CreateFrame("Frame")

-- Hot path: one compare, one increment, one array write. No hashing or
-- allocation here; aggregation runs on hitch frames.
local function onEventCapture(_, event, arg1)
    -- Not delivered on 12.0.7; the compare guards a build that starts sending it.
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then return end

    local n = evCur.n + 1
    if n > EVENT_CAP then
        -- Overflow is counted and reported as an event burst.
        evCur.over = evCur.over + 1
        return
    end

    evCur.n = n
    evCur[n] = event

    -- The prefix names the addon whose comms these are. Stored untouched and read
    -- only inside a pcall: it can be secret on 12.0.7.
    if event == "CHAT_MSG_ADDON" then
        evCur.prefix[n] = arg1
    elseif event == "GLOBAL_MOUSE_DOWN" or event == "GLOBAL_MOUSE_UP" then
        local ok, name = pcall(clickedFrameName)
        if ok then evCur.clicked = name end
    end
end

-- Stale prefixes are not cleared: index i is read only when event i is
-- CHAT_MSG_ADDON, and then this frame wrote it.
local function swapEventBuckets()
    local t = evPrev
    evPrev  = evCur
    evCur   = t
    evCur.n = 0
    evCur.over = 0
    evCur.clicked = nil
    evCur.perfTip = nil
end

-- Summarize the frame that just ended. Hitch frames only.
local function summarizeEvents()
    local b = evPrev
    -- The tooltip refreshes in an OnUpdate, which can run after ours in the
    -- long frame and so land in the current bucket.
    local perfTip = (b.perfTip or evCur.perfTip) and true or nil

    -- Empty, not nil: "nothing fired" is a finding (OnUpdate or timer work), and
    -- nil is reserved for a failed capture.
    if b.n == 0 and b.over == 0 then
        return { list = {}, total = 0, over = 0, perfTip = perfTip }
    end

    local counts, order = {}, {}
    for i = 1, b.n do
        local e = b[i]
        if counts[e] then
            counts[e] = counts[e] + 1
        else
            counts[e] = 1
            order[#order + 1] = e
        end
    end

    local list = {}
    for i = 1, #order do
        list[#list + 1] = { name = order[i], n = counts[order[i]] }
    end
    -- Ties broken by name: the first entry is part of the hitch signature, and an
    -- unstable winner would split one fault into several signatures.
    table.sort(list, function(x, y)
        if x.n ~= y.n then return x.n > y.n end
        return x.name < y.name
    end)
    for i = #list, EVENT_KEEP + 1, -1 do list[i] = nil end

    local prefixes, loaded
    for i = 1, b.n do
        if b[i] == "CHAT_MSG_ADDON" then
            local p = b.prefix[i]
            if type(p) == "string" then
                prefixes = prefixes or {}
                prefixes[p] = (prefixes[p] or 0) + 1
            end
        elseif b[i] == "ADDON_LOADED" then
            loaded = true
        end
    end

    return { list = list, total = b.n, over = b.over, prefixes = prefixes, clicked = b.clicked, loaded = loaded,
        perfTip = perfTip }
end

-- Per-addon time of the last hitch, in memory only, so no gap spans a logout.
local lastHitchAt = {}

-- The most recently blamed addon, for co-occurrence: several addons spiking in
-- one cluster window usually share one trigger.
local lastBlamed, lastBlamedAt = nil, 0

-- ---------------------------------------------------------------------------
-- Deferred commit: a hitch is built at once but written only after
-- THROTTLE_CONFIRM frames prove it did not start a regime.
-- See DESIGN-NOTES.md: Deferred commit.
-- ---------------------------------------------------------------------------
local pending = {}

-- Addon time read on the previous sample, kept only when it is larger than the
-- frame it was read beside, so it can only belong to the frame after it.
-- See DESIGN-NOTES.md: Early addon time.
local earlyAll, earlyTop = 0, nil

-- Lua data made on the previous sample: a hitch's allocation can land one
-- sample early, like addon time. DESIGN-NOTES.md: Lua data per stutter.
local prevAllocKB = 0
local lastAll = 0 -- last sample's total addon time, for slow frames

-- Known frame causes never join the clockwork list: they explain themselves,
-- and memory cleanup and the performance tooltip run on timers of their own.
local CLOCK_SKIP = { HEADLINE_GFX_CHANGE = true, HEADLINE_WINDOW_LOAD = true, HEADLINE_PERF_TOOLTIP = true,
    HEADLINE_LOADING = true, HEADLINE_GC = true, HEADLINE_CLICK_UI = true }
local clockAt = {}

-- The median gap and how many gaps match it, when most of them do.
local function findClockwork()
    local gaps = {}
    for i = 2, #clockAt do
        local g = clockAt[i] - clockAt[i - 1]
        if g > 0 and g <= CLOCK_MAX_SEC then gaps[#gaps + 1] = g end
    end
    if #gaps < CLOCK_MIN_GAPS then return nil end
    local sorted = {}
    for i = 1, #gaps do sorted[i] = gaps[i] end
    table.sort(sorted)
    local median = sorted[floor(#sorted / 2) + 1]
    if median < CLOCK_MIN_SEC then return nil end
    local hits = 0
    for i = 1, #gaps do
        if math.abs(gaps[i] - median) <= median * CLOCK_TOL then hits = hits + 1 end
    end
    if hits < #gaps * CLOCK_SHARE then return nil end
    return median, hits, #gaps
end

-- The latest pattern is saved; a later break in it never erases the finding.
local function pushClock(t)
    clockAt[#clockAt + 1] = t
    while #clockAt > CLOCK_KEEP do table.remove(clockAt, 1) end
    local period, hits, of = findClockwork()
    local totals = DB.data and DB.data.totals
    if period and totals then
        totals.clockwork = { period = floor(period * 10 + 0.5) / 10, hits = hits, of = of, t = time() }
    end
end

local function commitHitch(p)
    local s = DB.settings
    local rec = p.rec
    if not rec.isAddon and not CLOCK_SKIP[rec.causeKey or ""] and p.at then pushClock(p.at) end

    -- Leaky-bucket severity, applied on commit so a dropped candidate never
    -- tints the button.
    severity = severity + (p.frameMs - s.hitchThresholdMs) * s.severityGain

    DB:RecordHitch(rec)

    -- Toast banner; repeats from one source coalesce into one banner with xN.
    ns.Overlay:PushToast(p.toastKey, p.toastName, rec.isAddon, p.toastMs)

    if s.soundOnCritical and p.frameMs >= s.criticalFrameMs then
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON, "Master")
    end
end

-- Throw away everything still waiting: the frames they described turned out to
-- be the start of a throttle regime, not stutters.
local function discardPending()
    for i = #pending, 1, -1 do pending[i] = nil end
end

-- The rebuild event can land a frame after the long frame it caused, so game
-- stutters still waiting are relabelled too. DESIGN-NOTES.md: Cause ladder.
local gfxWatcher = CreateFrame("Frame")
pcall(gfxWatcher.RegisterEvent, gfxWatcher, "GX_RESTARTED")
pcall(gfxWatcher.RegisterEvent, gfxWatcher, "DISPLAY_SIZE_CHANGED")
gfxWatcher:SetScript("OnEvent", function()
    gfxChangeAt = GetTime()
    for i = 1, #pending do
        local p = pending[i]
        if not p.rec.isAddon then
            p.rec.causeKey = "HEADLINE_GFX_CHANGE"
            p.toastKey, p.toastName = "HEADLINE_GFX_CHANGE", L.HEADLINE_GFX_CHANGE
        end
    end
end)

-- Commit anything that has now outlived the confirmation window.
local function flushPending(frameCount)
    -- Entries are appended in frame order, so the queue can always be drained
    -- from the front: the first one still too young means every later one is too.
    while pending[1] and (frameCount - pending[1].atFrame) >= THROTTLE_CONFIRM do
        commitHitch(table.remove(pending, 1))
    end
end

function Detector:OnHitch(frameMs, gcThisFrame, allocKB)
    local s = DB.settings
    local now = GetTime()

    -- Cluster tracking: a run of hitches means a struggling machine even while the
    -- baseline lags.
    local w = hitchWindow
    w[#w + 1] = now
    local cutoff = now - CLUSTER_WINDOW_SEC
    while w[1] and w[1] < cutoff do
        table.remove(w, 1)
    end

    -- Attribute to addons. The previous sample's reading wins when it holds
    -- this frame's work. See DESIGN-NOTES.md: Early addon time.
    local addonMs = GetOverallMetric(LastTime) or 0
    local top = getTopAddons(s.topK)
    local early = false
    if earlyTop and earlyAll > addonMs then
        addonMs, top, early = earlyAll, earlyTop, true
    end

    local culprit   = top[1] and top[1].name
    local culpritMs = top[1] and top[1].ms

    -- Culprit time against its own recent average; above 1 is a spike.
    local culpritMult
    if culprit then
        local avg = GetAddOnMetric(culprit, METRIC.RecentAverageTime)
        if avg and avg > 0.01 and culpritMs then
            culpritMult = culpritMs / avg
        end
    end

    -- This addon's share of the frame. The blame gate tests total addon time,
    -- so the share is what says how strong the evidence against one addon is.
    local culpritShare
    if culpritMs and frameMs > 0 then
        culpritShare = culpritMs / frameMs
    end

    -- Build context first so the cause classifier can read the live scene.
    local ctx, ctxKey = buildContext()

    -- Events on the hitching frame. Guarded: payloads can be secret.
    local okEv, events = pcall(summarizeEvents)
    if not okEv then events = nil end

    -- Blame an addon only if addon time accounts for a meaningful share of the
    -- spike; otherwise classify which non-addon cause is most likely.
    local isAddon  = (culprit ~= nil) and (addonMs >= frameMs * s.addonBlameFraction)
    local causeKey = (not isAddon) and classifyNonAddon(gcThisFrame, ctx, events) or nil

    -- Who listened through Ace3, only where the profiler cannot name the addon:
    -- a shared-library host or no addon at all. DESIGN-NOTES.md: Ace3 listeners.
    local ace
    if events and events.list and #events.list > 0
        and (not isAddon or ns.IsAceHost(culprit) or ns.IsLibraryPackage(culprit)) then
        local names = {}
        for i = 1, #events.list do names[i] = events.list[i].name end
        local okA, res = pcall(ns.AceListenersFor, names)
        if okA then ace = res end
    end

    -- A shared-library host is never named: the game charges other addons' work
    -- to it. The stutter goes to the unknown-addon group, the host kept as a fact.
    local viaHost
    if isAddon and ns.IsSharedHost(culprit) then
        viaHost, culprit, culpritMult = culprit, ns.SHARED_KEY, nil
    end

    -- No addon named: the window clicked just before names it when its name
    -- starts with a loaded addon's. DESIGN-NOTES.md: Click attribution.
    local byClick, clickCause
    local clicked = events and events.clicked
    if type(clicked) == "string" and (not isAddon or culprit == ns.SHARED_KEY) then
        local owner = ns.ClickAttribution(clicked, viaHost)
        if owner then
            byClick, culprit, culpritMult = clicked, owner, nil
            if not isAddon then
                isAddon, clickCause, causeKey = true, causeKey, nil
                culpritMs, culpritShare = frameMs, nil
            end
        end
    end

    -- Captured only when an addon is blamed, to keep game-caused hitches cheap.
    local culpritVer, culpritSession, culpritOver, gap, coWith, sigKey
    if isAddon and culprit then
        if culprit ~= ns.SHARED_KEY then culpritVer = ns.AddonVersion(culprit) end
        -- The profiler billed this addon nothing when it was found by host or click.
        if not viaHost and not byClick then
            culpritSession = GetAddOnMetric(culprit, METRIC.SessionAverageTime)

            -- The client's own cost histogram for this addon, cumulative for the session.
            culpritOver = {
                GetAddOnMetric(culprit, METRIC.CountTimeOver50Ms)   or 0,
                GetAddOnMetric(culprit, METRIC.CountTimeOver100Ms)  or 0,
                GetAddOnMetric(culprit, METRIC.CountTimeOver500Ms)  or 0,
                GetAddOnMetric(culprit, METRIC.CountTimeOver1000Ms) or 0,
            }
        end

        local prev = lastHitchAt[culprit]
        if prev then gap = now - prev end
        lastHitchAt[culprit] = now

        if lastBlamed and lastBlamed ~= culprit and (now - lastBlamedAt) <= CLUSTER_WINDOW_SEC then
            coWith = lastBlamed
        end
        lastBlamed, lastBlamedAt = culprit, now

        -- Hitches sharing a signature collapse into one reported pattern. The top
        -- event is part of the key.
        local topEvent = events and events.list and events.list[1] and events.list[1].name
        sigKey = ctxKey
            .. "/" .. (ctx.inCombat and "combat" or "calm")
            .. "/" .. ns.AllocBucket(allocKB)
            .. "/" .. (topEvent or "-")
    end

    local rec = {
        t              = time(),
        ms             = floor(frameMs + 0.5),
        addonMs        = floor(addonMs + 0.5),
        allocKB        = floor((allocKB or 0) + 0.5),
        luaKB          = floor(math.max(allocKB or 0, prevAllocKB, 0) + 0.5),
        culprit        = culprit,
        culpritTitle   = culprit and culprit ~= ns.SHARED_KEY and (ns.addonTitle[culprit] or culprit) or nil,
        viaHost        = viaHost,
        byClick        = byClick,
        clickCause     = clickCause,
        culpritMs      = culpritMs and floor(culpritMs + 0.5) or 0,
        culpritMult    = culpritMult,
        culpritShare   = culpritShare,
        culpritVer     = culpritVer,
        culpritSession = culpritSession,
        culpritOver    = culpritOver,
        gap            = gap,
        coWith         = coWith,
        sigKey         = sigKey,
        ev             = events,
        ace            = ace,
        suspects       = top,
        isAddon        = isAddon,
        early          = early or nil,
        isGC           = gcThisFrame and true or false,
        causeKey       = causeKey,
        ctx            = ctx,
        ctxKey         = ctxKey,
        api            = ns.GraphicsInfo and ns.GraphicsInfo.CurrentAPI() or nil,
    }
    local toastKey, toastName, toastMs
    if isAddon then
        toastKey  = culprit
        toastName = ns.CulpritLabel(rec)
        toastMs   = rec.culpritMs
    else
        toastKey  = causeKey or "HEADLINE_ENGINE"
        toastName = L[toastKey]
        toastMs   = rec.ms
    end

    -- Queued, not written. See the deferred-commit note above.
    pending[#pending + 1] = {
        rec       = rec,
        frameMs   = frameMs,
        atFrame   = self.frameCount,
        at        = now,
        toastKey  = toastKey,
        toastName = toastName,
        toastMs   = toastMs,
    }
end

local function updateState(s)
    local newState
    if severity >= s.criticalAt then
        newState = STATE.CRITICAL
    elseif severity >= s.elevatedAt then
        newState = STATE.ELEVATED
    else
        newState = STATE.CALM
    end

    -- Don't drop to a quieter state before the minimum dwell time (anti-flicker).
    if newState < state and (GetTime() - stateEnteredAt) < s.minDwellSec then
        newState = state
    end

    if newState ~= state then
        state = newState
        stateEnteredAt = GetTime()
    end
end

-- ---------------------------------------------------------------------------
-- Session tallies for the Addons tab: per-addon time in combat, and the Lua
-- heap's allocation and lowest point per minute. See DESIGN-NOTES.md: Cost table.
-- ---------------------------------------------------------------------------
local MEM_WINDOW_SEC = 60
local InCombatLockdown = InCombatLockdown
local combatFrames, combatSum = 0, {}
local mem = {}

local function resetSession()
    combatFrames, combatSum = 0, {}
    mem = { allocKB = 0, windows = 0, winAlloc = 0 }
end
resetSession()

local function tallySession(now, curGC, allocKB, inGrace)
    local m = mem
    if not m.startAt then m.startAt, m.winStart = now, now end
    if allocKB > 0 then
        m.allocKB = m.allocKB + allocKB
        m.winAlloc = m.winAlloc + allocKB
    end
    if not m.winMin or curGC < m.winMin then m.winMin = curGC end
    if now - m.winStart >= MEM_WINDOW_SEC then
        m.windows = m.windows + 1
        m.firstMin = m.firstMin or m.winMin
        m.lastMin, m.lastAlloc = m.winMin, m.winAlloc
        m.winStart, m.winMin, m.winAlloc = now, nil, 0
    end

    -- About 0.004 ms a frame for 40 addons, and only in combat.
    if inGrace or not InCombatLockdown() then return end
    combatFrames = combatFrames + 1
    local list = ns.addonList
    for i = 1, #list do
        local name = list[i]
        local ms = GetAddOnMetric(name, LastTime)
        if ms and ms > 0 then combatSum[name] = (combatSum[name] or 0) + ms end
    end
    local own = GetAddOnMetric(ns.ADDON, LastTime)
    if own and own > 0 then combatSum[ns.ADDON] = (combatSum[ns.ADDON] or 0) + own end
end

-- Average ms per combat frame for one addon this session, or nil before
-- COMBAT_MIN_FRAMES of combat.
local COMBAT_MIN_FRAMES = 300
function Detector:GetCombatCost(name)
    if combatFrames < COMBAT_MIN_FRAMES then return nil end
    return (combatSum[name] or 0) / combatFrames
end

-- The Lua heap this session: in use now, made per minute (session and last
-- minute), and the lowest point in the first and the latest full minute.
function Detector:GetLuaMemory()
    local m = mem
    local mins = m.startAt and (GetTime() - m.startAt) / 60 or 0
    return {
        nowKB      = collectgarbage("count"),
        perMinKB   = (mins >= 1) and (m.allocKB / mins) or nil,
        lastMinKB  = m.lastAlloc,
        firstLowKB = m.firstMin,
        lowKB      = m.lastMin,
        minutes    = m.windows,
    }
end

local function onUpdate(_, elapsed)
    local s = DB.settings
    local now = GetTime()
    local frameMs = elapsed * 1000

    -- Decay the severity bucket during calm.
    if severity > 0 then
        severity = severity - s.severityDecayPerSec * elapsed
        if severity < 0 then severity = 0 end
    end

    -- A drop in Lua memory means a collection ran this frame. The same reads
    -- give the frame's allocation. See DESIGN-NOTES.md: Allocation buckets.
    local curGC = collectgarbage("count")
    local allocKB = curGC - prevGC
    local gcThisFrame = curGC < (prevGC - 1)
    prevGC = curGC

    -- Hitch threshold: a spike against this machine's normal, never below the floor.
    local threshold = s.hitchThresholdMs
    if baselineReady then
        local rel = baselineMs * SPIKE_RATIO
        if rel > threshold then threshold = rel end
    end

    -- Throttle regime, before anything is recorded. Feed the ring on every
    -- frame, hitches and grace included, or the shape test reads gaps.
    Detector.frameCount = (Detector.frameCount or 0) + 1
    pushFrame(frameMs)

    local totals = DB.data and DB.data.totals

    local metronome, ringMean = ringShape()
    local isRegime = metronome and isUnwatched(ringMean)

    if throttled then
        -- Shape broken: the regime is over. The next few frames are long for no one's
        -- fault, hence the tail grace.
        if not isRegime then
            throttled     = false
            throttleCVar  = nil
            throttleUntil = now + THROTTLE_TAIL_SEC
            ns.Overlay:SetThrottled(false)
        end
    elseif isRegime then
        throttled    = true
        throttleCVar = matchingCap(ringMean)

        -- Take back what was banked before the regime was confirmed: the
        -- candidate hitches queued during those frames, the cluster entries they
        -- created, and the monitored seconds they added.
        discardPending()
        hitchWindow = {}
        if totals then
            local banked = bankedSeconds()
            totals.throttledSec = (totals.throttledSec or 0) + banked
            totals.monitoredSec = (totals.monitoredSec or 0) - banked
            if totals.monitoredSec < 0 then totals.monitoredSec = 0 end
            local b = DB:ApiBucket(ns.GraphicsInfo and ns.GraphicsInfo.CurrentAPI())
            if b then b.sec = math.max(0, b.sec - banked) end
        end
        for i = 1, THROTTLE_CONFIRM do frameBanked[i] = 0 end
        ns.Overlay:SetThrottled(true, throttleCVar)
    end

    -- Nothing is measured while capped or just after. The baseline stays frozen;
    -- drifting up to the cap would blind detection after tabbing back in.
    local inGrace = (now < graceUntil) or throttled or (now < throttleUntil)

    if throttled and totals then
        totals.throttledSec = (totals.throttledSec or 0) + elapsed
    end

    tallySession(now, curGC, allocKB, inGrace)

    -- Monitored time and the usual-latency samples skip what detection skips.
    -- The rebuild window counts for neither API. DESIGN-NOTES.md: Graphics API.
    local apiB
    if not inGrace and totals then
        totals.monitoredSec = (totals.monitoredSec or 0) + elapsed
        if now - gfxChangeAt > GFX_TAIL_SEC then
            apiB = DB:ApiBucket(ns.GraphicsInfo and ns.GraphicsInfo.CurrentAPI())
        end
        if apiB then apiB.sec = apiB.sec + elapsed end
        frameBanked[frameRingPos] = elapsed
        if now >= nextLatSample then
            nextLatSample = now + LAT_SAMPLE_SEC
            local lw = safeNum(worldLatency, 0)
            if lw > 0 then
                totals.latSum = (totals.latSum or 0) + lw
                totals.latN   = (totals.latN or 0) + 1
            end
        end
    end

    -- Commit or drop earlier candidates. After the regime check, so nothing is
    -- written from the start of a cap.
    if inGrace then
        discardPending()
    else
        flushPending(Detector.frameCount)
    end

    -- Warm-up learns every frame and judges none: with no normal yet, a machine
    -- whose every frame clears the floor would never learn one and would log a
    -- hitch per frame. See DESIGN-NOTES.md: Warm-up.
    local slowAt
    if baselineReady and frameMs >= threshold and not inGrace then
        Detector:OnHitch(frameMs, gcThisFrame, allocKB)
    elseif not inGrace then
        if not baselineReady or paceMs <= 0 then
            paceMs = baselineMs > 0 and baselineMs or frameMs
        else
            if frameMs > paceMs * SLOW_RATIO then
                if apiB then apiB.slow = apiB.slow + 1 end
                if frameMs >= CLOCK_MIN_MS and not gcThisFrame and not evPrev.perfTip and not evCur.perfTip then
                    slowAt = now
                end
            end
            paceMs = paceMs + (frameMs - paceMs) / PACE_FRAMES
        end
        -- Once warm, only non-hitch frames feed it, so a spike can't move normal.
        local alpha = elapsed / BASELINE_TAU_SEC
        if alpha > 1 then alpha = 1 end
        if baselineMs <= 0 then
            baselineMs = frameMs
        else
            baselineMs = baselineMs + (frameMs - baselineMs) * alpha
        end
        if not baselineReady then
            warmSec = warmSec + elapsed
            if warmSec >= WARMUP_SEC then baselineReady = true end
        end
    end

    -- After OnHitch, which reads the previous sample's values. The top list is
    -- built only when this reading could explain a hitch, which is rare.
    local nowAll = GetOverallMetric(LastTime) or 0
    if nowAll > frameMs and nowAll >= s.hitchThresholdMs * s.addonBlameFraction then
        earlyAll, earlyTop = nowAll, getTopAddons(s.topK)
    else
        earlyAll, earlyTop = 0, nil
    end
    -- Addon time can show on either sample, so a slow frame joins only if neither holds it.
    if slowAt and math.max(nowAll, lastAll) < frameMs * s.addonBlameFraction then pushClock(slowAt) end
    lastAll = nowAll
    prevAllocKB = allocKB

    updateState(s)

    -- Re-tint the button only when the severity state changes.
    if state ~= lastPushedState then
        lastPushedState = state
        ns.Overlay:Refresh(state)
    end

    -- Unconditionally last: every frame must swap the ring, hitch and grace frames
    -- included, or the buffers drift off the frame they describe.
    swapEventBuckets()
end

function Detector:Enable()
    if not self.frame then
        self.frame = CreateFrame("Frame")
    end
    prevGC = collectgarbage("count")

    -- Cold start: re-learn this machine's normal before judging hitch shape.
    baselineMs       = 0
    baselineReady    = false
    warmSec          = 0
    paceMs           = 0
    hitchWindow      = {}

    -- Throttle detection starts from no history.
    resetFrameRing()
    discardPending()
    earlyAll, earlyTop = 0, nil
    resetSession()
    self.frameCount = 0
    throttled, throttleCVar, throttleUntil = false, nil, 0
    ns.Overlay:SetThrottled(false)

    -- Start the event ring from empty so the first frames after enabling cannot
    -- attribute a hitch to events captured before monitoring began.
    evCur.n, evCur.over   = 0, 0
    evPrev.n, evPrev.over = 0, 0
    eventWatcher:SetScript("OnEvent", onEventCapture)
    eventWatcher:RegisterAllEvents()

    self.frame:SetScript("OnUpdate", onUpdate)
end

function Detector:StartGrace()
    graceUntil = GetTime() + DB.settings.zoneGraceSec
end

-- For the report: the baseline frame time (ms) and whether warm-up is done.
function Detector:GetStatus()
    return baselineMs, baselineReady
end

-- Is the client running to a deliberate cap, and which console variable
-- corroborated it? Detection is suspended while true, and the UI says so.
function Detector:IsThrottled()
    return throttled, throttleCVar
end

-- Is this machine's normal set by a foreground cap? Returns the console variable
-- and the frame rate it holds, or nil. Report only: detection is unaffected.
function Detector:GetBaselineCap()
    if not baselineReady or baselineMs <= 0 then return nil end
    local name, periodMs = matchingForegroundCap(baselineMs)
    if not name then return nil end
    return name, floor((1000 / periodMs) + 0.5)
end
