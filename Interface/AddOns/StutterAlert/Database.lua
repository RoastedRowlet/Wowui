local _, ns = ...

local DB = {}
ns.DB = DB

-- Last few combat pulls for the tooltip, in memory only (never saved).
-- Newest first; trimmed to MAX_SESSION_PULLS.
local sessionPulls = {}
local MAX_SESSION_PULLS = 5

-- Empty lifetime tallies, shared by fresh installs, clears and schema resets.
-- gameCtx records where and when game-caused hitches happen, for the advice.
local function freshTotals()
    return {
        all = 0, addon = 0, game = 0,
        -- Seconds monitored, loading screens excluded: the report's denominator.
        monitoredSec = 0,
        -- Seconds suspended by a frame cap, stated in the report.
        throttledSec = 0,
        -- Usual world latency (30 s samples), and per-hitch network and
        -- combat-log tallies, each with its own denominator.
        latSum = 0, latN = 0, latChecked = 0, latHigh = 0,
        logChecked = 0, logOn = 0,
        causes  = {},
        -- byPlace is keyed ns.PlaceKey(ctxKey, zone); older saves lack it.
        gameCtx = { combat = 0, moving = 0, byCtx = {}, byZone = {}, byPlace = {} },
        -- [graphics API] = { sec, stutters, slow }. See DESIGN-NOTES.md: Graphics API.
        byApi   = {},
    }
end

-- Inter-hitch gaps kept per addon; caps SavedVariables growth.
local MAX_GAPS = 12

-- Hitches per version, oldest first. Hitches outside the list are shown as a
-- remainder (agg.hitches minus the list), so dropping the oldest loses nothing.
local MAX_VERSIONS = 6
local function countVersion(agg, ver)
    local list = agg.byVer
    if not list then list = {}; agg.byVer = list end
    for i = 1, #list do
        if list[i].v == ver then list[i].n = list[i].n + 1; return end
    end
    list[#list + 1] = { v = ver, n = 1 }
    while #list > MAX_VERSIONS do table.remove(list, 1) end
end

-- Per-addon aggregate: one shape for entries made by a hitch or a memory sample.
local function newAggregate()
    return {
        hitches  = 0,
        sumMs    = 0,
        peakMs   = 0,
        peakTime = nil,
        peakMult = nil,
        ctx      = {},   -- [ctxKey] = count
        gaps     = {},   -- recent seconds between this addon's hitches
        coWith   = {},   -- [otherAddon] = times it spiked in the same cluster
        sigs     = {},   -- [signature] = { n, peakMs }
        events     = {}, -- [eventName] = how many of its hitches that event fired on
        eventFires = {}, -- [eventName] = total times it fired across those hitches
        prefixes   = {}, -- [addonMessagePrefix] = how many of its hitches carried it
    }
end

-- Account-wide: the TOC declares only `## SavedVariables`.
ns.DEFAULTS = {
    version = 5,

    settings = {
        -- usingDefaultAnchor = true docks to the micro menu, the default. A drag
        -- or "Center of Screen" (DB:CentreAnchor) stores an absolute position.
        usingDefaultAnchor = true,
        point              = "TOP",
        relativePoint      = "BOTTOM",
        x                  = 0,
        y                  = -6,
        locked             = true,
        buttonSize         = 32,
        bannerGrowthOverride = "AUTO",

        -- Toast banners: how long each stays before fading, and how many can
        -- stack at once. Summaries linger longer than live hitch banners.
        bannerHoldSec      = 10,
        summaryHoldSec     = 14,
        bannerStackMax     = 4,

        -- "ALL" (live hitches and summaries), "SUMMARY" or "OFF". Presentation
        -- only: detection and the report are identical at every setting.
        bannerMode         = "ALL",

        -- The button flashes while there are Lua errors not seen or ignored.
        errorFlash         = true,

        -- Addons tab shows only addons that stuttered, erred or are out of date.
        onlyConcern        = true,

        -- Detection thresholds (milliseconds of frame time).
        hitchThresholdMs   = 50,   -- a frame this long counts as a felt hitch
        criticalFrameMs    = 100,  -- single-frame "this one really hurt" mark

        -- Severity score (leaky bucket). A hitch adds (frameMs-threshold)*gain;
        -- the score decays by decayPerSec each second of calm.
        severityGain       = 0.02,
        severityDecayPerSec= 1.5,
        elevatedAt         = 0.8,
        criticalAt         = 2.0,
        minDwellSec        = 1.2,  -- hold a loud state at least this long (anti-flicker)
        headlineLatchSec   = 1.0,  -- hold the named culprit at least this long to be readable

        -- Addon time below this fraction of the frame files the hitch as a game cause.
        addonBlameFraction = 0.5,
        topK               = 3,

        zoneGraceSec       = 3,    -- ignore hitches right after a loading screen
        soundOnCritical    = false,

        -- The launcher (Launcher.lua). Off by default: the anchor button already sits on the HUD.
        minimapButton      = false,
        compartment        = true,

        -- Storage caps.
        maxLogEntries      = 100,
    },

    -- Lifetime tallies since the last clear. Never trimmed, so every report figure
    -- covers the same window.
    totals = freshTotals(),

    -- Rolling per-addon aggregates: [addonName] = {...}
    -- An entry here means the addon has actually been blamed for a hitch.
    aggregates = {},

    -- Per-addon memory: [addonName] = { kb, delta, peak }. Sampled for every
    -- loaded addon, so it stays out of aggregates.
    memory = {},

    -- Capped hitch log (newest at the end).
    log = {},

    -- LibDBIcon's own: button position plus hide and compartment flags, driven by settings.
    minimap = {},

    -- Lua errors the player silenced (Errors.lua): [signature] = time marked
    -- seen, [addon] = its version when ignored. Clear History keeps them.
    errorsSeen = {},
    errorsIgnored = {},
}

local function deepCopy(src)
    if type(src) ~= "table" then return src end
    local t = {}
    for k, v in pairs(src) do t[k] = deepCopy(v) end
    return t
end

-- Fill in keys missing from saved data.
local function applyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then target[k] = {} end
            applyDefaults(target[k], v)
        elseif target[k] == nil then
            target[k] = v
        end
    end
end

-- Screen centre, unlocked, so the button can be dragged at once. Used by the
-- "Center of Screen" menu item and when no dock spot is free.
function DB:CentreAnchor()
    local s = self.settings
    s.usingDefaultAnchor = false
    s.point, s.relativePoint, s.x, s.y = "CENTER", "CENTER", 0, 0
    s.locked = false
end

-- Raise to put every install back on the menu bar once more. See
-- DESIGN-NOTES.md: Anchor resets.
local ANCHOR_RESET = 1

function DB:Init()
    if type(StutterAlertDB) ~= "table" then
        StutterAlertDB = deepCopy(ns.DEFAULTS)
    else
        applyDefaults(StutterAlertDB, ns.DEFAULTS)
        StutterAlertDB.settings.muted = nil -- retired in 1.1.1, never had a UI
        StutterAlertDB.settings.enabled = nil -- /sa toggle retired: monitoring is always on
        if (StutterAlertDB.anchorReset or 0) < ANCHOR_RESET then
            StutterAlertDB.settings.usingDefaultAnchor = true
            StutterAlertDB.settings.locked = true
        end
        -- A schema change resets history so every figure covers one span.
        -- See DESIGN-NOTES.md: Schema resets.
        if (StutterAlertDB.version or 1) < 5 then
            StutterAlertDB.log = {}
            StutterAlertDB.aggregates = {}
            StutterAlertDB.memory = {}
            StutterAlertDB.totals = freshTotals()
            StutterAlertDB.version = 5
        end
    end
    StutterAlertDB.anchorReset = ANCHOR_RESET
    self.data = StutterAlertDB
    self.settings = StutterAlertDB.settings
end

-- Record one hitch. `record` is the structured event built by the Detector.
function DB:RecordHitch(record)
    local data = self.data
    local s = self.settings

    -- Ring buffer: append, trim from the front past the cap.
    local log = data.log
    log[#log + 1] = record
    while #log > s.maxLogEntries do
        table.remove(log, 1)
    end

    local p = self.pull
    if p then
        p.total = p.total + 1
        if (record.ms or 0) > p.worstAnyMs then p.worstAnyMs = record.ms or 0 end
        if record.isAddon then
            p.addonCount = p.addonCount + 1
            if (record.culpritMs or 0) > p.worstMs then
                p.worstMs      = record.culpritMs or 0
                p.worstTitle   = ns.AddonTitle(record.culprit, record.culpritTitle)
                p.worstCulprit = record.culprit
            end
        end
    end

    -- Lifetime tallies count every hitch, whatever the log cap.
    local t = data.totals
    t.all = t.all + 1
    local rc = record.ctx
    if rc and rc.latencyHigh ~= nil then
        t.latChecked = (t.latChecked or 0) + 1
        if rc.latencyHigh then t.latHigh = (t.latHigh or 0) + 1 end
    end
    if rc and rc.combatLog ~= nil then
        t.logChecked = (t.logChecked or 0) + 1
        if rc.combatLog then t.logOn = (t.logOn or 0) + 1 end
    end
    if record.isAddon then
        t.addon = t.addon + 1
    else
        t.game = t.game + 1
        local ck = record.causeKey or "HEADLINE_ENGINE"
        t.causes[ck] = (t.causes[ck] or 0) + 1

        -- A display rebuild is the player's settings change, not play: it stays
        -- in the counts and causes, but out of the where tallies and API buckets.
        if ck ~= "HEADLINE_GFX_CHANGE" then
            local gctx = t.gameCtx
            local rctx = record.ctx
            if rctx then
                if rctx.inCombat then gctx.combat = gctx.combat + 1 end
                if rctx.moving   then gctx.moving = gctx.moving + 1 end
                if rctx.zone     then gctx.byZone[rctx.zone] = (gctx.byZone[rctx.zone] or 0) + 1 end
            end
            local cb = record.ctxKey or "world"
            gctx.byCtx[cb] = (gctx.byCtx[cb] or 0) + 1
            if rctx and rctx.zone then
                local pk = ns.PlaceKey(cb, rctx.zone)
                gctx.byPlace = gctx.byPlace or {}
                gctx.byPlace[pk] = (gctx.byPlace[pk] or 0) + 1
            end

            local b = self:ApiBucket(record.api)
            if b then b.stutters = b.stutters + 1 end
        end
    end

    -- Aggregates only for a blamed addon.
    if record.isAddon and record.culprit then self:AddToAggregate(record) end
end

-- One graphics API's tallies, made on first use; nil without an API or data.
-- Lives in totals, so Clear History wipes it with everything else.
function DB:ApiBucket(api)
    local t = self.data and self.data.totals
    if not (t and api) then return nil end
    local by = t.byApi
    if not by then by = {}; t.byApi = by end
    local b = by[api]
    if not b then b = { sec = 0, stutters = 0, slow = 0 }; by[api] = b end
    return b
end

function DB:AddToAggregate(record)
    local data = self.data
    do
        local agg = data.aggregates[record.culprit]
        if not agg then
            agg = newAggregate()
            data.aggregates[record.culprit] = agg
        end
        agg.hitches = agg.hitches + 1
        agg.sumMs   = agg.sumMs + record.culpritMs

        -- Version at hitch time; first and last show a report spanning an update.
        if record.culpritVer then
            agg.firstVer = agg.firstVer or record.culpritVer
            agg.lastVer  = record.culpritVer
            countVersion(agg, record.culpritVer)
        end

        if record.culpritShare then
            agg.sumShare = (agg.sumShare or 0) + record.culpritShare
            if record.culpritShare > (agg.peakShare or 0) then
                agg.peakShare = record.culpritShare
            end
        end

        local alloc = record.allocKB or 0
        if alloc > 0 then
            agg.sumAlloc = (agg.sumAlloc or 0) + alloc
            if alloc > (agg.peakAlloc or 0) then agg.peakAlloc = alloc end
        end

        -- The longest frame, which is what Recent shows; peakMs is the addon's share.
        if (record.ms or 0) > (agg.peakFrameMs or 0) then agg.peakFrameMs = record.ms end

        -- Time and abnormality of the worst spike.
        if record.culpritMs > agg.peakMs then
            agg.peakMs      = record.culpritMs
            agg.peakTime    = record.t
            agg.peakMult    = record.culpritMult
            agg.peakVer     = record.culpritVer
            agg.peakOver    = record.culpritOver
            agg.peakAllocAt = alloc
            agg.peakEv      = record.ev
        end

        local bucket = record.ctxKey or "world"
        agg.ctx[bucket] = (agg.ctx[bucket] or 0) + 1

        -- Gaps between hitches: even spacing points at a ticker, ragged at an event.
        if record.gap and record.gap > 0 then
            local g = agg.gaps
            g[#g + 1] = record.gap
            while #g > MAX_GAPS do table.remove(g, 1) end
        end

        if record.coWith then
            agg.coWith[record.coWith] = (agg.coWith[record.coWith] or 0) + 1
        end

        -- Counts hitches an event was present on, not raw fires: presence on most
        -- hitches points at a trigger, a high fire count only at a busy game.
        if record.ev then
            local list = record.ev.list
            if list then
                for i = 1, #list do
                    local name = list[i].name
                    agg.events[name] = (agg.events[name] or 0) + 1
                    -- Raw fire count too, to break a tie on presence.
                    agg.eventFires[name] = (agg.eventFires[name] or 0) + (list[i].n or 1)
                end
            end
            if record.ev.prefixes then
                for prefix in pairs(record.ev.prefixes) do
                    agg.prefixes[prefix] = (agg.prefixes[prefix] or 0) + 1
                end
            end
        end

        -- How many of its hitches each Ace3 addon was listening on (shared hosts).
        if record.ace then
            agg.aceWho = agg.aceWho or {}
            local seen = {}
            for i = 1, #record.ace do
                local who = record.ace[i].who
                for j = 1, #who do
                    if not seen[who[j]] then
                        seen[who[j]] = true
                        agg.aceWho[who[j]] = (agg.aceWho[who[j]] or 0) + 1
                    end
                end
            end
        end

        -- The unknown-addon group: which host the game charged, what was clicked.
        if record.viaHost then
            agg.hosts = agg.hosts or {}
            agg.hosts[record.viaHost] = (agg.hosts[record.viaHost] or 0) + 1
        end
        if record.ev and type(record.ev.clicked) == "string" then
            agg.clicked = agg.clicked or {}
            agg.clicked[record.ev.clicked] = (agg.clicked[record.ev.clicked] or 0) + 1
        end
        -- Stutters this addon was named for by the window clicked just before.
        if record.byClick then
            agg.byClick = agg.byClick or {}
            agg.byClick[record.byClick] = (agg.byClick[record.byClick] or 0) + 1
        end

        if record.sigKey then
            local sig = agg.sigs[record.sigKey]
            if not sig then
                sig = { n = 0, peakMs = 0 }
                agg.sigs[record.sigKey] = sig
            end
            sig.n = sig.n + 1
            if record.culpritMs > sig.peakMs then sig.peakMs = record.culpritMs end
        end
    end
end

-- Memory sample for one addon, from the loading-screen sampler only. Every
-- loaded addon is sampled, not only ones that hitched.
function DB:RecordMemory(name, kb)
    local mem = self.data.memory[name]
    if not mem then
        mem = { kb = kb, peak = kb }
        self.data.memory[name] = mem
        return -- first sample: no delta to report yet
    end
    mem.delta = kb - mem.kb
    mem.kb    = kb
    if kb > (mem.peak or 0) then mem.peak = kb end
end

-- Current memory snapshot for one addon, or nil if never sampled.
function DB:GetMemory(name)
    return self.data.memory and self.data.memory[name]
end

-- Mean seconds between this addon's hitches, or nil when they are not regular
-- (coefficient of variation above 25%).
function DB:GetPeriod(agg)
    local g = agg and agg.gaps
    if not g or #g < 3 then return nil end

    local sum = 0
    for i = 1, #g do sum = sum + g[i] end
    local mean = sum / #g
    if mean <= 0 then return nil end

    local varSum = 0
    for i = 1, #g do
        local d = g[i] - mean
        varSum = varSum + d * d
    end
    local sd = math.sqrt(varSum / #g)
    if (sd / mean) > 0.25 then return nil end

    return mean
end

-- The signature that accounts for most of an addon's hitches, if one does.
-- Returns the signature key and its count.
function DB:GetDominantSignature(agg)
    if not agg or not agg.sigs then return nil end
    local bestKey, bestN
    for key, sig in pairs(agg.sigs) do
        -- Ties broken by key, so a report generated twice reads the same twice.
        if not bestKey or sig.n > bestN or (sig.n == bestN and key < bestKey) then
            bestKey, bestN = key, sig.n
        end
    end
    if not bestKey or bestN < 2 then return nil end
    return bestKey, bestN
end

-- The event present on most of this addon's hitches; nil at half or fewer.
function DB:GetDominantEvent(agg)
    if not agg or not agg.events or (agg.hitches or 0) < 2 then return nil end

    local fires = agg.eventFires or {}
    local bestName, bestN, bestFires
    for name, n in pairs(agg.events) do
        local f = fires[name] or 0
        local better
        if not bestName then
            better = true
        elseif n ~= bestN then
            better = n > bestN
        elseif f ~= bestFires then
            -- Same number of hitches: prefer the one that fired more often.
            better = f > bestFires
        else
            better = name < bestName -- final tie-break, so output never flaps
        end
        if better then bestName, bestN, bestFires = name, n, f end
    end

    if not bestName or bestN <= (agg.hitches / 2) then return nil end
    return bestName, bestN
end

-- Highest count in a [key] = count map, ties broken by key.
local function topOfMap(map)
    if not map then return nil end
    local bestKey, bestN
    for key, n in pairs(map) do
        if not bestKey or n > bestN or (n == bestN and key < bestKey) then
            bestKey, bestN = key, n
        end
    end
    return bestKey, bestN
end

-- The addon-message prefix seen on the most of this addon's hitches.
function DB:GetDominantPrefix(agg)
    return topOfMap(agg and agg.prefixes)
end

-- The addon this one most often spikes alongside, and how many times.
function DB:GetTopCoOccurrence(agg)
    return topOfMap(agg and agg.coWith)
end

-- Most recent `n` hitches, newest first.
function DB:GetRecentHitches(n)
    local log = self.data.log
    local out = {}
    for i = #log, math.max(1, #log - n + 1), -1 do
        out[#out + 1] = log[i]
    end
    return out
end

-- Top stutter sources this session, by hitch count then peak. Returns an
-- array of { name, hitches, peakMs }.
function DB:GetTopSources(n)
    local out = {}
    for name, agg in pairs(self.data.aggregates) do
        -- Memory sampling makes an entry for every loaded addon, stutter or not.
        if (agg.hitches or 0) > 0 then
            out[#out + 1] = {
                name = name, agg = agg,
                hitches = agg.hitches, peakMs = ns.AggWorst(agg), peakTime = agg.peakTime,
            }
        end
    end
    table.sort(out, function(a, b)
        if a.hitches ~= b.hitches then return a.hitches > b.hitches end
        if a.peakMs ~= b.peakMs then return a.peakMs > b.peakMs end
        return a.name < b.name
    end)
    for i = #out, n + 1, -1 do out[i] = nil end
    return out
end

-- Counted live: the 100-entry log would undercount a long pull.
function DB:BeginPull()
    self.pull = { total = 0, addonCount = 0, worstMs = 0, worstAnyMs = 0 }
end

-- The pull's tally, or nil when none began (a /reload in combat).
function DB:EndPull()
    local p = self.pull
    self.pull = nil
    return p
end

-- Lifetime totals since the last clear, for the report. The worst addon comes
-- from the all-time aggregates.
function DB:GetTotals()
    local t = self.data.totals
    local worstName, worstTitle, worstMs, worstMult
    for name, agg in pairs(self.data.aggregates) do
        if ns.AggWorst(agg) > (worstMs or 0) then
            worstMs    = ns.AggWorst(agg)
            worstName  = name
            worstTitle = ns.addonTitle[name] or name
            worstMult  = agg.peakMult
        end
    end
    return {
        total      = t.all,
        addonCount = t.addon,
        gameCount  = t.game,
        causes     = t.causes,
        worstName  = worstName,
        worstTitle = worstTitle,
        worstMs    = worstMs or 0,
        worstMult  = worstMult,
    }
end

-- Push one completed pull into the in-memory, session-only ring (newest first).
function DB:RecordPull(pull)
    table.insert(sessionPulls, 1, pull)
    while #sessionPulls > MAX_SESSION_PULLS do
        table.remove(sessionPulls)
    end
end

-- The last few pulls this session (newest first). Read-only; never persisted.
function DB:GetRecentPulls()
    return sessionPulls
end

-- History saved before shared-host grouping still names the host. Move those
-- stutters to the unknown-addon group: log entries and their aggregate.
local function addMap(into, from)
    for k, v in pairs(from or {}) do into[k] = (into[k] or 0) + v end
end

function DB:FoldSharedHosts()
    local data = self.data
    if not data then return end
    local key = ns.SHARED_KEY
    for i = 1, #data.log do
        local r = data.log[i]
        if r.isAddon and r.culprit and r.culprit ~= key and ns.IsSharedHost(r.culprit) then
            r.viaHost, r.culprit, r.culpritTitle, r.culpritVer, r.culpritMult = r.culprit, key, nil, nil, nil
        end
    end
    -- Lua forbids adding keys to a table while pairs() walks it, so each pass
    -- collects first and changes the table afterwards.
    local hosts = {}
    for name, agg in pairs(data.aggregates) do
        if name ~= key and (agg.hitches or 0) > 0 and ns.IsSharedHost(name) then hosts[#hosts + 1] = name end
    end
    for _, name in ipairs(hosts) do
        local agg = data.aggregates[name]
        do
            local g = data.aggregates[key]
            if not g then g = newAggregate(); data.aggregates[key] = g end
            g.hitches = g.hitches + agg.hitches
            g.sumMs = g.sumMs + (agg.sumMs or 0)
            g.sumShare = (g.sumShare or 0) + (agg.sumShare or 0)
            g.sumAlloc = (g.sumAlloc or 0) + (agg.sumAlloc or 0)
            if (agg.peakMs or 0) > g.peakMs then
                g.peakMs, g.peakTime, g.peakEv, g.peakAllocAt = agg.peakMs, agg.peakTime, agg.peakEv, agg.peakAllocAt
            end
            if (agg.peakFrameMs or 0) > (g.peakFrameMs or 0) then g.peakFrameMs = agg.peakFrameMs end
            if (agg.peakShare or 0) > (g.peakShare or 0) then g.peakShare = agg.peakShare end
            if (agg.peakAlloc or 0) > (g.peakAlloc or 0) then g.peakAlloc = agg.peakAlloc end
            for _, field in ipairs({ "ctx", "coWith", "events", "eventFires", "prefixes" }) do
                addMap(g[field], agg[field])
            end
            g.aceWho = g.aceWho or {}
            addMap(g.aceWho, agg.aceWho)
            g.clicked = g.clicked or {}
            addMap(g.clicked, agg.clicked)
            g.hosts = g.hosts or {}
            g.hosts[name] = (g.hosts[name] or 0) + agg.hitches
            for sigKey, sig in pairs(agg.sigs or {}) do
                local into = g.sigs[sigKey]
                if into then
                    into.n = into.n + sig.n
                    if (sig.peakMs or 0) > (into.peakMs or 0) then into.peakMs = sig.peakMs end
                else
                    g.sigs[sigKey] = { n = sig.n, peakMs = sig.peakMs }
                end
            end
            data.aggregates[name] = newAggregate()
        end
    end
    -- "X often spiked at the same moment" must not name a host either.
    for _, agg in pairs(data.aggregates) do
        local moved = {}
        for other in pairs(agg.coWith or {}) do
            if other ~= key and ns.IsSharedHost(other) then moved[#moved + 1] = other end
        end
        for _, other in ipairs(moved) do
            agg.coWith[key] = (agg.coWith[key] or 0) + agg.coWith[other]
            agg.coWith[other] = nil
        end
    end
    self:FoldClicks()
end

local function dec(map, k)
    if map and k and map[k] then
        map[k] = map[k] - 1
        if map[k] <= 0 then map[k] = nil end
    end
end

-- History saved before click attribution: name the addon from the window
-- clicked just before, as the Detector does now. Moves the totals with it.
function DB:FoldClicks()
    local data = self.data
    local t = data.totals
    for i = 1, #data.log do
        local r = data.log[i]
        local clicked = r.ev and r.ev.clicked
        if not r.byClick and type(clicked) == "string" and (not r.isAddon or r.culprit == ns.SHARED_KEY) then
            local owner = ns.ClickAttribution(clicked, r.viaHost)
            if owner then
                if r.isAddon then
                    local g = data.aggregates[ns.SHARED_KEY]
                    if g and g.hitches > 0 then
                        g.hitches = g.hitches - 1
                        g.sumMs = math.max(0, (g.sumMs or 0) - (r.culpritMs or 0))
                        dec(g.clicked, clicked)
                    end
                else
                    t.game, t.addon = math.max(0, t.game - 1), t.addon + 1
                    dec(t.causes, r.causeKey or "HEADLINE_ENGINE")
                    local gctx, rctx = t.gameCtx, r.ctx or {}
                    if r.causeKey == "HEADLINE_GFX_CHANGE" then rctx, gctx = {}, { byZone = {}, byCtx = {} } end
                    if rctx.inCombat then gctx.combat = math.max(0, gctx.combat - 1) end
                    if rctx.moving then gctx.moving = math.max(0, gctx.moving - 1) end
                    dec(gctx.byZone, rctx.zone)
                    dec(gctx.byCtx, r.ctxKey or "world")
                    if rctx.zone and gctx.byPlace then
                        dec(gctx.byPlace, ns.PlaceKey(r.ctxKey or "world", rctx.zone))
                    end
                    r.clickCause, r.causeKey, r.isAddon, r.culpritMs = r.causeKey, nil, true, r.ms
                end
                r.byClick, r.culprit, r.culpritMult, r.culpritShare = clicked, owner, nil, nil
                r.culpritTitle = ns.addonTitle and ns.addonTitle[owner] or owner
                self:AddToAggregate(r)
            end
        end
    end
end

function DB:ClearHistory()
    self.data.log = {}
    self.data.aggregates = {}
    -- Memory goes too: its deltas would otherwise span the old window.
    self.data.memory = {}
    self.data.totals = freshTotals()
    wipe(sessionPulls)
    if self.pull then self:BeginPull() end
end
