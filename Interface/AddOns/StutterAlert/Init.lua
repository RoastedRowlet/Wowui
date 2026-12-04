local _, ns = ...
local L = ns.L

local Detector = ns.Detector
local Overlay  = ns.Overlay
local Launcher = ns.Launcher
local DB       = ns.DB

local combatStart = 0

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")

events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == "StutterAlert" then
            DB:Init()
        elseif DB.data then
            -- A load-on-demand addon appeared after we started; refresh the list
            -- so it can be attributed.
            Detector:RebuildAddonList()
        end

    elseif event == "PLAYER_LOGIN" then
        Overlay:Create()
        Launcher:Update()
        Detector:RebuildAddonList()
        Detector:Enable()

    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Loading screens spike for reasons that aren't anyone's addon.
        Detector:StartGrace()
        Detector:RebuildAddonList()

        -- Memory costs about 50 ms to read, so it is sampled only here, inside
        -- the grace window just started. See DESIGN-NOTES.md: Memory sampling.
        Detector:SampleAddonMemory()

    elseif event == "PLAYER_REGEN_DISABLED" then
        combatStart = time()
        DB:BeginPull()
        Overlay:SetCombat(true)

    elseif event == "PLAYER_REGEN_ENABLED" then
        Overlay:SetCombat(false)
        Overlay:ShowPullSummary(combatStart)
    end
end)

-- ---------------------------------------------------------------------------
-- Slash commands
-- ---------------------------------------------------------------------------
-- Only two, for players who cannot reach the button: /sa opens the report, and
-- /sa reset brings a lost button back. Every setting lives in the right-click menu.
local function handleSlash(input)
    local cmd = (input or ""):lower():match("^%s*(%S*)")
    if cmd == "reset" then
        Overlay:ResetPosition()
        Overlay:ResetExportPosition()
        ns.Print(L.SLASH_RESET)
    else
        Overlay:ShowExport()
    end
end

SLASH_STUTTERALERT1 = "/sa"
SLASH_STUTTERALERT2 = "/stutteralert"
SlashCmdList["STUTTERALERT"] = handleSlash
