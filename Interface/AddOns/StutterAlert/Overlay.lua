local _, ns = ...
local L     = ns.L
local DB    = ns.DB
local STATE = ns.STATE
local COLOR = ns.COLOR

local format  = string.format
local GetTime = GetTime

local Overlay = {}
ns.Overlay = Overlay

local BAR_HEIGHT  = 24
local BAR_WIDTH   = 190  -- min width for the (wider) pull-summary toast

-- Toast animation and spacing. Durations live in DB.settings.
local TOAST_FADE_IN = 0.15  -- seconds to fade a new toast in
local TOAST_FADE    = 0.5   -- seconds to fade an expiring toast out
local TOAST_SPACING = 2     -- pixels between stacked toasts
local TOAST_PAD     = 4     -- pixels between the button and the nearest toast
local MIN_PULL_SEC  = 3     -- ignore combats shorter than this with no hitches
local TOAST_ICON    = 16    -- banner icon size

local frame, bg, pulse
local inCombat = false

-- Toast stack: toasts[1] is the newest, nearest the button; older ones move
-- away in the growth direction.
local toasts    = {}
local toastPool = {}
local driver    = CreateFrame("Frame")
driver:Hide()

-- ---------------------------------------------------------------------------
-- Toast frame pool: frames are reused, never made per toast.
-- ---------------------------------------------------------------------------
local function createToastFrame()
    local f = CreateFrame("Frame", nil, UIParent)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel(90) -- sit just under the anchor button
    f:Hide()

    local tbg = f:CreateTexture(nil, "BACKGROUND")
    tbg:SetAllPoints()
    f.bg = tbg

    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetSize(TOAST_ICON, TOAST_ICON)
    icon:SetPoint("LEFT", f, "LEFT", 6, 0)
    f.icon = icon

    f.label = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    return f
end

local function acquireToast()
    local f = table.remove(toastPool)
    if not f then f = createToastFrame() end
    f:SetAlpha(0)
    f:Show()
    return { frame = f }
end

local function releaseToast(t)
    if t and t.frame then
        t.frame:Hide()
        t.frame:ClearAllPoints()
        toastPool[#toastPool + 1] = t.frame
    end
end

local function enforceCap()
    local maxN = DB.settings.bannerStackMax or 4
    while #toasts > maxN do
        releaseToast(table.remove(toasts)) -- drop the oldest (end of the list)
    end
end

-- ---------------------------------------------------------------------------
-- Growth direction: shared by the toast stack and the tooltip anchor. Returns
-- (growsUp, alignRight). alignRight == true means "anchored on the right edge,
-- text right-justified, the stack grows to the left".
-- ---------------------------------------------------------------------------
local function getGrowthDir()
    local s = DB.settings
    local override = s.bannerGrowthOverride or "AUTO"
    if override == "LEFT_UP"    then return true,  true  end
    if override == "LEFT_DOWN"  then return false, true  end
    if override == "RIGHT_UP"   then return true,  false end
    if override == "RIGHT_DOWN" then return false, false end

    -- AUTO: derive from where the button sits on screen.
    local growsUp, alignRight = false, true
    if frame then
        local x, y = frame:GetCenter()
        local screenW, screenH = UIParent:GetRight(), UIParent:GetTop()
        if y and screenH then growsUp = not (y > (screenH / 2)) end
        if Overlay.dockedSide == "RIGHT" then
            alignRight = true
        elseif Overlay.dockedSide == "LEFT" then
            alignRight = false
        elseif x and screenW then
            alignRight = x > (screenW / 2)
        end
    end
    return growsUp, alignRight
end

-- "StutterAlert vX", plain: callers add the icon.
local function versionedTitle()
    local ver = C_AddOns.GetAddOnMetadata("StutterAlert", "Version") or L.UNKNOWN_SOURCE
    return format(L.TITLE_VERSION, L.TT_TITLE, ver)
end

-- ---------------------------------------------------------------------------
-- Position
-- ---------------------------------------------------------------------------
function Overlay:LayoutToasts()
    if not frame or #toasts == 0 then return end
    local growsUp, alignRight = getGrowthDir()

    for i = 1, #toasts do
        local f = toasts[i].frame
        f:ClearAllPoints()
        f.label:SetJustifyH(alignRight and "RIGHT" or "LEFT")

        local myCorner, anchorCorner, yOff
        if growsUp then
            myCorner     = alignRight and "BOTTOMRIGHT" or "BOTTOMLEFT"
            anchorCorner = alignRight and "TOPRIGHT"    or "TOPLEFT"
            yOff = (i == 1) and TOAST_PAD or TOAST_SPACING
        else
            myCorner     = alignRight and "TOPRIGHT"    or "TOPLEFT"
            anchorCorner = alignRight and "BOTTOMRIGHT" or "BOTTOMLEFT"
            yOff = (i == 1) and -TOAST_PAD or -TOAST_SPACING
        end

        if i == 1 then
            f:SetPoint(myCorner, frame, anchorCorner, 0, yOff)
        else
            f:SetPoint(myCorner, toasts[i - 1].frame, anchorCorner, 0, yOff)
        end
    end
end

-- Bag-bar buttons that can sit beside the micro menu (Forever's keyring does).
-- Checked with on-screen rectangles; a hidden button never blocks.
local DOCK_BLOCKERS = {
    "KeyRingButton", "MainMenuBarBackpackButton", "CharacterReagentBag0Slot",
    "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot", "CharacterBag3Slot",
}

local function spotFree(l, r, bottom, top)
    for i = 1, #DOCK_BLOCKERS do
        local b = _G[DOCK_BLOCKERS[i]]
        if b and b.IsVisible and b:IsVisible() then
            local bl, br, bb, bt = b:GetLeft(), b:GetRight(), b:GetBottom(), b:GetTop()
            if bl and br and bb and bt and l < br and r > bl and bottom < bt and top > bb then
                return false
            end
        end
    end
    return true
end

-- One frame later, so whatever moved the menu has finished; several moves in a
-- frame give one re-dock. Waits while Edit Mode is open: a half-dragged menu is
-- never docked to, and closing Edit Mode re-docks.
local redockQueued = false

local function editModeOpen()
    local em = rawget(_G, "EditModeManagerFrame")
    return em and em.IsEditModeActive and em:IsEditModeActive() and true or false
end

local function redock()
    if redockQueued or editModeOpen() then return end
    redockQueued = true
    C_Timer.After(0, function()
        redockQueued = false
        Overlay:RestorePosition()
    end)
end

-- Post-hooks on whatever the dock decision reads, so a move from any source
-- (Edit Mode, another addon, a bag bar toggle) re-docks. No timer.
-- DESIGN-NOTES.md: Docking waits for Edit Mode.
local dockHooked = setmetatable({}, { __mode = "k" })

local function hookDockFrame(f, showHide)
    if not f or dockHooked[f] then return end
    dockHooked[f] = true
    if type(f.SetPoint) == "function" then hooksecurefunc(f, "SetPoint", redock) end
    if showHide and f.HookScript then
        f:HookScript("OnShow", redock)
        f:HookScript("OnHide", redock)
    end
end

local function hookDockFrames()
    hookDockFrame(rawget(_G, "MicroMenuContainer"))
    hookDockFrame(rawget(_G, "MainMenuMicroButton"))
    hookDockFrame(rawget(_G, "CharacterMicroButton"))
    for i = 1, #DOCK_BLOCKERS do hookDockFrame(rawget(_G, DOCK_BLOCKERS[i]), true) end
    local em = rawget(_G, "EditModeManagerFrame")
    if em and em.HookScript and not dockHooked[em] then
        dockHooked[em] = true
        em:HookScript("OnHide", redock)
    end
end

-- The queue eye appears, vanishes and moves beside the micro menu at any time.
-- OnShow/OnHide catch SetShown and parent changes too, which a Show hook misses.
local eyeHooked = false

local function hookQueueEye()
    local eye = rawget(_G, "QueueStatusButton")
    if eyeHooked or not eye then return end
    eyeHooked = true
    eye:HookScript("OnShow", redock)
    eye:HookScript("OnHide", redock)
    if type(eye.UpdatePosition) == "function" then
        hooksecurefunc(eye, "UpdatePosition", redock)
    end
end

function Overlay:RestorePosition()
    if not frame then return end
    hookQueueEye()
    hookDockFrames()
    local s = DB.settings
    local GAP = 4  -- pixels between the micro button and the pill
    frame:ClearAllPoints()

    local btnSize = s.buttonSize
    if not btnSize then btnSize = "DEFAULT" end

    -- User-dragged custom position
    if not s.usingDefaultAnchor then
        local actualSize = (btnSize == "DEFAULT") and 32 or btnSize
        frame:SetPoint(s.point, UIParent, s.relativePoint, s.x, s.y)
        frame:SetSize(actualSize, actualSize)
        self.dockedSide = nil
        if #toasts > 0 then self:LayoutToasts() end
        return
    end

    local helpBtn = MainMenuMicroButton
    local charBtn = CharacterMicroButton
    local actualSize = btnSize

    if helpBtn and charBtn then
        if actualSize == "DEFAULT" then
            -- Match the micro button's height.
            local height = helpBtn:GetHeight()
            if height and height > 0 then
                actualSize = height
            else
                actualSize = 32
            end
        end

        -- Rightmost and leftmost buttons in the cluster.
        local rightTarget = helpBtn
        local leftTarget = charBtn

        -- A visible queue eye beside the micro menu joins the cluster, so the button
        -- docks past it.
        if QueueStatusButton and QueueStatusButton:IsVisible() then
            local hx, hy = helpBtn:GetCenter()
            local cx, cy = charBtn:GetCenter()
            local qx, qy = QueueStatusButton:GetCenter()

            -- Check if LFG eye is clustered near the right side
            if hx and qx and hy and qy and math.abs(hx - qx) < 150 and math.abs(hy - qy) < 150 then
                local qRight, hRight = QueueStatusButton:GetRight(), helpBtn:GetRight()
                if qRight and hRight and qRight > hRight then
                    rightTarget = QueueStatusButton
                end
            end

            -- Check if LFG eye is clustered near the left side
            if cx and qx and cy and qy and math.abs(cx - qx) < 150 and math.abs(cy - qy) < 150 then
                local qLeft, cLeft = QueueStatusButton:GetLeft(), charBtn:GetLeft()
                if qLeft and cLeft and qLeft < cLeft then
                    leftTarget = QueueStatusButton
                end
            end
        end

        local helpRight = rightTarget:GetRight()
        local screenW   = UIParent:GetRight()

        local roomRight = true
        if helpRight and screenW then
            roomRight = (helpRight + GAP + BAR_WIDTH) <= screenW
        end

        local cx, cy = rightTarget:GetCenter()
        local rightFree = not (helpRight and cy)
            or spotFree(helpRight + GAP, helpRight + GAP + actualSize, cy - actualSize / 2, cy + actualSize / 2)

        if roomRight and not rightFree then
            -- Forever: keyring to the right, spells to the left. Sit centred on
            -- the menu's last button; centre of screen only if that is taken too.
            local top = rightTarget:GetTop()
            local half = actualSize / 2
            if top and cx and spotFree(cx - half, cx + half, top + GAP, top + GAP + actualSize) then
                frame:SetPoint("BOTTOM", rightTarget, "TOP", 0, GAP)
                self.dockedSide = "TOP"
            else
                DB:CentreAnchor()
                if DEFAULT_CHAT_FRAME then ns.Print(L.SLASH_RESET) end
                return self:RestorePosition()
            end
        elseif roomRight then
            -- Right of the rightmost icon, centred vertically.
            frame:SetPoint("LEFT", rightTarget, "RIGHT", GAP, 0)
            self.dockedSide = "RIGHT"
        else
            -- Left of the leftmost icon, centred vertically.
            frame:SetPoint("RIGHT", leftTarget, "LEFT", -GAP, 0)
            self.dockedSide = "LEFT"
        end
    else
        -- No micro menu found.
        if actualSize == "DEFAULT" then actualSize = 32 end
        frame:SetPoint("TOP", UIParent, "TOP", 0, -200)
        self.dockedSide = nil
    end

    frame:SetSize(actualSize, actualSize)

    -- Toasts follow the anchor if it moved.
    if #toasts > 0 then
        self:LayoutToasts()
    end
end

local function savePosition()
    local s = DB.settings
    local left, bottom = frame:GetLeft(), frame:GetBottom()
    if not left or not bottom then return end
    frame:ClearAllPoints()
    frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
    s.usingDefaultAnchor = false
    s.point, s.relativePoint = "BOTTOMLEFT", "BOTTOMLEFT"
    s.x, s.y = left, bottom
end

-- The default: docked to the micro menu, locked.
function Overlay:DockToMenu()
    DB.settings.usingDefaultAnchor = true
    DB.settings.locked = true
    self:RestorePosition()
    self:UpdateMouse()
end

function Overlay:ResetPosition()
    DB:CentreAnchor()
    DB.settings.bannerGrowthOverride = "AUTO"
    DB.settings.buttonSize = "DEFAULT"
    self:RestorePosition()
    self:UpdateMouse()
end

-- ---------------------------------------------------------------------------
-- Mouse / combat behavior
-- ---------------------------------------------------------------------------
-- Always takes the mouse, so the tooltip works in combat. Locking only stops
-- dragging (OnDragStart).
function Overlay:UpdateMouse()
    if not frame then return end
    frame:EnableMouse(true)
end

function Overlay:SetCombat(state)
    inCombat = state and true or false
    self:UpdateMouse()
end

function Overlay:SetLocked(locked)
    DB.settings.locked = locked and true or false
    self:UpdateMouse()
end

-- ---------------------------------------------------------------------------
-- Tooltip (built on demand, only when hovered)
-- ---------------------------------------------------------------------------
local function formatTimeAgo(timestamp)
    local diff = time() - timestamp
    if diff < 60 then
        return format(L.TT_TIME_SEC, diff)
    elseif diff < 3600 then
        return format(L.TT_TIME_MIN, math.floor(diff / 60))
    else
        return format(L.TT_TIME_HOUR, math.floor(diff / 3600))
    end
end

local function getMsColor(ms)
    local s = DB.settings
    if ms >= s.criticalFrameMs then
        local c = COLOR[STATE.CRITICAL]
        return c[1], c[2], c[3]
    elseif ms >= s.hitchThresholdMs then
        local c = COLOR[STATE.ELEVATED]
        return c[1], c[2], c[3]
    else
        local c = COLOR[STATE.CALM]
        return c[1], c[2], c[3]
    end
end

-- Plain-English definition shown for the newest hitch (one per confidence tier).
local CAUSE_DEF = {
    HEADLINE_LOADING   = "DEF_LOADING",
    HEADLINE_GC        = "DEF_GC",
    HEADLINE_SUSTAINED = "DEF_SUSTAINED",
    HEADLINE_SCENE     = "DEF_SCENE",
    HEADLINE_COMBAT_FX = "DEF_COMBAT_FX",
    HEADLINE_STREAMING = "DEF_STREAMING",
    HEADLINE_ENGINE    = "DEF_ENGINE",
    HEADLINE_UNCLEAR   = "DEF_UNCLEAR",
    HEADLINE_GFX_CHANGE  = "DEF_GFX_CHANGE",
    HEADLINE_WINDOW_LOAD = "DEF_WINDOW_LOAD",
    HEADLINE_CLICK_UI    = "DEF_CLICK_UI",
    HEADLINE_PERF_TOOLTIP = "DEF_PERF_TOOLTIP",
}

local function defKeyFor(r)
    if r.isAddon then return "DEF_ADDON" end
    return CAUSE_DEF[r.causeKey or "HEADLINE_ENGINE"] or "DEF_ENGINE"
end

-- "While this happened: ..." line from the conditions captured at hitch time.
-- Context only, never the verdict.
local function buildContextLine(r)
    local ctx = r.ctx
    if not ctx then return nil end

    local parts = {}
    parts[#parts + 1] = L[ns.CONTEXT_LABEL[r.ctxKey or "world"] or "CTX_WORLD"]
    if ctx.inCombat then
        parts[#parts + 1] = L.TT_CTX_COMBAT
    end
    if ctx.nameplates and ctx.nameplates >= 5 then
        parts[#parts + 1] = format(L.TT_CTX_ENEMIES, ctx.nameplates)
    end
    if ctx.latencyWorld and ctx.latencyWorld >= 150 then
        parts[#parts + 1] = format(L.TT_CTX_LATENCY, ctx.latencyWorld)
    end

    return format(L.TT_CTX_PREFIX, table.concat(parts, L.LIST_SEP))
end

-- The live readout. The launcher passes its own tooltip and gets no drag or clear hints.
local TT_ERROR_ROWS = 3  -- addons with errors named in the tooltip

function Overlay:FillTooltip(tt, fromLauncher)
    DB:FoldSharedHosts()
    local ttSize = ns.FontSize("GameTooltipText")
    ns.TipLine(tt, ns.AddonIcon(ns.ADDON), ns.FontSize("GameTooltipHeaderText"), versionedTitle())

    -- Severity label (color = severity, matching the button).
    local st = ns.Overlay.currentState or STATE.CALM
    local sc = COLOR[st]
    tt:AddLine(format(L.TT_SEVERITY, ns.Detector:GetSeverityLabel()), sc[1], sc[2], sc[3])

    -- Say plainly that nothing is being measured.
    local isThrottled, throttleCVar = ns.Detector:IsThrottled()
    if isThrottled then
        local tc = COLOR.THROTTLED
        tt:AddLine(L.TT_THROTTLED, tc[1], tc[2], tc[3])
        local capLabel = ns.CapCVarLabel(throttleCVar)
        tt:AddLine(capLabel and format(L.TT_THROTTLED_CVAR, capLabel) or L.TT_THROTTLED_WHY,
            0.6, 0.6, 0.6, true)
    end

    -- A broken addon matters more than any stutter figure, so it comes first.
    local errRows, errTotal = ns.Errors:Collect()
    if errTotal > 0 then
        tt:AddLine(" ")
        tt:AddLine(format(L.TT_ERRORS_HEADER, errTotal), 1, 0.3, 0.3)
        if ns.Overlay:ErrorsFlashing() then tt:AddLine(L.TT_ERRORS_FLASHING, 1, 1, 1, true) end
        local E = ns.Errors
        for i = 1, math.min(TT_ERROR_ROWS, #errRows) do
            local r = errRows[i]
            local count = format(L.TT_ERRORS_COUNT, r.n)
            local icon = E.Icon(r.name)
            if icon then
                ns.TipDoubleLine(tt, icon, ttSize, E.RowTitle(r), count, 0.9, 0.9, 0.9, 1, 0.3, 0.3)
            else
                tt:AddDoubleLine(E.RowTitle(r), count, 0.9, 0.9, 0.9, 1, 0.3, 0.3)
            end
        end
        if #errRows > TT_ERROR_ROWS then
            tt:AddLine(format(L.TT_ERRORS_MORE, #errRows - TT_ERROR_ROWS), 0.6, 0.6, 0.6)
        end
        local anyAddon, anyGame = E.Kinds(errRows, TT_ERROR_ROWS)
        if anyAddon then tt:AddLine(L.TT_ERRORS_HINT, 0.6, 0.6, 0.6, true) end
        if anyGame then tt:AddLine(L.ERRORS_GAME_HINT, 0.6, 0.6, 0.6, true) end
        if rawget(_G, "BugSack") then tt:AddLine(ns.MarkAddon(L.TT_ERRORS_BUGSACK, "BugSack", ttSize), 0.6, 0.6, 0.6, true) end
    end

    tt:AddLine(" ")

    -- Last 5 pulls this session (in-memory only; gone on reload/logout).
    tt:AddLine(L.TT_PULLS_HEADER)
    local pulls = DB:GetRecentPulls()
    if #pulls == 0 then
        tt:AddLine(L.TT_PULLS_NONE, 0.6, 0.6, 0.6)
    else
        for i = 1, #pulls do
            local p = pulls[i]
            local timeAgo = formatTimeAgo(p.endedAt)
            local right
            if p.total == 0 then
                right = L.TT_PULL_CLEAN
            else
                right = format(L.TT_PULL_LINE, p.total, p.gameCount, p.addonCount, p.worstAnyMs)
            end
            local rCol, gCol, bCol = getMsColor(p.worstAnyMs or 0)
            tt:AddDoubleLine(timeAgo, right, 0.9, 0.9, 0.9, rCol, gCol, bCol)
        end
    end
    tt:AddLine(" ")

    tt:AddLine(L.TT_RECENT_HEADER)
    local recent = DB:GetRecentHitches(5)
    local seenCauses = {} -- non-addon causes, drives the actionable tips section
    local shownDefs  = {} -- so each distinct label is explained once, not per line

    if #recent == 0 then
        tt:AddLine(L.TT_RECENT_NONE, 0.6, 0.6, 0.6)
    else
        for i = 1, #recent do
            local r = recent[i]
            local timeAgo = formatTimeAgo(r.t)

            -- WoW glyph marks a game cause; a named addon shows no glyph. Right-side
            -- color is severity.
            local who, icon, rightText
            if r.isAddon then
                who = r.culprit and ns.CulpritLabel(r) or L.UNKNOWN_SOURCE
                icon = r.culprit and ns.AddonIcon(r.culprit)
                if r.culpritMult and r.culpritMult >= 2 then
                    rightText = format(L.TT_RECENT_RIGHT_MULT, r.ms, math.floor(r.culpritMult + 0.5), timeAgo)
                else
                    rightText = format(L.TT_RECENT_RIGHT, r.ms, ns.ContextLabelFor(r), timeAgo)
                end
            else
                who, icon = L[r.causeKey or "HEADLINE_ENGINE"], ns.ICON_GAME
                rightText = format(L.TT_RECENT_RIGHT, r.ms, ns.ContextLabelFor(r), timeAgo)
                if r.causeKey then seenCauses[r.causeKey] = true end
            end

            local rCol, gCol, bCol = getMsColor(r.ms)
            if icon then
                ns.TipDoubleLine(tt, icon, ttSize, who, rightText, 0.9, 0.9, 0.9, rCol, gCol, bCol)
            else
                tt:AddDoubleLine(who, rightText, 0.9, 0.9, 0.9, rCol, gCol, bCol)
            end

            -- Newest hitch: show what was happening at the time.
            if i == 1 then
                local ctxLine = buildContextLine(r)
                if ctxLine then
                    tt:AddLine(ctxLine, 0.6, 0.6, 0.6, true)
                end
            end

            -- Explain every distinct label the player can see, once each, inline.
            local dk = defKeyFor(r)
            if not shownDefs[dk] then
                shownDefs[dk] = true
                tt:AddLine(L[dk], 0.6, 0.6, 0.6, true)
            end
        end
    end

    local top = DB:GetTopSources(5)
    if #top > 0 then
        tt:AddLine(" ")
        tt:AddLine(L.TT_TOP_HEADER)
        for i = 1, #top do
            local e = top[i]
            local timeAgo = formatTimeAgo(e.peakTime or time())
            local rightText = format(L.TT_TOP_RIGHT, e.hitches, e.peakMs, timeAgo)
            local rCol, gCol, bCol = getMsColor(e.peakMs)
            ns.TipDoubleLine(tt, ns.AddonIcon(e.name), ttSize, ns.AddonTitle(e.name), rightText, 0.9, 0.9, 0.9, rCol, gCol, bCol)
        end
    end

    tt:AddLine(" ")
    tt:AddLine(L.TT_HITCH_EXPLAIN, 1, 0.82, 0, true)
    tt:AddLine(L.TT_ACTION_HEADER, 0.9, 0.9, 0.9)
    tt:AddLine(L.TT_ACTION_ADDON, 0.8, 0.8, 0.8, true)

    local addedTips = false
    for causeKey in pairs(seenCauses) do
        local tipKey = causeKey .. "_TIP"
        local tipText = L[tipKey]
        if tipText and tipText ~= tipKey then
            tt:AddLine("- " .. tipText, 0.8, 0.8, 0.8, true)
            addedTips = true
        end
    end

    if not addedTips then
        tt:AddLine(L.TT_ACTION_ENGINE, 0.8, 0.8, 0.8, true)
    end

    tt:AddLine(" ")
    tt:AddLine(L.TT_HINT_EXPORT, 0.5, 0.5, 0.5)
    if not fromLauncher then tt:AddLine(L.TT_HINT_CLEAR, 0.5, 0.5, 0.5) end
    tt:AddLine(L.TT_HINT_MENU, 0.5, 0.5, 0.5)
    if not fromLauncher then
        tt:AddLine(DB.settings.locked and L.TT_HINT_LOCKED or L.TT_HINT_UNLOCKED, 0.5, 0.5, 0.5)
    end
    -- Only when banners are turned down, so quiet is not read as broken.
    if DB.settings.bannerMode ~= "ALL" then
        tt:AddLine(L.TT_HINT_BANNERS_OFF, 0.5, 0.5, 0.5, true)
    end
end

local function showTooltip()
    -- Anchor the tooltip on the side the stack is not growing into.
    local _, alignRight = getGrowthDir()
    if alignRight then
        GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    else
        GameTooltip:SetOwner(frame, "ANCHOR_LEFT")
    end

    Overlay:FillTooltip(GameTooltip)
    GameTooltip:Show()
end

-- Shift Left-Click, the menu entry and the panel button all land here.
function Overlay:ClearHistory()
    DB:ClearHistory()
    if frame and GameTooltip:IsOwned(frame) then
        GameTooltip:Hide()
        showTooltip()
    end
    if self.panelFrame and self.panelFrame.copyBox then self.panelFrame.copyBox:Hide() end
    if self.panelFrame and self.panelFrame:IsShown() and self.panelTab then self:RenderTab(self.panelTab) end
end

-- ---------------------------------------------------------------------------
-- Toast stack: render, push, coalesce, expire
-- ---------------------------------------------------------------------------
-- Compose and color one toast frame from its record.
function Overlay:RenderToast(t)
    local f = t.frame
    local text, r, g, b

    if t.isSummary then
        text = t.text
        local c = t.color or COLOR[STATE.ELEVATED]
        r, g, b = c[1], c[2], c[3]
        -- Darker fill for pull summaries.
        f.bg:SetColorTexture(0.08, 0.08, 0.12, 0.95)
    else
        if t.count > 1 then
            text = format(L.TOAST_MANY, t.name, t.count, t.peakMs)
        else
            text = format(L.TOAST_ONE, t.name, t.peakMs)
        end
        r, g, b = getMsColor(t.peakMs)
        f.bg:SetColorTexture(0.05, 0.05, 0.05, 0.9)
    end

    f.label:ClearAllPoints()
    if t.icon then
        ns.SetIcon(f.icon, t.icon)
        f.icon:Show()
        f.label:SetPoint("LEFT", f.icon, "RIGHT", 5, 0)
    else
        f.icon:Hide()
        f.label:SetPoint("LEFT", f, "LEFT", 8, 0)
    end
    f.label:SetPoint("RIGHT", f, "RIGHT", -8, 0)
    f.label:SetText(text)
    f.label:SetTextColor(r, g, b)

    local w = (f.label:GetStringWidth() or 0) + 16 + (t.icon and TOAST_ICON + 3 or 0)
    local minW = t.isSummary and BAR_WIDTH or 60
    if w < minW then w = minW end
    f:SetSize(w, BAR_HEIGHT)
end

-- Push (or coalesce) a live hitch toast. Repeats of the same `key` bump the
-- existing toast's counter/peak and refresh its timer instead of stacking.
function Overlay:PushToast(key, name, isAddon, ms)
    if not frame then return end
    -- Gated before any work: everything below runs on a hitch frame.
    if DB.settings.bannerMode ~= "ALL" then return end
    ms = ms or 0
    local now = GetTime()

    for i = 1, #toasts do
        local t = toasts[i]
        if not t.isSummary and t.key == key then
            t.count  = t.count + 1
            if ms > t.peakMs then t.peakMs = ms end
            t.expiresAt = now + t.hold
            if i > 1 then -- promote to newest (nearest the button)
                table.remove(toasts, i)
                table.insert(toasts, 1, t)
            end
            self:RenderToast(t)
            self:LayoutToasts()
            return
        end
    end

    local t = acquireToast()
    t.isSummary = false
    t.key       = key
    t.name      = name
    t.isAddon   = isAddon and true or false
    t.icon      = t.isAddon and ns.AddonIcon(key) or ns.ICON_GAME
    t.peakMs    = ms
    t.count     = 1
    t.bornAt    = now
    t.hold      = DB.settings.bannerHoldSec or 10
    t.expiresAt = now + t.hold

    table.insert(toasts, 1, t)
    enforceCap()
    self:RenderToast(t)
    driver:Show()
    self:LayoutToasts()
end

-- Push a pull-summary toast: distinct styling, longer hold, never coalesced.
function Overlay:PushSummaryToast(text, color, holdOverride, icon)
    if not frame then return end
    local now = GetTime()

    local t = acquireToast()
    t.isSummary = true
    t.key       = nil
    t.text      = text
    t.icon      = icon
    t.color     = color
    t.count     = 1
    t.bornAt    = now
    t.hold      = holdOverride or DB.settings.summaryHoldSec or 14
    t.expiresAt = now + t.hold

    table.insert(toasts, 1, t)
    enforceCap()
    self:RenderToast(t)
    driver:Show()
    self:LayoutToasts()
end

-- Driver tick: fade toasts in/out and reap expired ones. Runs only while the
-- stack is non-empty (the driver hides itself when it empties).
function Overlay:UpdateToasts()
    local now = GetTime()
    local changed = false

    for i = #toasts, 1, -1 do
        local t = toasts[i]
        local f = t.frame
        if now >= t.expiresAt then
            local fadeAge = now - t.expiresAt
            if fadeAge >= TOAST_FADE then
                releaseToast(t)
                table.remove(toasts, i)
                changed = true
            else
                f:SetAlpha(1 - fadeAge / TOAST_FADE)
            end
        else
            local age = now - t.bornAt
            if age < TOAST_FADE_IN then
                f:SetAlpha(age / TOAST_FADE_IN)
            else
                f:SetAlpha(1)
            end
        end
    end

    if changed then self:LayoutToasts() end
    if #toasts == 0 then driver:Hide() end
end

driver:SetScript("OnUpdate", function() Overlay:UpdateToasts() end)

function Overlay:ClearToasts()
    for i = #toasts, 1, -1 do
        releaseToast(toasts[i])
        toasts[i] = nil
    end
    driver:Hide()
end

-- ---------------------------------------------------------------------------
-- The button tint. Banners are the toast stack.
-- ---------------------------------------------------------------------------
function Overlay:Refresh(state)
    if not frame then return end
    self.currentState = state or STATE.CALM

    -- A suspended detector outranks severity: the last state went stale when
    -- measuring stopped.
    local c = self.throttled and COLOR.THROTTLED or COLOR[self.currentState]
    if self.hasErrors then
        c = self.flashGreen and COLOR[STATE.CALM] or COLOR[STATE.CRITICAL]
    end
    bg:SetVertexColor(c[1], c[2], c[3], 1.0)

    if self.hasErrors then
        if pulse:IsPlaying() then pulse:Stop() end
    elseif self.currentState == STATE.CRITICAL and not self.throttled then
        if not pulse:IsPlaying() then pulse:Play() end
    elseif pulse:IsPlaying() then
        pulse:Stop()
    end
end

-- Lua errors outrank every other state: the button flashes red and green while
-- any error is neither seen nor ignored, unless the player turned it off.
-- DESIGN-NOTES: Errors, Quiet errors.
local ERROR_CHECK_SEC = 1
local ERROR_FLASH_SEC = 0.5
local ERROR_TOAST_SEC = 20

function Overlay:ErrorsFlashing()
    return DB.settings.errorFlash ~= false and ns.Errors:Fresh() > 0
end

-- Once per run of new errors, naming the worst addon. Shown in every banner mode.
function Overlay:PushErrorToast()
    local _, top = ns.Errors:Fresh()
    if top and top.name == ns.Errors.GAME then
        self:PushSummaryToast(L.TOAST_LUA_ERROR_GAME, COLOR[STATE.CRITICAL], ERROR_TOAST_SEC, ns.ICON_GAME)
    elseif top and top.name ~= ns.Errors.UNKNOWN then
        self:PushSummaryToast(format(L.TOAST_LUA_ERROR, ns.AddonTitle(top.name)), COLOR[STATE.CRITICAL],
            ERROR_TOAST_SEC, ns.AddonIcon(top.name))
    else
        self:PushSummaryToast(L.TOAST_LUA_ERROR_UNKNOWN, COLOR[STATE.CRITICAL], ERROR_TOAST_SEC, ns.ICON_FALLBACK)
    end
end

function Overlay:UpdateErrorFlash(elapsed)
    self.errCheckIn = (self.errCheckIn or 0) - elapsed
    if self.errCheckIn <= 0 then
        self.errCheckIn = ERROR_CHECK_SEC
        local fresh = ns.Errors:Fresh() > 0
        local newRun = fresh and not self.freshErrors
        self.freshErrors = fresh
        local flash = self:ErrorsFlashing()
        local changed = flash ~= (self.hasErrors or false)
        self.hasErrors = flash
        if newRun then self:PushErrorToast() end
        if changed then
            self.flashGreen, self.flashIn = false, ERROR_FLASH_SEC
            self:Refresh(self.currentState)
            return
        end
    end
    if not self.hasErrors then return end
    self.flashIn = (self.flashIn or ERROR_FLASH_SEC) - elapsed
    if self.flashIn <= 0 then
        self.flashIn = ERROR_FLASH_SEC
        self.flashGreen = not self.flashGreen
        self:Refresh(self.currentState)
    end
end

-- After a menu change: the button and tooltip follow at once, not a second later.
function Overlay:RecheckErrors()
    self.errCheckIn = 0
    self:UpdateErrorFlash(0)
    if frame and GameTooltip:IsOwned(frame) then
        GameTooltip:Hide()
        showTooltip()
    end
end

-- The open tab redraws when a stutter, error or blocked action arrives. Share
-- Report is left alone so a selection being copied is not lost.
local PANEL_REFRESH_SEC = 1

function Overlay:TickPanel(elapsed)
    local f = self.panelFrame
    if not (f and f:IsShown()) or self.panelTab == "report" then return end
    self.panelIn = (self.panelIn or 0) - elapsed
    if self.panelIn > 0 then return end
    self.panelIn = PANEL_REFRESH_SEC
    local _, errTotal = ns.Errors:Collect()
    local sig = format("%d/%d/%d", DB.data.totals.all or 0, errTotal, #ns.Errors:Blocked())
    if sig ~= self.panelSig then
        self.panelSig = sig
        self:RenderTab(self.panelTab)
    end
end

-- Enter/leave the "monitoring suspended, the client is running to a frame cap"
-- presentation. `cvar` is the console variable that corroborated it, or nil when
-- only the frame shape identified the regime.
function Overlay:SetThrottled(on, cvar)
    on = on and true or false
    if self.throttled == on and self.throttleCVar == cvar then return end
    self.throttled    = on
    self.throttleCVar = cvar
    if not frame then return end
    -- Live banners describe measurements we are no longer taking.
    if on then self:ClearToasts() end
    self:Refresh(self.currentState)
    if GameTooltip:IsOwned(frame) then
        GameTooltip:Hide()
        showTooltip()
    end
end

-- ---------------------------------------------------------------------------
-- Post-pull summary: pushed automatically when leaving combat. Also feeds the
-- in-memory "last 5 pulls" ring shown in the tooltip.
-- ---------------------------------------------------------------------------
function Overlay:ShowPullSummary(sinceTime)
    local sum = DB:EndPull()
    if not frame or not sum then return end
    local duration = time() - (sinceTime or time())

    -- Ignore trivial taps that produced nothing (dummy hits, instant procs).
    if duration < MIN_PULL_SEC and sum.total == 0 then return end

    local gameCount = sum.total - sum.addonCount

    -- Record into the session-only ring (never saved) for the tooltip.
    DB:RecordPull({
        endedAt    = time(),
        total      = sum.total,
        addonCount = sum.addonCount,
        gameCount  = gameCount,
        worstAnyMs = sum.worstAnyMs,
        worstTitle = sum.worstTitle,
        worstMs    = sum.worstMs,
    })

    local text, icon
    if sum.total == 0 then
        text, icon = L.SUMMARY_PULL_CLEAN, ns.AddonIcon(ns.ADDON)
    elseif sum.worstTitle then
        text = format(L.SUMMARY_PULL_WORST, sum.total, ns.AddonTitle(sum.worstCulprit, sum.worstTitle), sum.worstMs, gameCount)
        icon = ns.AddonIcon(sum.worstCulprit)
    else
        text, icon = format(L.SUMMARY_PULL, sum.total, sum.addonCount, gameCount), ns.ICON_GAME
    end

    -- Colored by the worst frame of any cause, so a game-only pull is not calm.
    local c
    if sum.total == 0 then
        c = COLOR[STATE.CALM]
    elseif sum.worstAnyMs >= DB.settings.criticalFrameMs then
        c = COLOR[STATE.CRITICAL]
    else
        c = COLOR[STATE.ELEVATED]
    end

    -- Gated here, not in PushSummaryToast, so the pull is still recorded for the
    -- tooltip.
    if DB.settings.bannerMode == "OFF" then return end

    self:PushSummaryToast(text, c, nil, icon)
end

-- ---------------------------------------------------------------------------
-- Shareable diagnostic report. See DESIGN-NOTES.md: Report.
-- ---------------------------------------------------------------------------
local floor = math.floor

-- A detail block needs a pattern (two hitches) or one critical frame.
local function isNotable(agg)
    if (agg.hitches or 0) >= 2 then return true end
    if (agg.peakMs or 0) >= DB.settings.criticalFrameMs then return true end
    return false
end

-- "Dungeon / M+ x4, City x1", biggest bucket first.
local function contextSummary(agg)
    local parts = {}
    for key, n in pairs(agg.ctx or {}) do
        parts[#parts + 1] = { key = key, n = n }
    end
    if #parts == 0 then return nil end
    table.sort(parts, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.key < b.key
    end)

    local out = {}
    for i = 1, #parts do
        out[#out + 1] = format(L.EXPORT_D_CTX,
            L[ns.CONTEXT_LABEL[parts[i].key] or "CTX_WORLD"], parts[i].n)
    end
    return table.concat(out, L.LIST_SEP)
end

-- Turn a stored signature key back into a readable phrase. The key is built in
-- the Detector as "<ctxKey>/<combat|calm>/<ALLOC_*>", and the allocation part is
-- already a locale key.
local function signatureText(sigKey)
    -- Optional trailing event segment: older signatures have none.
    local ctxKey, combat, alloc, event =
        string.match(sigKey, "^([^/]+)/([^/]+)/([^/]+)/?(.*)$")
    if not ctxKey then return nil end

    local parts = {
        L[ns.CONTEXT_LABEL[ctxKey] or "CTX_WORLD"],
        (combat == "combat") and L.EXPORT_SIG_COMBAT or L.EXPORT_SIG_CALM,
        L[alloc],
    }
    if event and event ~= "" and event ~= "-" then
        parts[#parts + 1] = format(L.EXPORT_SIG_EVENT, event)
    end
    return table.concat(parts, L.LIST_SEP)
end

-- "CHAT_MSG_ADDON x37, GROUP_ROSTER_UPDATE" from a stored event summary.
local function eventListText(ev)
    if not ev or not ev.list or #ev.list == 0 then return nil end
    local out = {}
    for i = 1, #ev.list do
        out[#out + 1] = format(L.EXPORT_D_EV_ITEM, ev.list[i].name, ev.list[i].n)
    end
    return table.concat(out, L.LIST_SEP)
end

-- Report sections call add(text, kind, icon). Names are plain text: the panel
-- draws the icon as a texture beside the line, the shared report has none.
local function nameOf(folder, title) return ns.AddonTitle(folder, title) end
local iconOf = ns.AddonIcon

-- "Details x8, ElvUI Libraries x2", most first: a count map as text.
local function countsText(map, label)
    local list = {}
    for k, n in pairs(map or {}) do list[#list + 1] = { k = k, n = n } end
    if #list == 0 then return nil end
    table.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.k < b.k end)
    local parts = {}
    for i = 1, #list do parts[i] = format(L.ACE_COUNT, label and label(list[i].k) or list[i].k, list[i].n) end
    return table.concat(parts, L.LIST_SEP)
end

-- One recorded listener entry as text: titles, then any listener with no folder.
local function aceWhoText(entry)
    local names = {}
    for i = 1, #entry.who do names[i] = nameOf(entry.who[i]) end
    if entry.unnamed then names[#names + 1] = format(L.ACE_UNNAMED, entry.unnamed) end
    return table.concat(names, L.LIST_SEP)
end

-- "Details, GLogger, +3": the loaded Ace3 addons, any of which the game may
-- have charged to the shared host.
local ACE_LIST_MAX = 8
local function aceAddonsText()
    local list, names = ns.AceAddonsOtherThan(nil), {}
    for i = 1, math.min(#list, ACE_LIST_MAX) do names[i] = nameOf(list[i]) end
    if #names == 0 then return nil end
    local text = table.concat(names, L.LIST_SEP)
    if #list > ACE_LIST_MAX then text = text .. L.LIST_SEP .. format(L.ACE_MORE, #list - ACE_LIST_MAX) end
    return text
end

-- Hitches per version, the installed one marked even at zero, and the remainder
-- not in the list. Nil while every hitch is counted on the installed version.
local function versionCounts(agg, liveVer)
    local list = agg.byVer
    if not list or #list == 0 then return nil end
    local parts, sum, sawLive = {}, 0, false
    for i = 1, #list do sum = sum + list[i].n end
    local other = (agg.hitches or 0) - sum
    if other < 0 then other = 0 end
    if #list == 1 and other == 0 and (not liveVer or list[1].v == liveVer) then return nil end
    for i = 1, #list do
        local e = list[i]
        if e.v == liveVer then
            sawLive = true
            parts[#parts + 1] = format(L.EXPORT_D_VER_ENTRY_LIVE, e.v, e.n)
        else
            parts[#parts + 1] = format(L.EXPORT_D_VER_ENTRY, e.v, e.n)
        end
    end
    if liveVer and not sawLive then parts[#parts + 1] = format(L.EXPORT_D_VER_ENTRY_LIVE, liveVer, 0) end
    return table.concat(parts, L.LIST_SEP), other
end

-- The evidence block for one source. Each line shows only when measured.
local function appendDetail(add, name, agg)
    -- The library caveat comes first: it qualifies every line below.
    if ns.IsLibraryPackage(name) then
        local host, hostFolder = ns.LibraryHostOf(name)
        if host then
            add(format(L.EXPORT_D_LIBRARY_HOST, nameOf(hostFolder, host)), nil, iconOf(hostFolder))
        else
            add(L.EXPORT_D_LIBRARY)
        end
    end
    -- The unknown-addon group: what is known, never a name for the cause.
    if name == ns.SHARED_KEY then
        local aceList = aceAddonsText()
        if aceList then add(format(L.EXPORT_D_ACE_HOST, aceList)) end
        local clicked = countsText(agg.clicked)
        if clicked then add(format(L.EXPORT_D_CLICKED, clicked)) end
    end
    local byClick = countsText(agg.byClick)
    if byClick then add(format(L.EXPORT_D_BY_CLICK, byClick)) end
    local listeners = countsText(agg.aceWho, nameOf)
    if listeners then add(format(L.EXPORT_D_ACE_LISTENERS, listeners)) end

    local sigKey, sigN = DB:GetDominantSignature(agg)
    local sigCoversAll = false

    if sigKey then
        local text = signatureText(sigKey)
        if text then
            if sigN >= (agg.hitches or 0) then
                sigCoversAll = true
                add(format(L.EXPORT_D_SIG_ALL, text))
            else
                add(format(L.EXPORT_D_SIG, sigN, agg.hitches, text))
            end
        end
    end

    -- No Where line when the signature already names the context of every hitch.
    if not sigCoversAll then
        local where = contextSummary(agg)
        if where then add(format(L.EXPORT_D_WHERE, where)) end
    end

    -- The share can exceed 100% (two clocks). Above 105% say "the whole frame".
    -- See DESIGN-NOTES.md: Report.
    if agg.peakShare and agg.peakShare > 0 then
        if agg.peakShare > 1.05 then
            add(L.EXPORT_D_SHARE_ALL)
        else
            add(format(L.EXPORT_D_SHARE, floor(agg.peakShare * 100 + 0.5)))
        end
    end

    if agg.peakMult and agg.peakMult >= 2 then
        add(format(L.EXPORT_D_MULT, floor(agg.peakMult + 0.5)))
    end

    if agg.peakAllocAt and agg.peakAllocAt > 0 then
        local sizeText = ns.FormatKB(agg.peakAllocAt)
        if sizeText then add(format(L.EXPORT_D_ALLOC, sizeText)) end
    end

    -- What the game was dispatching, under the cost evidence.
    local peakEv = agg.peakEv
    if peakEv then
        local evText = eventListText(peakEv)
        if evText then
            add(format(L.EXPORT_D_EV_PEAK, evText))
        elseif (peakEv.total or 0) == 0 and (peakEv.over or 0) == 0 then
            -- Nothing fired, which rules out an event handler and points at an
            -- OnUpdate or a timer. A nil peakEv means capture failed and is not
            -- the same claim, so it stays silent.
            add(L.EXPORT_D_EV_NONE)
        end
        if (peakEv.over or 0) > 0 then
            add(format(L.EXPORT_D_EV_BURST, peakEv.over))
        end
    end

    -- Skipped when the signature already names this event as the trigger.
    local evName, evN = DB:GetDominantEvent(agg)
    if evName and not (sigKey and sigKey:find(evName, 1, true)) then
        add(format(L.EXPORT_D_EV_COMMON, evN, agg.hitches, evName))
    end

    local prefix, prefixN = DB:GetDominantPrefix(agg)
    if prefix then
        add(format(L.EXPORT_D_EV_PREFIX, prefix, prefixN))
    end

    local period = DB:GetPeriod(agg)
    if period then
        add(format(L.EXPORT_D_PERIOD, floor(period + 0.5)))
    end

    local over = agg.peakOver
    if over and (over[2] or 0) > 0 then
        add(format(L.EXPORT_D_OVER, over[2] or 0, over[3] or 0))
        -- Explain the gap when the client's count dwarfs ours, otherwise "47
        -- frames over 100 ms" beside "peak 95 ms" reads as a contradiction.
        if over[2] > ((agg.hitches or 0) * 2) then
            add(L.EXPORT_D_OVER_NOTE)
        end
    end

    local coName, coN = DB:GetTopCoOccurrence(agg)
    if coName then
        add(format(L.EXPORT_D_CO, nameOf(coName), coN), nil, iconOf(coName))
    end

    -- Version drift: hitches may predate an update.
    local liveVer = ns.AddonVersion(name)
    local verText, verOther = versionCounts(agg, liveVer)
    if verText then
        add(format(L.EXPORT_D_VER_COUNTS, verText))
        if verOther > 0 then add(format(L.EXPORT_D_VER_OTHER, verOther)) end
    elseif agg.firstVer and agg.lastVer and agg.firstVer ~= agg.lastVer then
        add(format(L.EXPORT_D_VER_SPAN, agg.firstVer, agg.lastVer))
    elseif liveVer and agg.lastVer and liveVer ~= agg.lastVer then
        add(format(L.EXPORT_D_VER_NOW, agg.lastVer, liveVer))
    end

    local mem = DB:GetMemory(name)
    if mem and mem.kb then
        local memText  = ns.FormatKB(mem.kb)
        -- Growth under 512 KB is left out.
        local growText = (mem.delta and mem.delta > 512) and ns.FormatKB(mem.delta) or nil
        if memText and growText then
            add(format(L.EXPORT_D_MEM_GROW, memText, growText))
        elseif memText then
            add(format(L.EXPORT_D_MEM, memText))
        end
    end
end

-- ---------------------------------------------------------------------------
-- System lines. Every read is probed: a missing API or console variable drops
-- its line, never errors. CPU, RAM and driver have no API; EXPORT_GXLOG points
-- the reader at the client's own gx.log for those.
-- ---------------------------------------------------------------------------
local function sysCVar(name)
    if not (C_CVar and C_CVar.GetCVarInfo) then return nil end
    local ok, value = pcall(C_CVar.GetCVarInfo, name)
    if not ok then return nil end
    return value
end

local function sysNum(name)
    return tonumber(sysCVar(name))
end

-- Adapter names carry a " [n]" index suffix; one card can be listed twice.
local function sysGPU()
    local get = C_VideoOptions and C_VideoOptions.GetGxAdapterInfo
    if not get then return nil end
    local ok, list = pcall(get)
    if not ok or type(list) ~= "table" then return nil end
    local out, seen = {}, {}
    for i = 1, #list do
        local a = list[i]
        local name = type(a) == "table" and a.name
        if type(name) == "string" then
            name = name:gsub("%s*%[%d+%]%s*$", "")
            if name ~= "" and not seen[name] then
                seen[name] = true
                out[#out + 1] = a.isLowPower and format(L.EXPORT_SYS_INTEGRATED, name) or name
            end
        end
    end
    if #out == 0 then return nil end
    return table.concat(out, L.LIST_SEP)
end

-- A cap counts only when its value is set and its checkbox, where the client
-- has one, is not off.
local function sysCap(useName, valueName)
    local n = sysNum(valueName)
    if not n or n <= 0 then return nil end
    if sysNum(useName) == 0 then return nil end
    return floor(n + 0.5)
end

local NET_MIN_HITCHES = 5   -- latency is not judged on fewer checked hitches

local function appendSystem(add)
    local gpu = sysGPU()
    if gpu then add(format(L.EXPORT_SYS_GPU, gpu)) end

    local okSize, w, h = pcall(GetPhysicalScreenSize)
    w, h = okSize and tonumber(w), okSize and tonumber(h)
    if w and h and w > 0 and h > 0 then
        local scale = sysNum("renderScale")
        if scale and scale > 0 then
            add(format(L.EXPORT_SYS_DISPLAY, w, h, floor(scale * 100 + 0.5)))
        else
            add(format(L.EXPORT_SYS_DISPLAY_NOSCALE, w, h))
        end
    end
    -- GetMonitorCount includes the menu's "Primary" entry, so monitors are one
    -- fewer. DESIGN-NOTES.md: Display facts.
    local maximize = sysNum("gxMaximize")
    if maximize == 0 or maximize == 1 then
        local mode = maximize == 1 and L.DISPLAY_FULLSCREEN or L.DISPLAY_WINDOWED
        local res = sysCVar("gxFullscreenResolution")
        res = type(res) == "string" and res:match("^%d+x%d+$")
        add(res and format(L.EXPORT_SYS_MODE_ON, mode, res) or format(L.EXPORT_SYS_MODE, mode))
    end
    local okCount, count = pcall(GetMonitorCount)
    count = okCount and tonumber(count)
    if count and count >= 2 then
        add(format(L.EXPORT_SYS_MONITORS, count - 1))
        if count >= 3 then add(L.SYS_MONITORS_NOTE, "note") end
    end
    add(L.SYS_DRIVER_NOTE, "note")

    -- The setting says only "auto" for most players; the running API says what that meant.
    local api = sysCVar("gxApi")
    local set = type(api) == "string" and api ~= "" and api:lower() ~= "auto" and api or nil
    local running = ns.GraphicsInfo.CurrentAPI()
    if running and not set then
        add(format(L.EXPORT_SYS_API_AUTO, ns.GraphicsInfo.APIName(running)))
    elseif running and set:upper() ~= running:upper() then
        add(format(L.EXPORT_SYS_API_PENDING, ns.GraphicsInfo.APIName(running), ns.GraphicsInfo.APIName(set)))
    elseif running or set then
        add(format(L.EXPORT_SYS_API, ns.GraphicsInfo.APIName(running or set)))
    end

    local okNet, _, _, home, world = pcall(GetNetStats)
    home, world = okNet and tonumber(home), okNet and tonumber(world)
    if home and world and (home > 0 or world > 0) then
        add(format(L.EXPORT_SYS_LATENCY, floor(home + 0.5), floor(world + 0.5)))
    end

    local limits = {}
    local fg = sysCap("useMaxFPS", "maxFPS")
    if fg then limits[#limits + 1] = format(L.EXPORT_SYS_LIMIT, L.CVAR_MAX_FPS, fg) end
    local bk = sysCap("useMaxFPSBk", "maxFPSBk")
    if bk then limits[#limits + 1] = format(L.EXPORT_SYS_LIMIT, L.CVAR_MAX_FPS_BK, bk) end
    local target = sysNum("useTargetFPS") == 1 and sysCap("useTargetFPS", "targetFPS")
    if target then limits[#limits + 1] = format(L.EXPORT_SYS_LIMIT, L.CVAR_TARGET_FPS, target) end
    if sysNum("vsync") == 1 then limits[#limits + 1] = L.CVAR_VSYNC end
    if #limits > 0 then
        add(format(L.EXPORT_SYS_LIMITS, table.concat(limits, L.LIST_SEP)))
    else
        add(L.EXPORT_SYS_LIMITS_NONE)
    end

    if IsMacClient then
        local okMac, mac = pcall(IsMacClient)
        if okMac and mac then add(L.EXPORT_SYS_MAC) end
    end
end

-- Every graphics setting, named and worded as the game's menu shows it. The
-- ones the Overview suggests lowering are marked, so the two tabs agree.
local function appendGraphics(add)
    local rows = ns.GraphicsInfo and ns.GraphicsInfo.Lines() or {}
    if #rows == 0 then return end
    local marked = {}
    local sug = ns.Advisor:Suggestions()
    for i = 1, #sug do marked[sug[i].base] = true end
    add(L.EXPORT_GFX_HEADER, true)
    for i = 1, #rows do
        local r = rows[i]
        local line = r.raidValue and format(L.EXPORT_GFX_LINE_RAID, r.label, r.value, r.raidValue)
            or format(L.EXPORT_GFX_LINE, r.label, r.value)
        if marked[r.cvar] then add(format(L.EXPORT_GFX_MARK, line), "mark") else add(line) end
    end
end

-- ---------------------------------------------------------------------------
-- Report sections. add(text, kind, icon): kind true or "head" is a heading,
-- "note" is panel only, "alert", "dim" and "mark" only colour the panel line.
-- ---------------------------------------------------------------------------
local function sectionClient(add)
    add(versionedTitle(), true)

    -- Name the game with the version. FLAVOR_KEY is nil on an unknown project.
    local clientVer, clientBuild, buildDate, interface = GetBuildInfo()
    if ns.FLAVOR_KEY then
        add(format(L.EXPORT_CLIENT_FLAVOR, L[ns.FLAVOR_KEY],
            tostring(clientVer), tostring(clientBuild)))
    else
        add(format(L.EXPORT_CLIENT, tostring(clientVer), tostring(clientBuild)))
    end

    -- What a developer needs to reproduce it: exact build, interface number,
    -- client language and region.
    local okR, region = pcall(function() return GetCurrentRegionName and GetCurrentRegionName() end)
    add(format(L.EXPORT_CLIENT_MORE, tostring(buildDate or "?"), tostring(interface or "?"),
        tostring(GetLocale()), tostring((okR and type(region) == "string" and region ~= "" and region) or "?")))

    -- When, with the UTC offset, so a report lines up with "it froze at 9:37".
    local now = time()
    local lt, ut = date("*t", now), date("!*t", now)
    ut.isdst = lt.isdst
    local offMin = floor((time(lt) - time(ut)) / 60 + 0.5)
    local sign = offMin < 0 and "-" or "+"
    offMin = math.abs(offMin)
    add(format(L.EXPORT_CREATED, date("%Y-%m-%d %H:%M:%S", now),
        format("%s%02d:%02d", sign, floor(offMin / 60), offMin % 60)))
end


-- Conditions that colour every figure: frame caps, lag, combat logging.
local function sectionConditions(add)
    -- A cap setting this machine's normal: the one low-FPS cause no
    -- graphics setting in the advice can touch.
    local capCVar, capFPS = ns.Detector:GetBaselineCap()
    if capCVar then
        add(format(L.EXPORT_BASELINE_CAP, capFPS, ns.CapCVarLabel(capCVar)))
    end

    -- Named only when most hitches carry it, so latency never becomes the
    -- default excuse. See DESIGN-NOTES.md: Network and combat logging.
    local t = DB.data.totals
    local latChecked, latHigh = t.latChecked or 0, t.latHigh or 0
    if latChecked >= NET_MIN_HITCHES and latHigh * 2 > latChecked and (t.latN or 0) > 0 then
        add(format(L.EXPORT_LATENCY_HIGH, floor(t.latSum / t.latN + 0.5), latHigh, latChecked))
    end
    if (t.logOn or 0) > 0 then
        local key = sysNum("advancedCombatLogging") == 1 and "EXPORT_COMBATLOG_ADV" or "EXPORT_COMBATLOG"
        add(format(L[key], t.logOn, t.logChecked or t.logOn))
    end
end

-- All figures come from the lifetime tallies, so they share one window.
local function sectionTotals(add, sum)
    add(L.EXPORT_TOTALS_HEADER, true)
    if sum.total == 0 then
        add(L.EXPORT_TLDR_CLEAN)
        return
    end
    add(format(L.EXPORT_TLDR, sum.total, sum.addonCount, sum.gameCount))
    -- Settings changes stay counted but come out of the rate.
    local gfx = DB.data.totals.causes.HEADLINE_GFX_CHANGE or 0
    if gfx > 0 then add(format(L.EXPORT_GFX_LEFT_OUT, gfx)) end
    if sum.worstTitle then
        if sum.worstMult and sum.worstMult >= 2 then
            add(format(L.EXPORT_WORST, nameOf(sum.worstName, sum.worstTitle), sum.worstMs, floor(sum.worstMult + 0.5)),
                nil, iconOf(sum.worstName))
        else
            add(format(L.EXPORT_WORST_NOMULT, nameOf(sum.worstName, sum.worstTitle), sum.worstMs), nil, iconOf(sum.worstName))
        end
    end

    -- Monitored time: the denominator for the hitch count.
    local monitored = DB.data.totals.monitoredSec
    if monitored and monitored >= 60 then
        local durText = ns.FormatDuration(monitored)
        if durText then
            add(format(L.EXPORT_SPAN, durText, math.max(0, sum.total - gfx) / (monitored / 60)))
        end
    end

    -- Time left out of that denominator.
    local throttledSec = DB.data.totals.throttledSec
    if throttledSec and throttledSec >= 60 then
        local durText = ns.FormatDuration(throttledSec)
        if durText then add(format(L.EXPORT_THROTTLED, durText)) end
    end

end

-- Constant cost: a few ms every frame never trips the hitch threshold but
-- still eats the budget.
local function sectionChronic(add)
    local _, chronicSum = ns.Detector:GetChronicCost(1)
    if not (chronicSum and chronicSum > 0) then return end
    add("")
    add(L.EXPORT_CHRONIC_HEADER, true)
    add(format(L.EXPORT_CHRONIC_TOTAL, chronicSum))
    if #ns.AceAddonsOtherThan() > 0 then add(L.COST_ACE_NOTE) end
end

-- Every loaded addon, one row each: what it costs, plus the version and
-- interface number a developer asks for first. The report lists them all.
local COST_COLS = {
    { key = "name",      label = "COST_COL_ADDON", flex = true, icon = true },
    { key = "frame",     label = "COST_COL_FRAME",     w = 90, align = "RIGHT", desc = true },
    { key = "combat",    label = "COST_COL_COMBAT",    w = 90, align = "RIGHT", desc = true },
    { key = "stutters",  label = "COST_COL_STUTTERS",  w = 70, align = "RIGHT", desc = true },
    { key = "worst",     label = "COST_COL_WORST",     w = 70, align = "RIGHT", desc = true },
    { key = "memory",    label = "COST_COL_MEMORY",    w = 80, align = "RIGHT", desc = true },
    { key = "version",   label = "COST_COL_VERSION",   w = 120 },
    { key = "interface", label = "COST_COL_INTERFACE", w = 70, align = "RIGHT", desc = true },
}

local function msText(v) return v and format(L.COST_MS, format("%.2f", v)) or "-" end

local function interfaceOf(name)
    local get = C_AddOns.GetAddOnInterfaceVersion
    if not get then return nil end
    local ok, v = pcall(get, name)
    if ok and type(v) == "number" and v > 0 then return v end
    return nil
end

-- Out of date: built for an older interface number than this client runs.
local function clientInterface()
    local toc = select(4, GetBuildInfo())
    return type(toc) == "number" and toc or nil
end

-- Logged stutters naming each folder as an Ace3 listener, once per stutter.
-- A fact for the report, not blame. DESIGN-NOTES.md: Report.
local function namedInStutters()
    local count = {}
    for _, r in ipairs(DB.data.log or {}) do
        local seen = {}
        for j = 1, #(r.ace or {}) do
            for _, who in ipairs(r.ace[j].who or {}) do
                if not seen[who] then seen[who] = true; count[who] = (count[who] or 0) + 1 end
            end
        end
    end
    return count
end

-- Addons with Lua errors or blocked actions this session, by folder.
local function troubledAddons()
    local set = {}
    local errRows = ns.Errors:Collect()
    for i = 1, #errRows do set[errRows[i].name] = true end
    local blocked = ns.Errors:Blocked()
    for i = 1, #blocked do set[blocked[i].name] = true end
    return set
end

local function costRows()
    local rows, anyOld = {}, false
    local metric = ns.METRIC.SessionAverageTime
    local toc = clientInterface()
    local troubled = troubledAddons()
    local named = namedInStutters()
    for i = 1, C_AddOns.GetNumAddOns() do
        local name = C_AddOns.GetAddOnInfo(i)
        if name and C_AddOns.IsAddOnLoaded(i) then
            local frame = C_AddOnProfiler.GetAddOnMetric(name, metric)
            if type(frame) ~= "number" or frame <= 0 then frame = nil end
            local combat = ns.Detector:GetCombatCost(name)
            local agg = DB.data.aggregates[name]
            local stutters = agg and (agg.hitches or 0) > 0 and agg.hitches or nil
            local worst = stutters and ns.AggWorst(agg) or nil
            if worst then worst = floor(worst + 0.5) end
            local m = DB:GetMemory(name)
            local kb = m and m.kb
            local version, iface = ns.AddonVersion(name), interfaceOf(name)
            local title = nameOf(name)
            local plain = title
            local old = (iface and toc and iface < toc) and true or false
            anyOld = anyOld or old
            rows[#rows + 1] = {
                icon = iconOf(name),
                alert = old,
                named = named[name],
                concern = old or stutters ~= nil or troubled[name] == true or named[name] ~= nil,
                sort = { name = title:lower(), frame = frame, combat = combat, stutters = stutters or 0, worst = worst,
                    memory = kb, version = version and version:lower(), interface = iface },
                tie = title:lower(),
                -- The report names the folder too: two addons can share a title.
                report = (plain ~= name) and format(L.COST_NAME_FULL, title, name) or title,
                cells = {
                    name = title, frame = msText(frame), combat = msText(combat),
                    stutters = tostring(stutters or 0), worst = worst and format(L.COST_MS, worst) or "-",
                    memory = ns.FormatKB(kb) or "-", version = version or "-", interface = iface and tostring(iface) or "-",
                },
            }
        end
    end
    -- Stutters the game charged to a shared-library host: one row, no addon named.
    local g = DB.data.aggregates[ns.SHARED_KEY]
    if g and (g.hitches or 0) > 0 then
        local title, worst = nameOf(ns.SHARED_KEY), floor(ns.AggWorst(g) + 0.5)
        rows[#rows + 1] = {
            icon = iconOf(ns.SHARED_KEY),
            concern = true,
            sort ={ name = title:lower(), stutters = g.hitches, worst = worst },
            tie = title:lower(),
            report = title,
            cells = { name = title, frame = "-", combat = "-", stutters = tostring(g.hitches),
                worst = format(L.COST_MS, worst), memory = "-", version = "-", interface = "-" },
        }
    end
    return rows, anyOld
end

-- Missing values sort last either way; ties fall back to each row's `tie`.
local function sortRows(rows, sort)
    local key, desc = sort.key, sort.desc
    table.sort(rows, function(a, b)
        local x, y = a.sort[key], b.sort[key]
        if x ~= y then
            if x == nil then return false end
            if y == nil then return true end
            if desc then return x > y end
            return x < y
        end
        return a.tie < b.tie
    end)
    return rows
end

local function sectionCost(add)
    local rows, anyOld = costRows()
    if #rows == 0 then return false end
    add(format(L.EXPORT_ADDONS_HEADER, #rows), true)
    add(L.ADDONS_LIST_EXPLAIN, "note")
    add(L.COST_EXPLAIN, "note")
    -- Ace3 work is often billed to nobody. DESIGN-NOTES.md: Shared Ace frames.
    if #ns.AceAddonsOtherThan() > 0 then add(L.COST_ACE_NOTE) end
    if anyOld then add(L.COST_OUTDATED_NOTE, "note") end
    if sysCVar("checkAddonVersion") == "0" then add(L.EXPORT_OUTDATED_ON) end
    sortRows(rows, { key = "frame", desc = true })
    local concern, anyNamed = {}, false
    for i = 1, #rows do
        local c = rows[i].cells
        local line = format(L.COST_LINE, rows[i].report, c.frame, c.combat, c.stutters, c.worst, c.memory, c.version, c.interface)
        if rows[i].alert then line = line .. L.LIST_SEP .. L.COST_OUTDATED_TAG end
        if rows[i].named then
            line = line .. L.LIST_SEP .. format(L.COST_NAMED_TAG, rows[i].named)
            anyNamed = true
        end
        rows[i].line = line
        if rows[i].concern then concern[#concern + 1] = rows[i] end
    end
    -- The Share Report lists only addons that need attention, whatever the box says.
    local report = { format(L.EXPORT_ATTN_ONLY, #concern, #rows - #concern) }
    if anyNamed then report[#report + 1] = L.EXPORT_ATTN_NAMED end
    for i = 1, #concern do report[#report + 1] = concern[i].line end
    local only = DB.settings.onlyConcern ~= false
    local shown = only and concern or rows
    add({ checked = only, label = format(L.ATTN_TOGGLE, #shown, #rows), chip = anyOld and L.ATTN_CHIP or nil,
        onClick = function() Overlay:SetOnlyConcern(not only) end }, "toggle")
    -- The panel opens on the most stutters; the report stays heaviest every-frame cost first.
    add({ id = "cost", cols = COST_COLS, rows = shown, sort = { key = "stutters", desc = true }, report = report,
        copyHead = only and { report[1] } or nil }, "table")
    if #shown == 0 then
        add(L.ATTN_NONE, "note")
    elseif #shown < #rows then
        add(format(L.ATTN_HIDDEN, #rows - #shown), "note")
    end
    return true
end

function Overlay:SetOnlyConcern(on)
    DB.settings.onlyConcern = on and true or false
    if self.panelTab then self:RenderTab(self.panelTab) end
end

-- The Lua heap: addons make new data, the game cleans it up. A heavy maker
-- shows here before it shows as a stutter.
local function sectionLuaMemory(add)
    local m = ns.Detector:GetLuaMemory()
    add("")
    add(L.LUAMEM_HEADER, true)
    add(L.LUAMEM_EXPLAIN, "note")
    add(format(L.LUAMEM_NOW, ns.FormatKB(m.nowKB)))
    if m.perMinKB then
        add(format(L.LUAMEM_RATE, ns.FormatKB(m.perMinKB), ns.FormatKB(m.lastMinKB or 0)))
    end
    if m.firstLowKB and m.lowKB and m.minutes >= 2 then
        local d = m.lowKB - m.firstLowKB
        local dText = (d >= 0 and "+" or "-") .. ns.FormatKB(math.abs(d))
        add(format(L.LUAMEM_KEPT, ns.FormatKB(m.firstLowKB), ns.FormatKB(m.lowKB), dText))
    end
end

local function sectionTop(add)
    local top = DB:GetTopSources(5)
    if #top == 0 then return end
    add("")
    add(L.EXPORT_TOP_HEADER, true)
    for i = 1, #top do
        local e = top[i]
        local agg = e.agg
        local title = nameOf(e.name)
        local vstr = agg.lastVer or ns.AddonVersion(e.name)

        if vstr then
            add(format(L.EXPORT_TOP_LINE_VER, title, vstr, e.hitches, e.peakMs), nil, iconOf(e.name))
        else
            add(format(L.EXPORT_TOP_LINE, title, e.hitches, e.peakMs), nil, iconOf(e.name))
        end

        if isNotable(agg) then
            appendDetail(add, e.name, agg)
        end
    end
end

-- Sorted so the same history renders the same report twice.
local function sectionCauses(add, sum)
    local causeArr = {}
    for causeKey, n in pairs(sum.causes) do
        causeArr[#causeArr + 1] = { key = causeKey, n = n }
    end
    if #causeArr == 0 then return end
    table.sort(causeArr, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.key < b.key
    end)
    add("")
    add(L.EXPORT_CAUSES_HEADER, true)
    for i = 1, #causeArr do
        add(format(L.EXPORT_CAUSE_LINE, L[causeArr[i].key], causeArr[i].n))
    end
end

-- Lua errors and blocked actions, per addon. The explanation line is "note":
-- the panel shows it, the shared report leaves it out.
local function whenText(v)
    if type(v) == "number" then return date("%H:%M:%S", v) end
    if type(v) == "string" then return v:match("%d+:%d+:%d+") or v end
    return "?"
end

-- Shown only when there are errors. Returns true when it added anything.
local function sectionErrors(add)
    local rows, total, source = ns.Errors:Collect()
    if total == 0 then return false end
    add(L.EXPORT_ERRORS_HEADER, true)
    add(L.ERRORS_EXPLAIN, "note")
    add(L.ERRORS_FLASHING_NOTE, "note")
    local E = ns.Errors
    for i = 1, #rows do
        local r = rows[i]
        local who = (r.name == E.UNKNOWN or r.name == E.GAME) and E.Title(r.name) or r.name
        if r.ignored then who = format(L.ERRORS_IGNORED_TAG, who) end
        add(format(L.EXPORT_ERROR_LINE, who, r.n, whenText(r.last), r.first or "?"), nil, E.Icon(r.name))
    end
    if select(2, E.Kinds(rows)) then add(L.ERRORS_GAME_HINT, "note") end
    if source == "buggrabber" then
        add(L.EXPORT_ERRORS_BUGGRABBER)
    elseif source == "game" then
        add(L.EXPORT_ERRORS_GAMELIST)
    end
    return true
end

local function sectionBlocked(add)
    local blocked = ns.Errors:Blocked()
    if #blocked > 0 then
        add("")
        add(L.EXPORT_BLOCKED_HEADER, true)
        for i = 1, #blocked do
            local r = blocked[i]
            if r.name == "?" then
                add(format(L.EXPORT_BLOCKED_LINE, L.ERRORS_UNKNOWN, r.n, r.fn or "?"))
            else
                add(format(L.EXPORT_BLOCKED_LINE, r.name, r.n, r.fn or "?"), nil, iconOf(r.name))
            end
        end
    end
end

-- Every saved stutter in a sortable table, newest first: what a developer lines
-- up with "it froze when I opened the map". The report keeps the newest 25.
local RECENT_REPORT_ROWS = 25
local RECENT_COLS = {
    { key = "when",    label = "RECENT_COL_WHEN",    w = 150, desc = true },
    { key = "ms",      label = "RECENT_COL_STUTTER", w = 80,  align = "RIGHT", desc = true },
    { key = "cause",   label = "RECENT_COL_CAUSE",   w = 180, icon = true },
    { key = "where",   label = "RECENT_COL_WHERE",   flex = true },
    { key = "event",   label = "RECENT_COL_EVENT",   w = 190 },
}

-- Quiet frames make about 1 KB of Lua data and busy combat frames under 1 MB.
-- DESIGN-NOTES.md: Lua data per stutter.
local LUA_FACT_KB = 1024

-- One stutter's extra facts as report text: what was clicked, Ace3 listeners.
local function recentFacts(r)
    local facts = {}
    local clicked = ns.UnnamedClick(r)
    if clicked then facts[#facts + 1] = format(L.RECENT_CLICKED, clicked) end
    for j = 1, #(r.ace or {}) do
        facts[#facts + 1] = format(L.ACE_LISTENING, r.ace[j].event, aceWhoText(r.ace[j]))
    end
    if (r.luaKB or 0) >= LUA_FACT_KB then facts[#facts + 1] = format(L.RECENT_LUA, ns.FormatKB(r.luaKB)) end
    return facts
end

-- The same facts for the tooltip: a gold heading, then one value per line, the
-- click first because it points at the addon.
local function recentTipFacts(r)
    local out = {}
    local clicked = ns.UnnamedClick(r)
    if clicked then
        local note = r.byClick and format(L.CLICK_NAMED_NOTE, nameOf(r.culprit)) or L.CLICKED_HINT
        out[#out + 1] = { head = L.TIP_CLICKED_HEAD, rows = { { text = clicked } }, note = note }
    end
    for j = 1, #(r.ace or {}) do
        local entry, rows = r.ace[j], {}
        for k = 1, #entry.who do rows[k] = { text = nameOf(entry.who[k]), icon = iconOf(entry.who[k]) } end
        if entry.unnamed then rows[#rows + 1] = { text = format(L.ACE_UNNAMED, entry.unnamed) } end
        out[#out + 1] = { head = format(L.TIP_ACE_HEAD, entry.event), rows = rows }
    end
    if (r.luaKB or 0) >= LUA_FACT_KB then
        out[#out + 1] = { head = L.TIP_LUA_HEAD, rows = { { text = ns.FormatKB(r.luaKB) } }, note = L.TIP_LUA_NOTE }
    end
    return out
end

local function recentRows()
    local recs, rows, shared, anyAce = DB:GetRecentHitches(DB.settings.maxLogEntries or 100), {}, false, false
    local anyClick = false
    for i = 1, #recs do
        local r = recs[i]
        local who, icon
        anyClick = anyClick or r.byClick ~= nil
        if r.isAddon then
            who = r.culprit and ns.CulpritLabel(r) or "?"
            icon = r.culprit and iconOf(r.culprit) or nil
            if r.culprit == ns.SHARED_KEY then shared = true end
        else
            who, icon = L[r.causeKey or "HEADLINE_ENGINE"], ns.ICON_GAME
        end
        local facts = recentFacts(r)
        local ctx = r.ctx or {}
        local parts = {}
        if type(ctx.zone) == "string" and ctx.zone ~= "" then parts[#parts + 1] = ctx.zone end
        parts[#parts + 1] = ns.ContextLabelFor(r)
        if (ctx.nameplates or 0) > 0 then parts[#parts + 1] = format(L.EXPORT_RECENT_PLATES, ctx.nameplates) end
        local where = table.concat(parts, L.LIST_SEP)
        local ev = r.ev and r.ev.list and r.ev.list[1]
        local event = ev and ev.name or nil
        local t, ms = r.t or 0, r.ms or 0
        -- A click leads the cell: it points at the addon. Else Ace3 listeners beside the event.
        local eventCell = event or "-"
        for j = 1, #(r.ace or {}) do
            local entry = r.ace[j]
            if entry.event == event then eventCell = format(L.ACE_SHORT, event, aceWhoText(entry)) end
        end
        local clicked = ns.UnnamedClick(r)
        if clicked then eventCell = format(L.RECENT_CLICK_CELL, clicked) end
        anyAce = anyAce or #(r.ace or {}) > 0
        rows[#rows + 1] = {
            icon = icon,
            sort = { when = t, ms = ms, cause = who:lower(), where = where:lower(), event = event },
            tie = -t,
            cells = { when = date("%Y-%m-%d %H:%M:%S", t), ms = format(L.COST_MS, ms), cause = who,
                where = where, event = eventCell },
            -- The tooltip lists the click and the Ace3 listeners as facts, with icons.
            tipCells = { event = event or "" },
            event = event,
            tipExtra = (#facts > 0) and facts or nil,
            tipFacts = (#facts > 0) and function() return recentTipFacts(r) end or nil,
        }
    end
    return rows, shared, anyAce, anyClick
end

local function sectionRecent(add)
    add(L.EXPORT_RECENT_HEADER, true)
    add(L.RECENT_EXPLAIN, "note")
    local rows, shared, anyAce, anyClick = recentRows()
    if shared then add(L.RECENT_SHARED_NOTE, "note") end
    if anyAce then add(L.RECENT_ACE_NOTE, "note") end
    if anyClick then add(L.RECENT_CLICK_NOTE, "note") end
    if #rows == 0 then
        add(L.EXPORT_RECENT_NONE)
        return
    end
    local sort = { key = "when", desc = true }
    sortRows(rows, sort)
    local report = {}
    for i = 1, #rows do
        local c, rest = rows[i].cells, rows[i].cells.where
        if rows[i].event then rest = rest .. L.LIST_SEP .. format(L.EXPORT_RECENT_EVENT, rows[i].event) end
        if rows[i].tipExtra then rest = rest .. L.LIST_SEP .. table.concat(rows[i].tipExtra, L.LIST_SEP) end
        rows[i].line = format(L.RECENT_LINE, c.when, c.ms, c.cause, rest)
        if i <= RECENT_REPORT_ROWS then report[i] = rows[i].line end
    end
    add({ id = "recent", cols = RECENT_COLS, rows = rows, sort = sort, report = report,
        copyCap = RECENT_REPORT_ROWS }, "table")
end

local SLOW_MIN_SEC = 300 -- monitored time before the slow-frame rate is shown

local function sectionBaseline(add)
    local baseline, ready = ns.Detector:GetStatus()
    add("")
    if ready then
        add(format(L.EXPORT_BASELINE, floor((baseline or 0) + 0.5)))
    else
        add(L.EXPORT_BASELINE_WARMING)
    end
    -- Every API's slow frames together: the counts the DirectX comparison keeps.
    local slow, sec = 0, 0
    for _, b in pairs(DB.data.totals.byApi or {}) do
        slow, sec = slow + (b.slow or 0), sec + (b.sec or 0)
    end
    if sec >= SLOW_MIN_SEC then add(format(L.EXPORT_SLOW_RATE, slow * 60 / sec)) end
end

-- The panel's tabs; the report reuses these builders. On Addons, Lua errors come
-- first and only when there are any, then the cost table: a table sits at the
-- top of a tab, never between other data.
local function buildAddons(add)
    if sectionErrors(add) then add("") end
    if sectionCost(add) then add("") end
    sectionTotals(add, DB:GetTotals())
    sectionChronic(add)
    sectionLuaMemory(add)
    sectionTop(add)
    sectionBlocked(add)
end

local function buildGame(add)
    appendSystem(add)
    sectionConditions(add)
    add("")
    appendGraphics(add)
    sectionCauses(add, DB:GetTotals())
    sectionBaseline(add)
    add("")
    add(L.EXPORT_GXLOG)
end

local PANEL_TABS = {
    { key = "overview", label = "TAB_OVERVIEW", build = function(add) ns.Advisor:Build(add) end },
    { key = "recent",   label = "TAB_RECENT",   build = sectionRecent },
    { key = "addons",   label = "TAB_ADDONS",   build = buildAddons },
    { key = "game",     label = "TAB_GAME",     build = buildGame },
    { key = "report",   label = "TAB_REPORT" },
}
local TAB_BUILD, TAB_LABEL = {}, {}
for i = 1, #PANEL_TABS do
    TAB_BUILD[PANEL_TABS[i].key] = PANEL_TABS[i].build
    TAB_LABEL[PANEL_TABS[i].key] = PANEL_TABS[i].label
end

-- Every tab (the Share Report) or one tab (Copy Page). A table gives the report
-- its report lines, and a page copy its rows as sorted on screen.
local function buildPlain(onlyKey)
    DB:FoldSharedHosts()
    local lines = {}
    local function add(s, kind)
        if kind == "note" or kind == "toggle" then return end
        if kind == "table" then
            if not onlyKey then
                for i = 1, #s.report do lines[#lines + 1] = s.report[i] end
                return
            end
            for i = 1, #(s.copyHead or {}) do lines[#lines + 1] = s.copyHead[i] end
            local rows = {}
            for i = 1, #s.rows do rows[i] = s.rows[i] end
            sortRows(rows, Overlay.tableSort[s.id] or s.sort)
            for i = 1, math.min(#rows, s.copyCap or #rows) do lines[#lines + 1] = rows[i].line end
            return
        end
        lines[#lines + 1] = s or ""
    end

    sectionClient(add)
    add(L.EXPORT_SCOPE)
    for i = 1, #PANEL_TABS do
        local def = PANEL_TABS[i]
        if def.build and (not onlyKey or def.key == onlyKey) then
            add("")
            add(format(L.EXPORT_SECTION, L[def.label]))
            def.build(add)
        end
    end
    add("")
    add(L.EXPORT_FOOTER)
    return table.concat(lines, "\n")
end

function Overlay:BuildExportReport() return buildPlain(nil) end

function Overlay:BuildPageText(key)
    if not TAB_BUILD[key] then return nil end
    return buildPlain(key)
end

-- Panel tabs are rows: a font string per line and the line's icon as a texture
-- anchored to it, so WoW centres the icon on the text at any size or scale.
local ROW_GAP, BLANK_H, ICON_GAP = 3, 8, 5
local WHITE = { 1, 1, 1 }
local KIND_COLOR = {
    head  = { 1, 0.82, 0 },
    alert = { 1, 0.3, 0.3 },
    note  = { 0.6, 0.6, 0.6 },
    dim   = { 0.6, 0.6, 0.6 },
    mark  = { 0.95, 0.65, 0.2 },
}

local function acquireRow(view, i)
    local row = view.rows[i]
    if not row then
        local c = view.content
        row = {
            lead = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight"),
            text = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight"),
            icon = c:CreateTexture(nil, "OVERLAY"),
        }
        row.text:SetJustifyH("LEFT")
        row.text:SetJustifyV("TOP")
        row.text:SetSpacing(ROW_GAP)
        view.rows[i] = row
    end
    return row
end

-- Sortable table: header buttons, then one row of cells per entry. The sort
-- picked by a header click lasts the session. See DESIGN-NOTES.md: Cost table.
local ARROW_TEX = { up = "Interface\\Buttons\\Arrow-Up-Up", down = "Interface\\Buttons\\Arrow-Down-Up" }
local CELL_PAD = 6
Overlay.tableSort = Overlay.tableSort or {}

function Overlay:SortTable(id, key, defaultDesc)
    local cur = self.tableSort[id]
    if cur and cur.key == key then
        self.tableSort[id] = { key = key, desc = not cur.desc }
    else
        self.tableSort[id] = { key = key, desc = defaultDesc and true or false }
    end
    if self.panelTab then self:RenderTab(self.panelTab) end
end

local function tableWidgets(view, id)
    view.tables = view.tables or {}
    local t = view.tables[id]
    if not t then
        t = { head = {}, rows = {} }
        local rule = view.content:CreateTexture(nil, "ARTWORK")
        rule:SetColorTexture(1, 1, 1, 0.12)
        rule:SetHeight(1)
        t.rule = rule
        view.tables[id] = t
    end
    return t
end

local function headerButton(t, i, parent)
    local h = t.head[i]
    if h then return h end
    h = CreateFrame("Button", nil, parent)
    h.label = h:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h.arrow = h:CreateTexture(nil, "OVERLAY")
    h.arrow:SetSize(12, 12)
    local hl = h:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.06)
    t.head[i] = h
    return h
end

local ALERT_ROW = { 0.75, 0.1, 0.1, 0.35 }  -- red band behind a row that needs attention

-- A row in full, styled like the button's tooltip: icon and name as the title,
-- column names in heading gold, values white, facts with addon icons.
local function fillRowTip(tt, cols, data)
    local head, size = KIND_COLOR.head, ns.FontSize("GameTooltipText")
    for i = 1, #cols do
        local v = data.cells[cols[i].key]
        if cols[i].icon and v and v ~= "" then
            if data.icon then
                ns.TipLine(tt, data.icon, ns.FontSize("GameTooltipHeaderText"), v, head[1], head[2], head[3])
            else
                tt:AddLine(v, head[1], head[2], head[3])
            end
        end
    end
    for i = 1, #cols do
        local col = cols[i]
        local v = data.tipCells and data.tipCells[col.key] or data.cells[col.key]
        if not col.icon and v and v ~= "" then
            tt:AddDoubleLine(L[col.label], v, head[1], head[2], head[3], 1, 1, 1)
        end
    end
    local facts = data.tipFacts and data.tipFacts() or {}
    for i = 1, #facts do
        local f = facts[i]
        tt:AddLine(" ")
        tt:AddLine(f.head, head[1], head[2], head[3])
        for j = 1, #f.rows do
            local row = f.rows[j]
            if row.icon then
                ns.TipLine(tt, row.icon, size, row.text, 1, 1, 1)
            else
                tt:AddLine(row.text, 1, 1, 1)
            end
        end
        if f.note then tt:AddLine(f.note, 0.6, 0.6, 0.6, true) end
    end
end

local function cellRow(t, r, parent, nCols)
    local row = t.rows[r]
    if row then return row end
    row = { icon = parent:CreateTexture(nil, "OVERLAY"), alert = parent:CreateTexture(nil, "BACKGROUND"), cells = {} }
    row.alert:SetColorTexture(ALERT_ROW[1], ALERT_ROW[2], ALERT_ROW[3], ALERT_ROW[4])
    for i = 1, nCols do
        local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        fs:SetWordWrap(false)
        row.cells[i] = fs
    end
    -- Hovering a row shows every cell in full: cut-off text and extra facts.
    local hit = CreateFrame("Frame", nil, parent)
    hit:EnableMouse(true)
    local hl = hit:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.05)
    hit:SetScript("OnEnter", function(self)
        if not row.data then return end
        GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
        fillRowTip(GameTooltip, row.cols, row.data)
        GameTooltip:Show()
    end)
    hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.hit = hit
    t.rows[r] = row
    return row
end

local function layoutTable(view, spec, y)
    if #spec.rows == 0 then return y end  -- left unused, so hideUnusedTables hides it
    local t = tableWidgets(view, spec.id)
    t.used = true
    local c = view.content
    local cols = spec.cols
    local fontH = ns.FontSize("GameFontHighlight")
    local iconSize = floor(fontH * 1.25 + 0.5)
    local rowH = iconSize + 4
    local sort = Overlay.tableSort[spec.id] or spec.sort

    -- A column widens to fit its header and arrow, so long translations never
    -- overlap the next column; the flex column takes what is left.
    local widths, fixed, flex = {}, 0, 1
    for i = 1, #cols do
        local h = headerButton(t, i, c)
        h.label:SetText(L[cols[i].label])
        if cols[i].flex then
            flex = i
        else
            local need = (h.label:GetStringWidth() or 0) + 14 + CELL_PAD * 2
            widths[i] = math.max(cols[i].w, need)
            fixed = fixed + widths[i]
        end
    end
    widths[flex] = view.textW - fixed
    -- Left-aligned columns after the first start CELL_PAD in, clear of the
    -- right-aligned number before them.
    local xs, x = {}, 0
    for i = 1, #cols do
        local pad = (i > 1 and cols[i].align ~= "RIGHT") and CELL_PAD or 0
        xs[i] = { x = x, w = widths[i], pad = pad }
        x = x + widths[i]
    end

    for i = 1, #cols do
        local col, h = cols[i], headerButton(t, i, c)
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", c, "TOPLEFT", xs[i].x, -y)
        h:SetSize(xs[i].w, rowH)
        h.label:ClearAllPoints()
        h.arrow:ClearAllPoints()
        local right = col.align == "RIGHT"
        if right then
            h.label:SetPoint("RIGHT", h, "RIGHT", -CELL_PAD, 0)
        else
            h.label:SetPoint("LEFT", h, "LEFT", xs[i].pad, 0)
        end
        if sort.key == col.key then
            h.arrow:SetTexture(sort.desc and ARROW_TEX.down or ARROW_TEX.up)
            if right then
                h.arrow:SetPoint("RIGHT", h.label, "LEFT", -2, 0)
            else
                h.arrow:SetPoint("LEFT", h.label, "RIGHT", 2, 0)
            end
            h.arrow:Show()
        else
            h.arrow:Hide()
        end
        h:SetScript("OnClick", function() Overlay:SortTable(spec.id, col.key, col.desc) end)
        h:Show()
    end
    y = y + rowH
    t.rule:ClearAllPoints()
    t.rule:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y)
    t.rule:SetWidth(view.textW)
    t.rule:Show()
    y = y + 3

    local iconCol
    for i = 1, #cols do if cols[i].icon then iconCol = i end end
    local rows = sortRows(spec.rows, sort)
    for r = 1, #rows do
        local data, row = rows[r], cellRow(t, r, c, #cols)
        local top = y + (rowH - iconSize) / 2
        row.hit:ClearAllPoints()
        row.hit:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y)
        row.hit:SetSize(view.textW, rowH)
        row.cols, row.data = cols, data
        row.hit:Show()
        row.alert:ClearAllPoints()
        if data.alert then
            row.alert:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y)
            row.alert:SetSize(view.textW, rowH)
            row.alert:Show()
        else
            row.alert:Hide()
        end
        row.icon:ClearAllPoints()
        if data.icon and iconCol then
            ns.SetIcon(row.icon, data.icon)
            row.icon:SetSize(iconSize, iconSize)
            row.icon:SetPoint("TOPLEFT", c, "TOPLEFT", xs[iconCol].x + xs[iconCol].pad, -top)
            row.icon:Show()
        else
            row.icon:Hide()
        end
        for i = 1, #cols do
            local fs, col = row.cells[i], cols[i]
            fs:ClearAllPoints()
            local inset = xs[i].pad + ((i == iconCol) and (iconSize + ICON_GAP) or 0)
            local left = xs[i].x + inset
            local w = xs[i].w - inset - CELL_PAD
            fs:SetWidth(w)
            fs:SetJustifyH(col.align == "RIGHT" and "RIGHT" or "LEFT")
            fs:SetPoint("LEFT", c, "TOPLEFT", left, -(y + rowH / 2))
            fs:SetText(data.cells[col.key] or "")
            fs:Show()
        end
        y = y + rowH
    end
    for r = #rows + 1, #t.rows do
        local row = t.rows[r]
        row.icon:Hide()
        row.alert:Hide()
        row.hit:Hide()
        for i = 1, #row.cells do row.cells[i]:Hide() end
    end
    return y + ROW_GAP
end

-- Panel tooltips share the button tooltip's look: gold title, white body, grey hint.
local function panelTip(owner, title, body, hint)
    local head = KIND_COLOR.head
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(title, head[1], head[2], head[3])
    GameTooltip:AddLine(body, 1, 1, 1, true)
    if hint then GameTooltip:AddLine(hint, 0.5, 0.5, 0.5, true) end
    GameTooltip:Show()
end

-- A checkbox line. The chip is a sample of the red row band, so the colour is explained.
local function toggleWidgets(view)
    local w = view.toggle
    if w then return w end
    local box = CreateFrame("CheckButton", nil, view.content, "UICheckButtonTemplate")
    box:SetSize(24, 24)
    local label = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", box, "RIGHT", 2, 0)
    local chip = CreateFrame("Frame", nil, box)
    chip.bg = chip:CreateTexture(nil, "BACKGROUND")
    chip.bg:SetAllPoints()
    chip.bg:SetColorTexture(ALERT_ROW[1], ALERT_ROW[2], ALERT_ROW[3], ALERT_ROW[4])
    chip.text = chip:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    chip.text:SetPoint("CENTER")
    chip:EnableMouse(true)
    chip:SetScript("OnEnter", function(self) panelTip(self, L.ATTN_CHIP, L.COST_OUTDATED_NOTE) end)
    chip:SetScript("OnLeave", function() GameTooltip:Hide() end)
    box:SetScript("OnEnter", function(self) panelTip(self, L.ATTN_TIP_TITLE, L.ATTN_TIP) end)
    box:SetScript("OnLeave", function() GameTooltip:Hide() end)
    w = { box = box, label = label, chip = chip }
    view.toggle = w
    return w
end

local function layoutToggle(view, spec, y)
    local w = toggleWidgets(view)
    w.used = true
    w.box:ClearAllPoints()
    w.box:SetPoint("TOPLEFT", view.content, "TOPLEFT", -3, -y)
    w.box:SetChecked(spec.checked)
    w.box:SetScript("OnClick", spec.onClick)
    w.label:SetText(spec.label)
    w.chip:ClearAllPoints()
    if spec.chip then
        w.chip.text:SetText(spec.chip)
        w.chip:SetSize((w.chip.text:GetStringWidth() or 60) + CELL_PAD * 2, 18)
        w.chip:SetPoint("LEFT", w.label, "RIGHT", 12, 0)
        w.chip:Show()
    else
        w.chip:Hide()
    end
    w.box:Show()
    return y + 24 + ROW_GAP
end

local function hideUnusedTables(view)
    for _, t in pairs(view.tables or {}) do
        if not t.used then
            for i = 1, #t.head do t.head[i]:Hide() end
            for r = 1, #t.rows do
                t.rows[r].icon:Hide()
                t.rows[r].alert:Hide()
                t.rows[r].hit:Hide()
                for i = 1, #t.rows[r].cells do t.rows[r].cells[i]:Hide() end
            end
            t.rule:Hide()
        end
        t.used = nil
    end
end

-- A wrapped line's icon sits on its first line; a one-line row's on the row.
local function layoutRows(view, lines)
    local fontH = ns.FontSize("GameFontHighlight")
    local iconSize = floor(fontH * 1.25 + 0.5)
    local y, used = 0, 0
    for i = 1, #lines do
        local ln = lines[i]
        if ln.kind == "table" then
            y = layoutTable(view, ln.spec, y)
        elseif ln.kind == "toggle" then
            y = layoutToggle(view, ln.spec, y)
        elseif ln.text == "" then
            y = y + BLANK_H
        else
            used = used + 1
            local row = acquireRow(view, used)
            local c = KIND_COLOR[ln.kind] or WHITE
            local lead, rest = "", ln.text
            if ln.icon then lead, rest = ln.text:match("^(%s*%-?%s*)(.*)$") end
            row.lead:ClearAllPoints()
            row.text:ClearAllPoints()
            row.icon:ClearAllPoints()

            local x = 0
            if lead ~= "" then
                row.lead:SetText(lead)
                row.lead:SetTextColor(c[1], c[2], c[3])
                x = row.lead:GetStringWidth() or 0
            end
            if ln.icon then x = x + iconSize + ICON_GAP end
            row.text:SetWidth(view.textW - x)
            row.text:SetText(rest)
            row.text:SetTextColor(c[1], c[2], c[3])

            local rowH = row.text:GetStringHeight() or fontH
            local top = y
            if ln.icon and rowH < iconSize then
                top = y + (iconSize - rowH) / 2
                rowH = iconSize
            end
            row.text:SetPoint("TOPLEFT", view.content, "TOPLEFT", x, -top)
            row.text:Show()
            if lead ~= "" then
                row.lead:SetPoint("TOPLEFT", view.content, "TOPLEFT", 0, -top)
                row.lead:Show()
            else
                row.lead:Hide()
            end
            if ln.icon then
                ns.SetIcon(row.icon, ln.icon)
                row.icon:SetSize(iconSize, iconSize)
                if (row.text:GetNumLines() or 1) > 1 then
                    row.icon:SetPoint("RIGHT", row.text, "TOPLEFT", -ICON_GAP, -fontH / 2)
                else
                    row.icon:SetPoint("RIGHT", row.text, "LEFT", -ICON_GAP, 0)
                end
                row.icon:Show()
            else
                row.icon:Hide()
            end
            y = y + rowH + ROW_GAP
        end
    end
    for i = used + 1, #view.rows do
        local r = view.rows[i]
        r.lead:Hide()
        r.text:Hide()
        r.icon:Hide()
    end
    hideUnusedTables(view)
    if view.toggle and not view.toggle.used then view.toggle.box:Hide() end
    if view.toggle then view.toggle.used = nil end
    view.content:SetHeight(y + 8)
    view.lines = lines
end

local function renderView(view, build)
    local lines = {}
    build(function(s, kind, icon)
        if kind == true then kind = "head" end
        if kind == "table" or kind == "toggle" then
            lines[#lines + 1] = { text = "", kind = kind, spec = s }
        else
            lines[#lines + 1] = { text = s or "", kind = kind, icon = icon }
        end
    end)
    layoutRows(view, lines)
end

-- A text button on the tab row, right side: Clear History, Copy Page.
local function rowButton(f, label, tip, hint, onClick)
    local b = CreateFrame("Button", nil, f)
    b:SetHeight(24)
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.label:SetPoint("CENTER")
    b.label:SetText(label)
    b.label:SetTextColor(0.8, 0.8, 0.8)
    b:SetWidth((b.label:GetStringWidth() or 60) + 24)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.06)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self) panelTip(self, label, tip, hint) end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

-- A selectable plain-text box: a heading over a scrolling multi-line edit box.
local function copyArea(parent, scrollName, width, headInset, onEscape)
    local head = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    head:SetPoint("TOPLEFT", 0, 0)
    head:SetPoint("TOPRIGHT", -headInset, 0)
    head:SetJustifyH("LEFT")
    local sf = CreateFrame("ScrollFrame", scrollName, parent, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -8)
    sf:SetPoint("BOTTOMRIGHT", -20, 0)
    local eb = CreateFrame("EditBox", nil, sf)
    eb:SetMultiLine(true)
    eb:SetFontObject(ChatFontNormal)
    eb:SetAutoFocus(false)
    eb:SetWidth(width)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() onEscape() end)
    eb:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    sf:SetScrollChild(eb)
    return head, eb
end

-- Focus is allowed in combat, but stealing it mid-fight is not.
local function selectForCopy(eb)
    if not InCombatLockdown() then
        eb:SetFocus()
        eb:HighlightText()
    else
        eb:ClearFocus()
    end
    eb:SetCursorPosition(0)
end

-- Plain buttons, not a Blizzard tab template, so every client draws the same tabs.
local function createTab(f, def, prev)
    local b = CreateFrame("Button", nil, f)
    b:SetHeight(24)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("CENTER")
    fs:SetText(L[def.label])
    b.label = fs
    b:SetWidth((fs:GetStringWidth() or 60) + 24)
    if prev then
        b:SetPoint("LEFT", prev, "RIGHT", 4, 0)
    else
        b:SetPoint("TOPLEFT", 12, -38)
    end

    local bar = b:CreateTexture(nil, "ARTWORK")
    bar:SetColorTexture(1, 0.82, 0, 1)
    bar:SetPoint("BOTTOMLEFT")
    bar:SetPoint("BOTTOMRIGHT")
    bar:SetHeight(2)
    b.bar = bar

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.06)

    b.key = def.key
    b:SetScript("OnClick", function() Overlay:SelectTab(def.key) end)
    return b
end

-- A read-only scrolling view of rows filling the content area.
local function createRowsView(f, key, textW)
    local sf = CreateFrame("ScrollFrame", "StutterAlertTab_" .. key, f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 12, -72)
    sf:SetPoint("BOTTOMRIGHT", -32, 14)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(textW, 1)
    sf:SetScrollChild(content)
    sf.content, sf.textW, sf.rows = content, textW, {}
    return sf
end

-- Draw one tab from current data; Share Report gets a fresh report.
function Overlay:RenderTab(key)
    local f = self.panelFrame
    if not f then return end
    DB:FoldSharedHosts()
    if key == "report" then
        f.editBox:SetText(self:BuildExportReport())
    elseif TAB_BUILD[key] then
        renderView(f.views[key], TAB_BUILD[key])
    end
end

function Overlay:ShowExport()
    if not self.panelFrame then
        local PANEL_W, PANEL_H = 860, 520
        local TEXT_W = PANEL_W - 70

        local f = CreateFrame("Frame", "StutterAlertPanel", UIParent)
        f:SetSize(PANEL_W, PANEL_H)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetMovable(true)
        -- Without this the panel can be dragged off-screen and the button seems dead.
        f:SetClampedToScreen(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)

        local bgTex = f:CreateTexture(nil, "BACKGROUND")
        bgTex:SetAllPoints()
        bgTex:SetColorTexture(0.05, 0.05, 0.05, 0.95)

        local titleIcon = f:CreateTexture(nil, "ARTWORK")
        titleIcon:SetSize(28, 28)
        titleIcon:SetPoint("TOPLEFT", 10, -5)
        ns.SetIcon(titleIcon, ns.AddonIcon(ns.ADDON))
        f.titleIcon = titleIcon

        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("LEFT", titleIcon, "RIGHT", 6, 0)
        title:SetText(versionedTitle())
        f.title = title

        local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 0, 0)

        f.tabs, f.views = {}, {}
        local prev
        for i = 1, #PANEL_TABS do
            prev = createTab(f, PANEL_TABS[i], prev)
            f.tabs[i] = prev
        end

        -- Same as Shift Left-Click on the button.
        local clear = rowButton(f, L.CLEAR_BUTTON, L.CLEAR_TIP, L.CLEAR_TIP_SHIFT, function() Overlay:ClearHistory() end)
        clear:SetPoint("TOPRIGHT", -12, -38)
        f.clear = clear

        -- Kept clear of Clear History, which cannot be undone.
        local copy = rowButton(f, L.COPY_BUTTON, L.COPY_TIP, nil, function() Overlay:ShowCopyPage() end)
        copy:SetPoint("RIGHT", clear, "LEFT", -16, 0)
        f.copy = copy

        local rule = f:CreateTexture(nil, "ARTWORK")
        rule:SetColorTexture(1, 1, 1, 0.08)
        rule:SetPoint("TOPLEFT", 12, -63)
        rule:SetPoint("TOPRIGHT", -12, -63)
        rule:SetHeight(1)

        for i = 1, #PANEL_TABS do
            local key = PANEL_TABS[i].key
            if PANEL_TABS[i].build then f.views[key] = createRowsView(f, key, TEXT_W) end
        end

        -- Share Report: the copy box, full width.
        local rv = CreateFrame("Frame", nil, f)
        rv:SetPoint("TOPLEFT", 12, -72)
        rv:SetPoint("BOTTOMRIGHT", -12, 14)
        local rhead, eb = copyArea(rv, "StutterAlertExportScroll", TEXT_W - 20, 20, function() f:Hide() end)
        rhead:SetText(L.PANEL_REPORT_HEADER)
        f.editBox = eb
        f.views.report = rv

        -- Copy Page: one tab as plain text, covering the tab it copies. The level
        -- is set before its children exist, so they inherit it.
        local cb = CreateFrame("Frame", nil, f)
        cb:SetFrameLevel(f:GetFrameLevel() + 20)
        cb:SetPoint("TOPLEFT", 12, -72)
        cb:SetPoint("BOTTOMRIGHT", -12, 14)
        cb:EnableMouse(true)
        local cbg = cb:CreateTexture(nil, "BACKGROUND")
        cbg:SetAllPoints()
        cbg:SetColorTexture(0.05, 0.05, 0.05, 1)
        cb.head, cb.editBox = copyArea(cb, "StutterAlertCopyScroll", TEXT_W - 20, 28, function() cb:Hide() end)
        local cclose = CreateFrame("Button", nil, cb, "UIPanelCloseButton")
        cclose:SetSize(24, 24)
        cclose:SetPoint("TOPRIGHT", 0, 5)
        cclose:SetScript("OnClick", function() cb:Hide() end)
        cb.close = cclose
        cb:Hide()
        f.copyBox = cb

        tinsert(UISpecialFrames, "StutterAlertPanel")
        self.panelFrame = f
    end

    self.panelFrame:Show()
    self:SelectTab(self.panelTab or "overview")
end

function Overlay:SelectTab(key)
    local f = self.panelFrame
    if not f then return end
    self:RenderTab(key)
    for k, view in pairs(f.views) do
        if k == key then view:Show() else view:Hide() end
    end
    for i = 1, #f.tabs do
        local b = f.tabs[i]
        local on = b.key == key
        if on then b.bar:Show() else b.bar:Hide() end
        if on then b.label:SetTextColor(1, 0.82, 0) else b.label:SetTextColor(0.8, 0.8, 0.8) end
    end
    self.panelTab = key
    f.copyBox:Hide()
    if TAB_BUILD[key] then f.copy:Show() else f.copy:Hide() end

    if key == "report" then
        selectForCopy(f.editBox)
    else
        f.editBox:ClearFocus()
        f.editBox:SetCursorPosition(0)
    end
end

-- The open tab as plain text, selected for Ctrl+C. Not redrawn live, like Share Report.
function Overlay:ShowCopyPage()
    local f, key = self.panelFrame, self.panelTab
    if not (f and key and TAB_BUILD[key]) then return end
    local cb = f.copyBox
    cb.head:SetText(format(L.COPY_HEADER, L[TAB_LABEL[key]]))
    cb.editBox:SetText(self:BuildPageText(key))
    cb:Show()
    selectForCopy(cb.editBox)
end

-- Click the button again to close the panel.
function Overlay:ToggleExport()
    if self.panelFrame and self.panelFrame:IsShown() then
        self.panelFrame:Hide()
        return
    end
    self:ShowExport()
end

-- Put the report panel back in the middle of the screen (/sa reset).
function Overlay:ResetExportPosition()
    if not self.panelFrame then return end
    self.panelFrame:ClearAllPoints()
    self.panelFrame:SetPoint("CENTER")
end

-- ---------------------------------------------------------------------------
-- Construction
-- ---------------------------------------------------------------------------
function Overlay:ShowPreview()
    if not frame then return end
    -- Flash a short summary-style toast so the player can see where banners
    -- appear for the current growth direction.
    self:PushSummaryToast(L.PREVIEW_MODE, COLOR[STATE.ELEVATED], 4, ns.AddonIcon(ns.ADDON))
end

-- The right-click menu, shared by the anchor button and the launcher.
function Overlay:OpenMenu(owner)
    MenuUtil.CreateContextMenu(owner, function(_, rootDescription)
        rootDescription:CreateTitle(ns.MarkAddon(L.MENU_TITLE, ns.ADDON, ns.FontSize("GameFontNormalSmall")))

        -- Grouped: the button, its banners, Lua errors, other ways in, then the
        -- destructive action last and alone.
        rootDescription:CreateCheckbox(L.MENU_LOCK, function() return DB.settings.locked end, function() ns.Overlay:SetLocked(not DB.settings.locked) end)
        rootDescription:CreateCheckbox(L.MENU_DOCK, function() return DB.settings.usingDefaultAnchor end, function()
            if DB.settings.usingDefaultAnchor then ns.Overlay:ResetPosition() else ns.Overlay:DockToMenu() end
        end)
        rootDescription:CreateButton(L.MENU_RESET, function() ns.Overlay:ResetPosition() end)

        local sizeMenu = rootDescription:CreateButton(L.MENU_SIZE)
        sizeMenu:CreateRadio(L.MENU_SIZE_DEFAULT, function() return DB.settings.buttonSize == "DEFAULT" or DB.settings.buttonSize == nil end, function() DB.settings.buttonSize = "DEFAULT" ns.Overlay:RestorePosition() end)
        sizeMenu:CreateRadio(L.MENU_SIZE_S, function() return DB.settings.buttonSize == 32 end, function() DB.settings.buttonSize = 32 ns.Overlay:RestorePosition() end)
        sizeMenu:CreateRadio(L.MENU_SIZE_M, function() return DB.settings.buttonSize == 64 end, function() DB.settings.buttonSize = 64 ns.Overlay:RestorePosition() end)

        rootDescription:CreateDivider()

        local bannerMenu = rootDescription:CreateButton(L.MENU_BANNERS)
        local function setBannerMode(mode)
            DB.settings.bannerMode = mode
            if mode ~= "ALL" then ns.Overlay:ClearToasts() end
            -- Preview whatever mode was chosen, so the click always shows something.
            ns.Overlay:ShowPreview()
        end
        bannerMenu:CreateRadio(L.MENU_BANNERS_ALL, function() return DB.settings.bannerMode == "ALL" end, function() setBannerMode("ALL") end)
        bannerMenu:CreateRadio(L.MENU_BANNERS_SUMMARY, function() return DB.settings.bannerMode == "SUMMARY" end, function() setBannerMode("SUMMARY") end)
        bannerMenu:CreateRadio(L.MENU_BANNERS_OFF, function() return DB.settings.bannerMode == "OFF" end, function() setBannerMode("OFF") end)

        -- Growth Direction Submenu
        local growthMenu = rootDescription:CreateButton(L.MENU_GROWTH_DIR)
        local function setGrowth(dir)
            DB.settings.bannerGrowthOverride = dir
            if #toasts > 0 then ns.Overlay:LayoutToasts() end
            ns.Overlay:ShowPreview()
        end

        growthMenu:CreateRadio(L.MENU_GROWTH_AUTO, function() return DB.settings.bannerGrowthOverride == "AUTO" end, function() setGrowth("AUTO") end)
        growthMenu:CreateRadio(L.MENU_GROWTH_LU, function() return DB.settings.bannerGrowthOverride == "LEFT_UP" end, function() setGrowth("LEFT_UP") end)
        growthMenu:CreateRadio(L.MENU_GROWTH_LD, function() return DB.settings.bannerGrowthOverride == "LEFT_DOWN" end, function() setGrowth("LEFT_DOWN") end)
        growthMenu:CreateRadio(L.MENU_GROWTH_RU, function() return DB.settings.bannerGrowthOverride == "RIGHT_UP" end, function() setGrowth("RIGHT_UP") end)
        growthMenu:CreateRadio(L.MENU_GROWTH_RD, function() return DB.settings.bannerGrowthOverride == "RIGHT_DOWN" end, function() setGrowth("RIGHT_DOWN") end)

        rootDescription:CreateDivider()

        -- Lua errors: what silences the flash. The lists stay as they are.
        local E = ns.Errors
        rootDescription:CreateCheckbox(L.MENU_ERROR_FLASH, function() return DB.settings.errorFlash ~= false end, function()
            DB.settings.errorFlash = DB.settings.errorFlash == false
            ns.Overlay:RecheckErrors()
        end)
        if E:Fresh() > 0 then
            rootDescription:CreateButton(L.MENU_ERRORS_SEEN, function()
                E:MarkSeen()
                ns.Overlay:RecheckErrors()
            end)
        end
        local choices = E:IgnoreChoices()
        if #choices > 0 then
            local ignoreMenu = rootDescription:CreateButton(L.MENU_ERRORS_IGNORE)
            local size = ns.FontSize("GameFontHighlightSmall")
            for _, name in ipairs(choices) do
                local icon = E.Icon(name)
                local label = (icon and (ns.IconMarkup(icon, size) .. " ") or "") .. E.Title(name)
                ignoreMenu:CreateCheckbox(label, function() return E:IsIgnored(name) end, function()
                    E:SetIgnored(name, not E:IsIgnored(name))
                    ns.Overlay:RecheckErrors()
                end)
            end
        end

        rootDescription:CreateDivider()

        rootDescription:CreateCheckbox(L.MENU_MINIMAP, function() return DB.settings.minimapButton end, function()
            DB.settings.minimapButton = not DB.settings.minimapButton
            ns.Launcher:Update()
        end)
        if ns.Launcher:HasCompartment() then
            rootDescription:CreateCheckbox(L.MENU_COMPARTMENT, function() return DB.settings.compartment end, function()
                DB.settings.compartment = not DB.settings.compartment
                ns.Launcher:Update()
            end)
        end

        rootDescription:CreateDivider()

        rootDescription:CreateButton(L.MENU_CLEAR_HIST, function() Overlay:ClearHistory() end)
    end)
end

function Overlay:Create()
    local s = DB.settings
    local initialSize = s.buttonSize
    if initialSize == "DEFAULT" or not initialSize then initialSize = 32 end

    -- The anchor button: a Frame, not a Button, so skinning addons leave it alone.
    frame = CreateFrame("Frame", "StutterAlertOverlay", UIParent)
    frame:SetSize(initialSize, initialSize)
    -- MEDIUM, not HIGH: full-screen HIGH frames (Warband Stables, the world map) must
    -- cover it; level 100 still puts it over the rest of the MEDIUM HUD.
    frame:SetFrameStrata("MEDIUM")
    frame:SetFrameLevel(100)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")

    -- The tinted logo.
    bg = frame:CreateTexture(nil, "ARTWORK")
    bg:SetAllPoints()
    bg:SetTexture("Interface\\AddOns\\StutterAlert\\Media\\sabutton.tga")
    local c = COLOR[STATE.CALM]
    bg:SetVertexColor(c[1], c[2], c[3], 1.0)

    -- Pre-warm the toast pool so we don't create frames mid-combat.
    for _ = 1, (s.bannerStackMax or 4) + 1 do
        toastPool[#toastPool + 1] = createToastFrame()
    end

    -- Critical-state pulse.
    pulse = frame:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local a = pulse:CreateAnimation("Alpha")
    a:SetFromAlpha(1.0)
    a:SetToAlpha(0.45)
    a:SetDuration(0.4)

    -- A drag ends with OnMouseUp firing too, so the click handler below must be
    -- able to tell "released after moving me" from "clicked me". Set here,
    -- consumed once by the next OnMouseUp.
    frame:SetScript("OnDragStart", function(self)
        if DB.settings.locked then return end
        self:StartMoving()
        self.wasDragging = true
        self.moving = true
    end)
    -- Fires even when a locked button refused the drag: saving then would undock it.
    frame:SetScript("OnDragStop", function(self)
        if not self.moving then return end
        self.moving = nil
        self:StopMovingOrSizing()
        savePosition()
        -- Toasts follow the dragged button.
        if #toasts > 0 then
            ns.Overlay:LayoutToasts()
        end
    end)

    -- Clicks go through OnMouseUp: the button is a Frame.
    frame:SetScript("OnMouseUp", function(self, button)
        -- Swallow the release that ends a drag: moving the button is not a click
        -- on it, and without this every reposition would also fire the action.
        if self.wasDragging then
            self.wasDragging = nil
            return
        end

        if button == "RightButton" then
            ns.Overlay:OpenMenu(self)
        elseif button == "LeftButton" and IsShiftKeyDown() then
            ns.Overlay:ClearHistory()
        elseif button == "LeftButton" then
            -- Not gated on `locked`: locking stops moving, not clicking.
            ns.Overlay:ToggleExport()
        end
    end)

    -- Hovering is the player looking at the errors, so the flash stops.
    frame:SetScript("OnEnter", function(self)
        if ns.Errors:Acknowledge() then Overlay.errCheckIn = 0 end
        showTooltip(self)
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local errWatch = CreateFrame("Frame", nil, frame)
    errWatch:SetScript("OnUpdate", function(_, elapsed)
        Overlay:UpdateErrorFlash(elapsed)
        Overlay:TickPanel(elapsed)
    end)
    Overlay.errWatch = errWatch

    hookQueueEye()
    self:RestorePosition()
    self:UpdateMouse()
end

-- ---------------------------------------------------------------------------
-- Re-dock on screen size, UI scale, each loading screen, and when Edit Mode
-- places the micro menu: on a slow login that comes after PLAYER_ENTERING_WORLD.
-- ---------------------------------------------------------------------------
local anchorWatcher = CreateFrame("Frame")
anchorWatcher:RegisterEvent("DISPLAY_SIZE_CHANGED")
anchorWatcher:RegisterEvent("UI_SCALE_CHANGED")
anchorWatcher:RegisterEvent("PLAYER_ENTERING_WORLD")
pcall(anchorWatcher.RegisterEvent, anchorWatcher, "EDIT_MODE_LAYOUTS_UPDATED")
anchorWatcher:SetScript("OnEvent", function(_, event)
    if event == "EDIT_MODE_LAYOUTS_UPDATED" then redock() else Overlay:RestorePosition() end
end)
