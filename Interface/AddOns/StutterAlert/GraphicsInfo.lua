local _, ns = ...
local L = ns.L

-- ---------------------------------------------------------------------------
-- The graphics menu's own names and value words, so the report and the advice
-- read exactly like the game's menu in every language. Copied from Blizzard's
-- settings code per client. See DESIGN-NOTES.md: Graphics names.
-- ---------------------------------------------------------------------------
local G = {}
ns.GraphicsInfo = G

local floor = math.floor

local DIS, ENA = "VIDEO_OPTIONS_DISABLED", "VIDEO_OPTIONS_ENABLED"
local LOW, FAIR, MED = "VIDEO_OPTIONS_LOW", "VIDEO_OPTIONS_FAIR", "VIDEO_OPTIONS_MEDIUM"
local HIGH, ULTRA, UHIGH = "VIDEO_OPTIONS_HIGH", "VIDEO_OPTIONS_ULTRA", "VIDEO_OPTIONS_ULTRA_HIGH"

local function gameString(name)
    local v = name and rawget(_G, name)
    if type(v) == "string" and v ~= "" then return v end
    return nil
end

local function videoSupports(fn)
    local vo = rawget(_G, "C_VideoOptions")
    if not (vo and vo[fn]) then return false end
    local ok, r = pcall(vo[fn])
    return ok and r == true
end

local function readCVar(name)
    if not (C_CVar and C_CVar.GetCVarInfo) then return nil end
    local ok, v = pcall(C_CVar.GetCVarInfo, name)
    if not ok or v == nil then return nil end
    return v
end

-- Built on first use: C_VideoOptions answers reliably only after login.
local entries

local function build()
    -- Only Forever's settings code has this API, and it rescales some menus.
    local vo = rawget(_G, "C_VideoOptions")
    local forever = vo and vo.IsSecondaryLightingSupported ~= nil
    local secondary = videoSupports("IsSecondaryLightingSupported")
    local pbr = videoSupports("IsPBRWaterSupported")

    -- kind: values = 0-based list of value-word globals; slider = shown as value + 1.
    local list = {
        { cvar = "graphicsQuality", label = "BASE_GRAPHICS_QUALITY", slider = true },
        { cvar = "graphicsShadowQuality", label = "SHADOW_QUALITY", fallback = "CVAR_SHADOW",
          values = { LOW, FAIR, MED, HIGH, ULTRA, UHIGH } },
        { cvar = "graphicsLiquidDetail", label = (forever and pbr) and "LEGACY_LIQUID_DETAIL" or "LIQUID_DETAIL",
          fallback = "CVAR_LIQUID", values = { LOW, FAIR, MED, HIGH } },
        { cvar = "graphicsPBRLiquidDetail", label = "PBR_LIQUID_DETAIL", values = { LOW, HIGH, ULTRA }, skip = not pbr },
        { cvar = "graphicsParticleDensity", label = "PARTICLE_DENSITY", fallback = "CVAR_PARTICLE",
          values = secondary and { LOW, FAIR, MED, HIGH, ULTRA } or { DIS, LOW, FAIR, MED, HIGH, ULTRA } },
        { cvar = "graphicsSSAO", label = "SSAO_LABEL", fallback = "CVAR_SSAO", values = { DIS, LOW, MED, HIGH, ULTRA } },
        { cvar = "graphicsDepthEffects", label = "DEPTH_EFFECTS", fallback = "CVAR_DEPTH", values = { DIS, LOW, MED, HIGH } },
        { cvar = "graphicsComputeEffects", label = "COMPUTE_EFFECTS",
          values = forever and { LOW, FAIR, MED, HIGH, ULTRA } or { DIS, LOW, MED, HIGH, ULTRA } },
        { cvar = "graphicsOutlineMode", label = "OUTLINE_MODE", values = { DIS, MED, HIGH },
          skip = forever and not videoSupports("IsOutlineModeSupported") },
        { cvar = "graphicsTextureResolution", label = "TEXTURE_DETAIL", fallback = "CVAR_TEXTURE_RES",
          values = { LOW, FAIR, HIGH } },
        { cvar = "graphicsSpellDensity", label = "SPELL_DENSITY", fallback = "CVAR_SPELL_DENSITY",
          values = { "VIDEO_OPTIONS_SFX_DENSITY_MIN", "VIDEO_OPTIONS_SFX_DENSITY_REDUCED", "VIDEO_OPTIONS_SFX_DENSITY_FULL" } },
        { cvar = "graphicsProjectedTextures", label = "PROJECTED_TEXTURES", fallback = "CVAR_PROJECTED", values = { DIS, ENA } },
        { cvar = "graphicsLightMode", label = "LIGHTING_MODE", values = { FAIR, MED, HIGH, ULTRA }, skip = not secondary },
        { cvar = "graphicsViewDistance", label = "FARCLIP", fallback = "CVAR_VIEW_DISTANCE", slider = true },
        { cvar = "graphicsEnvironmentDetail", label = "ENVIRONMENT_DETAIL", fallback = "CVAR_ENV_DETAIL", slider = true },
        { cvar = "graphicsGroundClutter", label = "GROUND_CLUTTER", fallback = "CVAR_GROUND_CLUTTER", slider = true },
        -- Display settings: one value, no raid copy.
        { cvar = "vsync", label = "VERTICAL_SYNC", fallback = "CVAR_VSYNC", values = { DIS, ENA }, noRaid = true },
        { cvar = "LowLatencyMode", label = "LOW_LATENCY_MODE", noRaid = true,
          values = forever and { "GX_ADAPTER_AUTO_DETECT", DIS, "VIDEO_OPTIONS_BUILTIN", "VIDEO_OPTIONS_NVIDIA_REFLEX",
              "VIDEO_OPTIONS_NVIDIA_REFLEX_BOOST", "VIDEO_OPTIONS_INTEL_XELL" }
              or { DIS, "VIDEO_OPTIONS_BUILTIN", "VIDEO_OPTIONS_NVIDIA_REFLEX", "VIDEO_OPTIONS_NVIDIA_REFLEX_BOOST",
              "VIDEO_OPTIONS_INTEL_XELL" } },
        -- The menu's checkbox stores 3 for on and 2 for off.
        { cvar = "gxMaxFrameLatency", label = "TRIPLE_BUFFER", noRaid = true, words = { ["2"] = DIS, ["3"] = ENA } },
        { cvar = "shadowrt", label = "RT_SHADOW_QUALITY", noRaid = true, values = { DIS, FAIR, MED, HIGH }, skip = secondary },
    }

    entries = { byCVar = {} }
    for i = 1, #list do
        local e = list[i]
        if not e.skip then
            entries[#entries + 1] = e
            entries.byCVar[e.cvar] = e
        end
    end
end

local function entryFor(cvar)
    if not entries then build() end
    return entries.byCVar[cvar]
end

-- The menu's label for a setting: the game's own string, else ours, else nil.
function G.Label(cvar)
    local e = entryFor(cvar)
    if not e then return nil end
    return gameString(e.label) or (e.fallback and L[e.fallback]) or nil
end

-- The menu's word for a value ("Low", "Disabled"), else the raw value.
function G.ValueName(cvar, value)
    local e = entryFor(cvar)
    local raw = tostring(value)
    if not e then return raw end
    local n = tonumber(value)
    if e.slider and n then return tostring(floor(n) + 1) end
    if e.words then return gameString(e.words[raw]) or raw end
    if e.values and n and n == floor(n) then
        return gameString(e.values[n + 1]) or raw
    end
    return raw
end

-- The setting's highest stored value on this client, or nil when not a scale.
function G.Max(cvar)
    local e = entryFor(cvar)
    if not e then return nil end
    if e.slider then return 9 end
    if e.values then return #e.values - 1 end
    return nil
end

-- Every setting this client has, in menu order: { cvar, label, value, raidValue }.
-- raidValue is set only when raid settings are on and the value differs.
function G.Lines()
    if not entries then build() end
    local raidOn = readCVar("RAIDsettingsEnabled") == "1"
    local out = {}
    for i = 1, #entries do
        local e = entries[i]
        local label = G.Label(e.cvar)
        local v = readCVar(e.cvar)
        if label and v ~= nil then
            local row = { cvar = e.cvar, label = label, value = G.ValueName(e.cvar, v) }
            if raidOn and not e.noRaid then
                local rv = readCVar("RAID" .. e.cvar)
                if rv ~= nil and rv ~= v then row.raidValue = G.ValueName(e.cvar, rv) end
            end
            out[#out + 1] = row
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- The graphics API running now ("D3D12"), which gxApi cannot say when set to
-- Auto. Re-read after GX_RESTARTED: Forever switches API without a restart.
-- ---------------------------------------------------------------------------
local apiNow, apiRead

local function plainString(v)
    local secret = rawget(_G, "issecretvalue")
    if secret then
        local ok, s = pcall(secret, v)
        if not ok or s then return nil end
    end
    if type(v) == "string" and v ~= "" then return v end
    return nil
end

function G.CurrentAPI()
    if not apiRead then
        apiRead = true
        apiNow = nil
        local fn = rawget(_G, "GetCurrentGraphicsAPI")
        if type(fn) == "function" then
            local ok, v = pcall(fn)
            if ok then apiNow = plainString(v) end
        end
    end
    return apiNow
end

-- The APIs this client offers, as a set of upper-case names.
function G.AvailableAPIs()
    local set = {}
    local fn = rawget(_G, "GetGraphicsAPIs")
    if type(fn) ~= "function" then return set end
    local r = { pcall(fn) }
    if not r[1] then return set end
    for i = 2, #r do
        local v = plainString(r[i])
        if v then set[v:upper()] = true end
    end
    return set
end

-- "DirectX 12" for "D3D12"; an API without a name of ours is shown as the game gives it.
function G.APIName(api)
    if type(api) ~= "string" then return nil end
    return rawget(L, "API_" .. api:upper()) or api
end

-- The other DirectX version, the only switch worth comparing; nil for anything else.
function G.OtherAPI(api)
    local u = type(api) == "string" and api:upper()
    if u == "D3D12" then return "D3D11" end
    if u == "D3D11" then return "D3D12" end
    return nil
end

local apiWatch = CreateFrame("Frame")
pcall(apiWatch.RegisterEvent, apiWatch, "GX_RESTARTED")
apiWatch:SetScript("OnEvent", function() apiRead = false end)

-- For a harness: forget the tables so the next call rebuilds them.
function G.Reset() entries = nil; apiRead = false end
