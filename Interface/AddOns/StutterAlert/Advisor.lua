local _, ns = ...
local L     = ns.L
local DB    = ns.DB

local format = string.format
local floor  = math.floor
local sort   = table.sort
local concat = table.concat

local Advisor = {}
ns.Advisor = Advisor

-- Trim trailing zeros so "1.000000" reads as "1".
local function pretty(v)
    local n = tonumber(v)
    if not n then return tostring(v) end
    if n == floor(n) then return tostring(floor(n)) end
    return (format("%.2f", n):gsub("%.?0+$", ""))
end

-- ---------------------------------------------------------------------------
-- CVar access. Every read is probed: an unknown name returns nil and drops out
-- of the advice instead of erroring.
-- ---------------------------------------------------------------------------
local GetCVarInfo = C_CVar and C_CVar.GetCVarInfo

local function readCVar(name)
    if not GetCVarInfo then return nil end
    local ok, value, default = pcall(GetCVarInfo, name)
    if not ok or value == nil then return nil end
    return value, default
end

-- kind "slider": suggest lowering when in the top half of its scale. "toggle":
-- suggest turning off when on. Never map these to the legacy raw-engine names
-- (farclip, shadowMode); see CLAUDE.md: the two traps.
local CVAR = {
    graphicsViewDistance      = { labelKey = "CVAR_VIEW_DISTANCE",  kind = "slider" },
    graphicsEnvironmentDetail = { labelKey = "CVAR_ENV_DETAIL",     kind = "slider" },
    graphicsGroundClutter     = { labelKey = "CVAR_GROUND_CLUTTER", kind = "slider" },
    graphicsShadowQuality     = { labelKey = "CVAR_SHADOW",         kind = "slider" },
    graphicsLiquidDetail      = { labelKey = "CVAR_LIQUID",         kind = "slider" },
    graphicsSunshafts         = { labelKey = "CVAR_SUNSHAFTS",      kind = "slider" },
    graphicsParticleDensity   = { labelKey = "CVAR_PARTICLE",       kind = "slider" },
    graphicsSSAO              = { labelKey = "CVAR_SSAO",           kind = "slider" },
    graphicsDepthEffects      = { labelKey = "CVAR_DEPTH",          kind = "slider" },
    graphicsTextureResolution = { labelKey = "CVAR_TEXTURE_RES",    kind = "slider" },
    graphicsProjectedTextures = { labelKey = "CVAR_PROJECTED",      kind = "toggle" },
    graphicsSpellDensity      = { labelKey = "CVAR_SPELL_DENSITY",  kind = "slider" },
}

-- Which CVars to suggest, per dominant game cause (most impactful first).
local ADVICE = {
    HEADLINE_COMBAT_FX = { "graphicsSpellDensity", "graphicsParticleDensity", "graphicsProjectedTextures", "graphicsSSAO", "graphicsDepthEffects" },
    HEADLINE_SCENE     = { "graphicsParticleDensity", "graphicsProjectedTextures", "graphicsViewDistance", "graphicsEnvironmentDetail" },
    HEADLINE_STREAMING = { "graphicsViewDistance", "graphicsTextureResolution", "graphicsEnvironmentDetail", "graphicsGroundClutter" },
    HEADLINE_SUSTAINED = { "graphicsShadowQuality", "graphicsViewDistance", "graphicsLiquidDetail", "graphicsSunshafts", "graphicsSSAO" },
    HEADLINE_ENGINE    = { "graphicsViewDistance", "graphicsParticleDensity", "graphicsProjectedTextures" },
    HEADLINE_LOADING   = { "graphicsViewDistance", "graphicsTextureResolution" },
    HEADLINE_UNCLEAR   = { "graphicsViewDistance", "graphicsParticleDensity" },
    HEADLINE_GC        = {},
    HEADLINE_GFX_CHANGE  = {},
    HEADLINE_WINDOW_LOAD = {},
    HEADLINE_CLICK_UI    = {},
    HEADLINE_PERF_TOOLTIP = {},
}

-- Causes no graphics setting changes: no settings verdict, no menu path.
local NO_SETTINGS = { HEADLINE_GFX_CHANGE = true, HEADLINE_WINDOW_LOAD = true, HEADLINE_CLICK_UI = true, HEADLINE_GC = true,
    HEADLINE_PERF_TOOLTIP = true }

-- Reserves that replace an entry this client lacks, one for one, never added.
-- Retail has all twelve variables and never reaches them; Classic lacks
-- graphicsViewDistance, which would leave two causes one suggestion each.
local ADVICE_BACKFILL = {
    HEADLINE_COMBAT_FX = { "graphicsShadowQuality", "graphicsSunshafts" },
    HEADLINE_SCENE     = { "graphicsGroundClutter", "graphicsShadowQuality" },
    HEADLINE_STREAMING = { "graphicsShadowQuality", "graphicsLiquidDetail" },
    HEADLINE_SUSTAINED = { "graphicsEnvironmentDetail", "graphicsParticleDensity" },
    HEADLINE_ENGINE    = { "graphicsEnvironmentDetail", "graphicsShadowQuality" },
    HEADLINE_LOADING   = { "graphicsEnvironmentDetail", "graphicsGroundClutter" },
    HEADLINE_UNCLEAR   = { "graphicsShadowQuality", "graphicsEnvironmentDetail" },
}

-- Plain-language intro tip per cause (non-setting advice).
local TIP = {
    HEADLINE_COMBAT_FX = "ADVISE_TIP_COMBAT_FX",
    HEADLINE_SCENE     = "ADVISE_TIP_SCENE",
    HEADLINE_STREAMING = "ADVISE_TIP_STREAMING",
    HEADLINE_SUSTAINED = "ADVISE_TIP_SUSTAINED",
    HEADLINE_ENGINE    = "ADVISE_TIP_ENGINE",
    HEADLINE_UNCLEAR   = "ADVISE_TIP_ENGINE",
    HEADLINE_GC        = "ADVISE_TIP_GC",
    HEADLINE_LOADING   = "ADVISE_TIP_LOADING",
    HEADLINE_GFX_CHANGE  = "ADVISE_TIP_GFX_CHANGE",
    HEADLINE_WINDOW_LOAD = "ADVISE_TIP_WINDOW_LOAD",
    HEADLINE_CLICK_UI    = "ADVISE_TIP_CLICK_UI",
    HEADLINE_PERF_TOOLTIP = "ADVISE_TIP_PERF_TOOLTIP",
}

-- In raids the engine uses separate RAID-prefixed graphics CVars; prefer those
-- when the player's spikes cluster in raids, falling back to the base name.
local function resolve(base, preferRaid)
    if preferRaid then
        local rname = "RAID" .. base
        local v, d = readCVar(rname)
        if v ~= nil then return rname, v, d end
    end
    local v, d = readCVar(base)
    if v ~= nil then return base, v, d end
    return nil
end

-- The advice list for a cause, absent variables swapped for reserves. Probes
-- with resolve(), the same read the advice uses.
local function effectiveAdvice(cause, preferRaid)
    local primary = ADVICE[cause] or ADVICE.HEADLINE_ENGINE
    local out, seen, absent = {}, {}, 0

    for i = 1, #primary do
        local base = primary[i]
        if resolve(base, preferRaid) then
            out[#out + 1] = base
            seen[base] = true
        else
            absent = absent + 1
        end
    end

    local reserves = ADVICE_BACKFILL[cause]
    if reserves then
        for i = 1, #reserves do
            if absent <= 0 then break end
            local base = reserves[i]
            if not seen[base] and resolve(base, preferRaid) then
                out[#out + 1] = base
                seen[base] = true
                absent = absent - 1
            end
        end
    end

    return out
end

-- The game's own label and value word where GraphicsInfo knows them.
local function menuLabel(base, meta)
    local gi = ns.GraphicsInfo
    return (gi and gi.Label(base)) or L[meta.labelKey]
end

local function menuValue(base, value)
    local gi = ns.GraphicsInfo
    if gi then return gi.ValueName(base, value) end
    return pretty(value)
end

-- Worth lowering: in the top half of its own scale. The preset defaults do not
-- follow the player's chosen preset. See DESIGN-NOTES.md: Graphics advice.
local function isHigh(base, meta, value, default)
    if meta.kind == "toggle" then
        return value ~= "0" and value ~= "" and value ~= "false"
    end
    local v = tonumber(value)
    if not v then return false end
    local max = ns.GraphicsInfo and ns.GraphicsInfo.Max(base)
    if max then return v > max / 2 end
    local d = tonumber(default)
    return d ~= nil and v > d
end

-- ---------------------------------------------------------------------------
-- Analysis: dominant cause + where/when, from the lifetime tallies.
-- ---------------------------------------------------------------------------
local PLACE_MIN = 0.25  -- share of game stutters a zone needs to be named
local CTX_MIN   = 0.5   -- a context alone, with no zone, needs a majority
local ADVICE_MIN_N     = 5     -- stutters of the main cause before any advice
local ADVICE_MIN_SHARE = 1 / 3 -- and its share of the game's stutters

-- Ties broken by key: pairs() order would let the top cause or zone flap.
local function topOf(tbl)
    local bestKey, bestN = nil, 0
    for k, n in pairs(tbl) do
        if n > bestN or (n == bestN and bestKey and k < bestKey) then bestN, bestKey = n, k end
    end
    return bestKey, bestN
end

function Advisor:Analyze()
    local t = DB.data and DB.data.totals
    if not t then return nil end
    local gc = t.gameCtx or { combat = 0, moving = 0, byCtx = {}, byZone = {} }

    -- Graphics restarts are the player's settings change: counted apart, and
    -- the main cause only when nothing else happened. DESIGN-NOTES.md: Cause ladder.
    local gfx = t.causes.HEADLINE_GFX_CHANGE or 0
    local game, total = t.game - gfx, t.all - gfx
    local others = {}
    for k, n in pairs(t.causes) do
        if k ~= "HEADLINE_GFX_CHANGE" then others[k] = n end
    end
    local topCause, topCauseN = topOf(others)
    if not topCause and gfx > 0 then topCause, topCauseN = "HEADLINE_GFX_CHANGE", gfx end

    -- Where: the top context and zone counted together, else a zone or a
    -- context on its own share. DESIGN-NOTES.md: Where line.
    local place, placeN
    local pairKey, pairN = topOf(gc.byPlace or {})
    local topZone, topZoneN = topOf(gc.byZone)
    local topCtx, topCtxN = topOf(gc.byCtx)
    local function ctxLabel(k) return L[ns.CONTEXT_LABEL[k] or "CTX_WORLD"] end
    if game > 0 then
        if pairKey and pairN >= game * PLACE_MIN then
            local ck, zone = ns.SplitPlaceKey(pairKey)
            place, placeN = zone .. L.LIST_SEP .. ctxLabel(ck), pairN
        elseif topZone and topZoneN >= game * PLACE_MIN then
            place, placeN = topZone, topZoneN
        elseif topCtx and topCtxN >= game * CTX_MIN then
            place, placeN = ctxLabel(topCtx), topCtxN
        end
    end

    return {
        total       = total,
        addon       = t.addon,
        game        = game,
        gfx         = gfx,
        topCause    = topCause,
        topCauseN   = topCauseN,
        combatFrac  = (game > 0) and (gc.combat / game) or 0,
        movingFrac  = (game > 0) and (gc.moving / game) or 0,
        place       = place,
        placeN      = placeN,
        -- No advice from a thin plurality. Restarts are certain, so exempt.
        tooFew      = topCause ~= "HEADLINE_GFX_CHANGE"
            and ((topCauseN or 0) < ADVICE_MIN_N or (topCauseN or 0) < game * ADVICE_MIN_SHARE),
        raidDominant = (gc.byCtx.raid or 0) > (game / 2),
    }
end

-- The settings worth lowering for the main cause: { base, meta, value }, plus
-- the analysis. The Overview and the Game & PC list both read this.
function Advisor:Suggestions()
    local a = self:Analyze()
    if not a or a.total == 0 or a.tooFew then return {}, a end
    local out = {}
    local list = effectiveAdvice(a.topCause or "HEADLINE_ENGINE", a.raidDominant)
    for i = 1, #list do
        local base = list[i]
        local meta = CVAR[base]
        if meta then
            local name, value, default = resolve(base, a.raidDominant)
            if name and isHigh(base, meta, value, default) then
                out[#out + 1] = { base = base, meta = meta, value = value }
            end
        end
    end
    return out, a
end

-- ---------------------------------------------------------------------------
-- The Overview. add(text, kind, icon): kind "head", "alert", "note" (panel
-- only) or "dim"; icon leads the line. The report runs the same builder.
-- ---------------------------------------------------------------------------
local ERROR_ROWS = 3

local function addErrors(add)
    local rows, total = ns.Errors:Collect()
    if total == 0 then return end
    local E = ns.Errors
    local anyAddon, anyGame = E.Kinds(rows, ERROR_ROWS)
    add(anyAddon and L.ADVISE_ERRORS_HEADER or L.ADVISE_ERRORS_GAME_HEADER, "alert")
    for i = 1, math.min(ERROR_ROWS, #rows) do
        local r = rows[i]
        add(format(L.ADVISE_ERROR_LINE, E.RowTitle(r), r.n), nil, E.Icon(r.name))
    end
    if #rows > ERROR_ROWS then add(format(L.TT_ERRORS_MORE, #rows - ERROR_ROWS), "dim") end
    if anyAddon then add(L.ADVISE_ERRORS_FIX) end
    if anyGame then add(L.ERRORS_GAME_HINT) end
    add("")
end

-- Windows clicked just before stutters no addon could be named for: the best
-- pointer to the addon there is.
local CLICK_ROWS = 3

local function addClicks(add)
    local recs = DB:GetRecentHitches(DB.settings.maxLogEntries or 100)
    local by, list = {}, {}
    for i = 1, #recs do
        local name = ns.UnnamedClick(recs[i])
        if name then
            local e = by[name]
            if not e then
                e = { name = name, n = 0, worst = 0 }
                by[name], list[#list + 1] = e, e
            end
            if recs[i].byClick then e.owner = recs[i].culprit end
            e.n = e.n + 1
            e.worst = math.max(e.worst, recs[i].ms or 0)
        end
    end
    if #list == 0 then return end
    sort(list, function(x, y)
        if x.n ~= y.n then return x.n > y.n end
        return x.name < y.name
    end)
    add(L.ADVISE_CLICK_HEADER, "head")
    add(L.ADVISE_CLICK_EXPLAIN, "note")
    for i = 1, math.min(CLICK_ROWS, #list) do
        local e, worst = list[i], floor(list[i].worst + 0.5)
        if e.owner then
            local who = format(L.CAUSE_BY_CLICK, ns.AddonTitle(e.owner))
            add(format(L.ADVISE_CLICK_LINE_ADDON, who, e.name, e.n, worst), nil, ns.AddonIcon(e.owner))
        else
            add(format(L.ADVISE_CLICK_LINE, e.name, e.n, worst))
        end
    end
    add("")
end

-- Graphics API comparison: the player's own measured A/B, never lore.
-- See DESIGN-NOTES.md: Graphics API.
local API_MIN_MINUTES = 20   -- per API before any verdict
local API_RATIO       = 2    -- one side at least this much worse
local API_STUTTER_MIN = 2    -- per hour, on the worse side
local API_SLOW_MIN    = 2    -- per minute, on the worse side
local API_TRY_STUTTERS = 5   -- game-caused stutters before suggesting the test
local API_TRY_SLOW    = 10   -- or slow frames per minute over 10 minutes

local function apiRates(b)
    local sec = b and b.sec or 0
    if sec <= 0 then return nil end
    return { min = sec / 60, stutters = b.stutters * 3600 / sec, slow = b.slow * 60 / sec }
end

local function clearlyBetter(x, y, floorWorse)
    local worse, better = math.max(x, y), math.min(x, y)
    if worse < floorWorse or worse < better * API_RATIO then return nil end
    return x < y and 1 or 2
end

local function addGraphicsApi(add, a)
    local GI = ns.GraphicsInfo
    local by = DB.data.totals.byApi or {}
    local now = GI.CurrentAPI()
    local other = GI.OtherAPI(now)
    if other and not GI.AvailableAPIs()[other] then other = nil end

    local list = {}
    for api, b in pairs(by) do
        local r = apiRates(b)
        if r and r.min >= 1 then r.api = api; list[#list + 1] = r end
    end
    sort(list, function(x, y) return x.api > y.api end)

    local mine = now and apiRates(by[now])
    local needTry = #list < 2 and other and (
        (a.game >= API_TRY_STUTTERS and a.game >= a.addon)
        or (mine and mine.min >= 10 and mine.slow >= API_TRY_SLOW))
    if #list < 2 and not needTry then return end

    add(L.ADVISE_API_HEADER, "head")
    add(L.ADVISE_API_EXPLAIN, "note")
    -- No rates before the verdict's minimum: a minute's figure reads as a result.
    for i = 1, #list do
        local r = list[i]
        if r.min < API_MIN_MINUTES then
            local key = (r.api == now) and L.ADVISE_API_SHORT_NOW or L.ADVISE_API_SHORT
            add(format(key, GI.APIName(r.api), floor(r.min + 0.5)))
        else
            local key = (r.api == now) and L.ADVISE_API_LINE_NOW or L.ADVISE_API_LINE
            add(format(key, GI.APIName(r.api), r.stutters, r.slow, floor(r.min + 0.5)))
        end
    end

    -- Many slow frames are the biggest number here, so say what they mean.
    if mine and mine.min >= 10 and mine.slow >= API_TRY_SLOW then
        add(format(L.ADVISE_SLOW_NOTE, mine.slow))
    end

    local short
    if #list == 2 then
        for i = 1, 2 do
            if list[i].min < API_MIN_MINUTES and (not short or list[i].min < short.min) then short = list[i] end
        end
    end
    if needTry then
        add(format(L.ADVISE_API_TRY, GI.APIName(other)))
    elseif short then
        add(format(L.ADVISE_API_NEED, GI.APIName(short.api), API_MIN_MINUTES - floor(short.min)))
    elseif #list == 2 then
        local x, y = list[1], list[2]
        local byStutter = clearlyBetter(x.stutters, y.stutters, API_STUTTER_MIN)
        local bySlow = clearlyBetter(x.slow, y.slow, API_SLOW_MIN)
        if byStutter and (not bySlow or bySlow == byStutter) then
            add(format(L.ADVISE_API_BETTER, GI.APIName((byStutter == 1 and x or y).api)))
        elseif bySlow and not byStutter then
            add(format(L.ADVISE_API_BETTER_SLOW, GI.APIName((bySlow == 1 and x or y).api)))
        else
            add(L.ADVISE_API_SAME)
        end
    end
    add(L.ADVISE_API_LIMIT, "dim")
    add("")
end

-- Stutters and slow frames on a steady timer, the latest pattern found.
-- See DESIGN-NOTES.md: Clockwork.
local function addClockwork(add)
    local c = DB.data.totals.clockwork
    if not (c and c.period) then return end
    add(L.ADVISE_CLOCK_HEADER, "head")
    add(format(L.ADVISE_CLOCK_LINE, c.period, c.hits or 0, c.of or 0, date("%Y-%m-%d %H:%M", c.t or 0)))
    add(L.ADVISE_CLOCK_TIP)
    add("")
end

function Advisor:Build(add)
    addErrors(add)

    add(L.ADVISE_WHY_HEADER, "head")
    add(L.ADVISE_WHAT_IS, "note")
    add("")

    local suggestions, a = self:Suggestions()
    if not a or (a.total == 0 and a.gfx == 0) then
        add(L.ADVISE_VERDICT_NONE)
        -- Slow frames alone can still show a timer or warrant the API test.
        if a then
            add("")
            addClockwork(add)
            addGraphicsApi(add, a)
        end
        return
    end

    -- Verdict: addons vs. the game. The name leads, so its icon leads the line.
    local selfIcon = ns.AddonIcon(ns.ADDON)
    if a.total == 0 then
        -- Only graphics restarts so far: no verdict to give.
    elseif a.addon > a.game then
        add(format(L.ADVISE_VERDICT_ADDON, a.addon, a.total), nil, selfIcon)
    else
        add(format(L.ADVISE_VERDICT_GAME, a.game, a.total), nil, selfIcon)
    end
    if a.gfx > 0 then add(format(L.ADVISE_GFX_LEFT_OUT, a.gfx)) end

    -- Where/when they cluster.
    local parts = {}
    if a.combatFrac >= 0.5 then parts[#parts + 1] = L.ADVISE_PAT_COMBAT end
    if a.movingFrac >= 0.5 then parts[#parts + 1] = L.ADVISE_PAT_TRAVEL end
    if #parts > 0 then add(format(L.ADVISE_WHERE, concat(parts, L.LIST_SEP))) end
    if a.place then add(format(L.ADVISE_PLACE, a.place, a.placeN, a.game)) end
    -- Normal frames pinned to the foreground limit: the PC has power to spare.
    local _, capFPS = ns.Detector:GetBaselineCap()
    if capFPS then add(format(L.ADVISE_PC_HEADROOM, capFPS)) end
    add("")

    addClicks(add)

    -- What's causing them (cause breakdown, biggest first). Restarts listed too.
    if a.game + a.gfx > 0 then
        add(L.ADVISE_CAUSE_HEADER, "head")
        local arr = {}
        for k, n in pairs(DB.data.totals.causes) do arr[#arr + 1] = { k = k, n = n } end
        sort(arr, function(x, y)
            if x.n ~= y.n then return x.n > y.n end
            return x.k < y.k
        end)
        for i = 1, #arr do
            add(format(L.EXPORT_CAUSE_LINE, L[arr[i].k], arr[i].n))
        end
        add("")
    end

    addClockwork(add)
    addGraphicsApi(add, a)

    -- What you can try.
    add(L.ADVISE_TRY_HEADER, "head")
    if a.tooFew then
        add(L.ADVISE_TOO_FEW)
        return
    end
    local tipKey = TIP[a.topCause or "HEADLINE_ENGINE"]
    if tipKey then add(L[tipKey]) end
    if a.raidDominant then add(L.ADVISE_RAID_NOTE, "dim") end
    for i = 1, #suggestions do
        local s = suggestions[i]
        if s.meta.kind == "toggle" then
            add("- " .. format(L.ADVISE_TOGGLE, menuLabel(s.base, s.meta)))
        else
            add("- " .. format(L.ADVISE_SLIDER, menuLabel(s.base, s.meta), menuValue(s.base, s.value)))
        end
    end
    if NO_SETTINGS[a.topCause] then return end
    if #suggestions == 0 then add(L.ADVISE_SETTINGS_OK) end
    add("")

    -- Where to change them. Every setting's value is on the Game & PC tab.
    add(L.ADVISE_CHANGE_WHERE)
    local aio = "AdvancedInterfaceOptions"
    if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(aio) then
        add(format(L.ADVISE_AIO, ns.AddonTitle(aio)), nil, ns.AddonIcon(aio))
    end
end

-- The Overview as plain text, every line included. For harnesses.
function Advisor:BuildAdviceText()
    local lines = {}
    self:Build(function(s) lines[#lines + 1] = s or "" end)
    return concat(lines, "\n")
end
