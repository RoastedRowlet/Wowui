local ADDON, ns = ...
local L      = ns.L
local format = string.format
local floor  = math.floor

-- Our own folder name, used to keep StutterAlert out of its own blame list.
ns.ADDON = ADDON

-- Profiler metric enum fields. See DESIGN-NOTES.md: Profiler on every client.
local M = Enum.AddOnProfilerMetric
ns.METRIC = {
    LastTime             = M.LastTime,             -- ms spent by the addon in the most recent tick
    RecentAverageTime    = M.RecentAverageTime,    -- avg over last 60 ticks
    SessionAverageTime   = M.SessionAverageTime,   -- avg since login: the chronic, always-on cost
    EncounterAverageTime = M.EncounterAverageTime, -- avg during the current encounter
    PeakTime             = M.PeakTime,
    CountTimeOver1Ms     = M.CountTimeOver1Ms,
    CountTimeOver5Ms     = M.CountTimeOver5Ms,
    CountTimeOver10Ms    = M.CountTimeOver10Ms,
    CountTimeOver50Ms    = M.CountTimeOver50Ms,
    CountTimeOver100Ms   = M.CountTimeOver100Ms,
    CountTimeOver500Ms   = M.CountTimeOver500Ms,
    CountTimeOver1000Ms  = M.CountTimeOver1000Ms,
}

-- Severity state machine levels.
ns.STATE = {
    CALM     = 1,
    ELEVATED = 2,
    CRITICAL = 3,
}

-- Colors per state (r, g, b). ENGINE has its own hue: a game cause, not an addon.
ns.COLOR = {
    [ns.STATE.CALM]     = { 0.35, 0.70, 0.40 }, -- soft green
    [ns.STATE.ELEVATED] = { 0.95, 0.65, 0.20 }, -- amber
    [ns.STATE.CRITICAL] = { 0.90, 0.25, 0.25 }, -- red
    ENGINE              = { 0.40, 0.55, 0.90 }, -- blue-ish: not addons
    -- Grey while monitoring is suspended by a frame cap. It must read as "off":
    -- green would claim everything was measured and fine.
    THROTTLED           = { 0.45, 0.45, 0.48 },
}

-- Icons are { tex = path or file ID } or { atlas = name }. Real textures use
-- ns.SetIcon; text-only places (tooltip, chat, menu) use ns.IconMarkup.
ns.ICON_GAME     = { tex = 939375 }
ns.ICON_FALLBACK = { tex = "Interface\\ICONS\\INV_Misc_QuestionMark" }

-- An addon's own icon: IconTexture, then IconAtlas, then the question mark.
function ns.ResolveAddonIcon(name)
    local tex = C_AddOns.GetAddOnMetadata(name, "IconTexture")
    if tex and tex ~= "" then return { tex = tex } end
    local atlas = C_AddOns.GetAddOnMetadata(name, "IconAtlas")
    if atlas and atlas ~= "" and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
        return { atlas = atlas }
    end
    return ns.ICON_FALLBACK
end

-- Stutters charged to a shared-library host are grouped under this key, never
-- the host's name. No addon folder can contain "@". DESIGN-NOTES.md: Shared Ace frames.
ns.SHARED_KEY = "@shared"

-- The window clicked just before a stutter the profiler could not name an addon
-- for, or nil. That includes stutters later named by that click (`byClick`).
function ns.UnnamedClick(r)
    local clicked = r.ev and r.ev.clicked
    if type(clicked) ~= "string" or clicked == "" then return nil end
    -- Saved before the Detector dropped the root frames.
    if clicked == "UIParent" or clicked == "WorldFrame" then return nil end
    if r.isAddon and r.culprit ~= ns.SHARED_KEY and not r.byClick then return nil end
    return clicked
end

ns.addonIcon = ns.addonIcon or {}
function ns.AddonIcon(name)
    if not name or name == ns.SHARED_KEY then return ns.ICON_FALLBACK end
    local cached = ns.addonIcon[name]
    if cached == nil then
        cached = ns.ResolveAddonIcon(name)
        ns.addonIcon[name] = cached
    end
    return cached
end

function ns.SetIcon(texture, spec)
    spec = spec or ns.ICON_FALLBACK
    if spec.atlas then texture:SetAtlas(spec.atlas) else texture:SetTexture(spec.tex) end
end

-- A font object's (or its global name's) size in UI units, 13 if unknown.
function ns.FontSize(font)
    if type(font) == "string" then font = rawget(_G, font) end
    if type(font) == "table" and type(font.GetFont) == "function" then
        local ok, _, h = pcall(font.GetFont, font)
        if ok and type(h) == "number" and h > 0 then return h end
    end
    return 13
end

-- Inline icon for text of this size: a little larger than the letters, lowered
-- so its middle meets theirs. WoW stands inline icons on the baseline and has
-- no centring option. See DESIGN-NOTES.md: Addon icons.
local ICON_SCALE, LETTER_MID = 1.2, 0.36
function ns.IconMarkup(spec, fontSize)
    spec, fontSize = spec or ns.ICON_FALLBACK, fontSize or 13
    local h = math.floor(fontSize * ICON_SCALE + 0.5)
    local dy = -math.floor(h / 2 - fontSize * LETTER_MID + 0.5)
    if spec.atlas then return ("|A:%s:%d:%d:0:%d|a"):format(spec.atlas, h, h, dy) end
    return ("|T%s:%d:%d:0:%d|t"):format(tostring(spec.tex), h, h, dy)
end

function ns.AddonGlyph(name, fontSize) return ns.IconMarkup(ns.AddonIcon(name), fontSize) end

-- The file and texture coordinates AddTexture needs, or nil where it cannot be used.
local function tipTexture(tt, spec)
    local anchors = Enum and Enum.TooltipTextureAnchor
    if not (anchors and anchors.LeftCenter and type(tt.AddTexture) == "function") then return nil end
    if spec.tex then return spec.tex end
    local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(spec.atlas)
    if type(info) ~= "table" or not (info.file or info.filename) then return nil end
    return info.file or info.filename, { left = info.leftTexCoord, right = info.rightTexCoord,
        top = info.topTexCoord, bottom = info.bottomTexCoord }
end

-- A tooltip line led by an icon. AddTexture lets WoW centre the icon on the line;
-- inline markup only where a tooltip lacks it. See DESIGN-NOTES.md: Addon icons.
local function tipLead(tt, spec, size, add)
    spec = spec or ns.ICON_FALLBACK
    local file, coords = tipTexture(tt, spec)
    if not file then
        add(ns.IconMarkup(spec, size) .. " ")
        return
    end
    add("")
    local h = math.floor((size or 13) * ICON_SCALE + 0.5)
    pcall(tt.AddTexture, tt, file, { width = h, height = h, anchor = Enum.TooltipTextureAnchor.LeftCenter, texCoords = coords })
end

function ns.TipLine(tt, spec, size, text, r, g, b, wrap)
    tipLead(tt, spec, size, function(lead) tt:AddLine(lead .. text, r, g, b, wrap) end)
end

function ns.TipDoubleLine(tt, spec, size, left, right, lr, lg, lb, rr, rg, rb)
    tipLead(tt, spec, size, function(lead) tt:AddDoubleLine(lead .. left, right, lr, lg, lb, rr, rg, rb) end)
end

-- Strip color codes (|cAARRGGBB ... |r) so self-colored addon titles show plain.
function ns.StripColor(s)
    if type(s) ~= "string" then return s end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", "")
    s = s:gsub("|r", "")
    return s
end

function ns.AddonTitle(folder, title)
    if folder == ns.SHARED_KEY then return ns.L.CAUSE_SHARED_GROUP end
    return ns.StripColor(title or (ns.addonTitle and ns.addonTitle[folder]) or folder)
end

-- A stutter's addon as shown: "X (by click)" when the clicked window named it.
function ns.CulpritLabel(r)
    local name = ns.AddonTitle(r.culprit, r.culpritTitle)
    return r.byClick and ns.L.CAUSE_BY_CLICK:format(name) or name
end

-- An addon's name led by its inline icon, for text-only places.
function ns.AddonLabel(folder, title, fontSize)
    return ns.AddonGlyph(folder, fontSize) .. " " .. ns.AddonTitle(folder, title)
end

-- Every mention of an addon's name in a sentence, led by its icon. Translations
-- keep addon names in English, so this works in every language.
function ns.MarkAddon(s, folder, fontSize)
    local label = ns.AddonLabel(folder, folder, fontSize)
    return (s:gsub(folder, function() return label end))
end

-- A chat line from StutterAlert, its icon sized to the chat font.
function ns.Print(msg)
    local cf = DEFAULT_CHAT_FRAME
    cf:AddMessage(ns.AddonGlyph(ns.ADDON, ns.FontSize(cf)) .. " |cff66ccff" .. ns.L.ADDON_TITLE .. "|r: " .. msg)
end

-- Per-addon version string, cached. Reported verbatim, never parsed or compared.
-- See DESIGN-NOTES.md: Version strings.
ns.addonVersion = ns.addonVersion or {}
function ns.AddonVersion(name)
    if not name or name == ns.SHARED_KEY then return nil end
    local cached = ns.addonVersion[name]
    if cached == nil then
        local ok, v = pcall(C_AddOns.GetAddOnMetadata, name, "Version")
        -- `false` marks "asked, none declared", so we never re-query.
        cached = (ok and type(v) == "string" and v ~= "") and ns.StripColor(v) or false
        ns.addonVersion[name] = cached
    end
    if cached == false then return nil end
    return cached
end

-- Allocation buckets for hitch signatures. See DESIGN-NOTES.md: Allocation buckets.
ns.ALLOC_BUCKET = {
    NONE   = "ALLOC_NONE",
    SMALL  = "ALLOC_SMALL",
    MEDIUM = "ALLOC_MEDIUM",
    LARGE  = "ALLOC_LARGE",
}

function ns.AllocBucket(kb)
    if not kb or kb <= 16 then return ns.ALLOC_BUCKET.NONE end
    if kb < 256   then return ns.ALLOC_BUCKET.SMALL end
    if kb < 2048  then return ns.ALLOC_BUCKET.MEDIUM end
    return ns.ALLOC_BUCKET.LARGE
end

-- ---------------------------------------------------------------------------
-- Library packages, matched by name. A match only adds a caveat to the report,
-- never moves blame. See DESIGN-NOTES.md: Library packages.
-- ---------------------------------------------------------------------------
local LIB_PATTERNS = {
    "_Libraries$", "_Libs$", "_Lib$",
    "^!?[Ll]ib[A-Z]", "^LibStub$", "^CallbackHandler",
    "^Ace%d", "[Ll]ibraries$",
}

function ns.IsLibraryPackage(name)
    if type(name) ~= "string" then return false end
    for i = 1, #LIB_PATTERNS do
        if name:find(LIB_PATTERNS[i]) then return true end
    end
    return false
end

-- "ElvUI_Libraries" -> "ElvUI", only when that addon is loaded.
function ns.LibraryHostOf(name)
    if type(name) ~= "string" then return nil end
    local base = name:match("^(.-)_[Ll]ib")
    if base and base ~= "" and ns.addonTitle and ns.addonTitle[base] then
        return ns.addonTitle[base], base
    end
    return nil
end

-- Addons that created Ace3's shared frames. The profiler can charge other Ace3
-- addons' work to them. See DESIGN-NOTES.md: Shared Ace frames.
local ACE_FRAMES = { "AceAddon30Frame", "AceEvent30Frame" }
local aceHosts

function ns.AceHosts()
    if aceHosts then return aceHosts end
    local hosts, found = {}, false
    if type(issecurevariable) == "function" then
        for i = 1, #ACE_FRAMES do
            local name = ACE_FRAMES[i]
            if rawget(_G, name) then
                found = true
                local ok, secure, by = pcall(issecurevariable, _G, name)
                local secret = ok and type(issecretvalue) == "function" and issecretvalue(by)
                if ok and not secure and not secret and type(by) == "string" and by ~= "" then hosts[by] = true end
            end
        end
    end
    -- Cached only once the frames exist, so an early call cannot pin "none".
    if found then aceHosts = hosts end
    return hosts
end

function ns.IsAceHost(name)
    return type(name) == "string" and ns.AceHosts()[name] == true
end

-- Charged time here may be any addon's: an Ace3 frame host or a library package.
function ns.IsSharedHost(name)
    return ns.IsAceHost(name) or ns.IsLibraryPackage(name)
end

-- Loaded Ace3 addons by folder (each object's baseName; Details registers as
-- "_detalhes"), modules folded in, sorted. `except` is left out when given.
function ns.AceAddonsOtherThan(except)
    local list, seen = {}, {}
    local AceAddon = LibStub and LibStub("AceAddon-3.0", true)
    if not (AceAddon and type(AceAddon.addons) == "table") then return list end
    for _, obj in pairs(AceAddon.addons) do
        local base = type(obj) == "table" and rawget(obj, "baseName")
        if type(base) == "string" and base ~= except and not seen[base]
            and ns.addonTitle and ns.addonTitle[base] then
            seen[base] = true
            list[#list + 1] = base
        end
    end
    table.sort(list, function(a, b) return a:lower() < b:lower() end)
    return list
end

function ns.IsAceAddon(folder)
    local list = ns.AceAddonsOtherThan()
    for i = 1, #list do if list[i] == folder then return true end end
    return false
end

-- The loaded addon a clicked window belongs to, by its name: the longest loaded
-- folder the name starts with, ending at a word break. Library windows are never
-- credited. Scored on 950 real frames: 0 wrong. DESIGN-NOTES.md: Click attribution.
local CLICK_MIN_LEN = 4
function ns.ClickOwner(frameName)
    if type(frameName) ~= "string" then return nil end
    local name = frameName:gsub("^LibDBIcon10_", "")
    if name:find("^Lib%u") or name:find("^Ace%u") or name:find("^DetailsFramework") then return nil end
    local best
    for i = 1, C_AddOns.GetNumAddOns() do
        local f = C_AddOns.GetAddOnInfo(i)
        if type(f) == "string" and #f >= CLICK_MIN_LEN and (not best or #f > #best)
            and not f:find("^Blizzard_") and name:sub(1, #f) == f and C_AddOns.IsAddOnLoaded(i) then
            local nx = name:sub(#f + 1, #f + 1)
            if nx == "" or nx:find("^[%u%d_]") then best = f end
        end
    end
    return best
end

-- Whether the window clicked just before may name a stutter's addon: it must
-- belong to a loaded addon, and for a stutter the game charged to the shared
-- Ace3 host, that addon must be an Ace3 addon too, or the facts disagree.
function ns.ClickAttribution(clicked, viaHost)
    local owner = ns.ClickOwner(clicked)
    if not owner then return nil end
    if viaHost and ns.IsAceHost(viaHost) and not ns.IsAceAddon(owner) then return nil end
    return owner
end

-- Who listens to each event through AceEvent, by folder (AceAddon's baseName).
-- A listener with no folder is counted, not guessed. See DESIGN-NOTES.md: Ace3 listeners.
function ns.AceListenersFor(eventNames)
    local AceEvent = LibStub and LibStub("AceEvent-3.0", true)
    local reg = AceEvent and type(AceEvent.events) == "table" and AceEvent.events.events
    if type(reg) ~= "table" then return nil end
    local out
    for i = 1, #eventNames do
        local ev = eventNames[i]
        local targets = type(ev) == "string" and rawget(reg, ev)
        if type(targets) == "table" and next(targets) then
            local seen, who, unnamed = {}, {}, 0
            for target in pairs(targets) do
                local base = type(target) == "table" and rawget(target, "baseName")
                if type(base) == "string" and base ~= "" then
                    if not seen[base] then seen[base] = true; who[#who + 1] = base end
                else
                    unnamed = unnamed + 1
                end
            end
            table.sort(who, function(a, b) return a:lower() < b:lower() end)
            out = out or {}
            out[#out + 1] = { event = ev, who = who, unnamed = (unnamed > 0) and unnamed or nil }
        end
    end
    return out
end

-- Seconds -> a short duration; nil below one second, so callers drop the line.
function ns.FormatDuration(sec)
    if type(sec) ~= "number" or sec < 1 then return nil end
    local whole = floor(sec)
    local h = floor(whole / 3600)
    local m = floor((whole % 3600) / 60)
    if h > 0 then return format(L.DUR_HM, h, m) end
    if m > 0 then return format(L.DUR_M, m) end
    return format(L.DUR_S, whole)
end

-- Kilobytes -> a readable size, switching to MB once that reads better.
function ns.FormatKB(kb)
    if type(kb) ~= "number" then return nil end
    if kb >= 1024 then
        return format(L.UNIT_MB, kb / 1024)
    end
    return format(L.UNIT_KB, floor(kb + 0.5))
end

-- Context bucket keys to locale keys. Only retail's five-man label names
-- Mythic+, which no Classic client has.
ns.CONTEXT_LABEL = {
    raid     = "CTX_RAID",
    dungeon  = ns.IsRetail and "CTX_DUNGEON" or "CTX_DUNGEON_PLAIN",
    pvp      = "CTX_PVP",
    city     = "CTX_CITY",
    world    = "CTX_WORLD",
    scenario = "CTX_SCENARIO",
}

-- An addon's worst stutter as the whole frame's length, the figure Recent
-- shows; saves from before peakFrameMs fall back to the addon's own share.
function ns.AggWorst(agg)
    return (agg and (agg.peakFrameMs or agg.peakMs)) or 0
end

-- One key per context and zone, so the advice never pairs a zone with a
-- context counted from other stutters. Zone names hold no tab.
function ns.PlaceKey(ctxKey, zone) return ctxKey .. "\t" .. zone end
function ns.SplitPlaceKey(key) return key:match("^([^\t]*)\t(.*)$") end

-- Severity level -> locale key.
ns.SEVERITY_LABEL = {
    [ns.STATE.CALM]     = "SEV_CALM",
    [ns.STATE.ELEVATED] = "SEV_ELEVATED",
    [ns.STATE.CRITICAL] = "SEV_CRITICAL",
}

-- Frame-cap console variable to the locale key of its options-menu name.
ns.CAP_CVAR_LABEL = {
    maxFPSBk = "CVAR_MAX_FPS_BK",
    maxFPS   = "CVAR_MAX_FPS",
}

-- Readable name for a cap console variable; the raw name if unmapped.
function ns.CapCVarLabel(name)
    if type(name) ~= "string" then return nil end
    local key = ns.CAP_CVAR_LABEL[name]
    return key and L[key] or name
end
