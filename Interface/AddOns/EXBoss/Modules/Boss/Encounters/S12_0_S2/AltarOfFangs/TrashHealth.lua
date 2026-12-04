---@diagnostic disable: undefined-global
-- 毒牙祭坛专用生产者。身份与战斗条件仅消费小怪 State，不自行推理 NPC。
local NPC_IDS = {
    [263112] = true,
}
local INSTANCE_ID = 2993
local REFRESH_INTERVAL = .33
-- 不主动打人的小怪（活体毒液）战斗标记会一会儿有一会儿没有；已显示的条要连续这么久不在战斗才拿掉，否则条会一直闪。
local LEAVE_COMBAT_GRACE = 2
local OWNER = "ExBoss.AltarOfFangs.TrashHealth"
local Tools = _G.ExwindTools
local State = ExBoss.Trash.State
local Display = ExBoss.UI.DungeonExtras
local L = ExBoss.L
local tracked, dirty = {}, {}
local timer, running
local generation = 0

local function Allowed()
    return Tools.State.InstanceID == INSTANCE_ID and Display:IsEnabled("altarTrashHealth")
        and not Display:IsWorldEditing()
end
-- 还活着、还在：死了、姓名板没了、换了只怪都不算。
local function Alive(row)
    return row and row.active == true and row.exists == true
        and row.deadAt == nil and NPC_IDS[row.npcID] == true
end
local function Matches(row)
    return Alive(row) and row.inCombat == true
end
-- 已显示的条：只是这一刻不在战斗，先留着。
local function Keeps(unit, row)
    local existing = tracked[unit]
    return existing ~= nil and Alive(row) and existing.addedAt == row.addedAt and existing.npcID == row.npcID
end
local function Remove(unit)
    dirty[unit] = nil
    if tracked[unit] then
        Display:RemoveHealth(unit)
        tracked[unit] = nil
    end
    if not next(dirty) and timer then timer:Cancel(); timer = nil end
end
-- 不在战斗开始计时；到点还不在战斗才拿掉，期间回到战斗就作废。
local function WatchLeave(unit)
    local existing = tracked[unit]
    if not existing or existing.leaving then return end
    existing.leaving = true
    local currentGeneration = generation
    C_Timer.After(LEAVE_COMBAT_GRACE, function()
        if currentGeneration ~= generation or tracked[unit] ~= existing then return end
        existing.leaving = nil
        if not Matches(State.GetUnit(unit)) then Remove(unit) end
    end)
end
local function Refresh(unit)
    local row = State.GetUnit(unit)
    if not running or not Alive(row) or not UnitExists(row.unit) or UnitIsDeadOrGhost(row.unit) then
        Remove(unit)
        return
    end
    if row.inCombat ~= true then WatchLeave(unit) end
    Display:UpdateHealth(unit, row.unit, row.lastResolvedName or L["小怪"])
end
local function Schedule(unit)
    dirty[unit] = true
    if timer then return end
    local currentGeneration = generation
    timer = C_Timer.NewTimer(REFRESH_INTERVAL, function()
        timer = nil
        if currentGeneration ~= generation or not running then return end
        local batch = dirty
        dirty = {}
        for token in pairs(batch) do Refresh(token) end
    end)
end
local function ReconcileUnit(unit)
    local row = State.GetUnit(unit)
    if not Matches(row) then
        if Keeps(unit, row) then WatchLeave(unit); Schedule(unit) else Remove(unit) end
        return
    end
    local existing = tracked[unit]
    if not existing or existing.addedAt ~= row.addedAt or existing.npcID ~= row.npcID then
        Remove(unit)
        tracked[unit] = { addedAt = row.addedAt, npcID = row.npcID }
        Refresh(unit) -- 新出现/身份变化立即显示，后续血量事件组批。
    else
        Schedule(unit)
    end
end
local function Stop()
    running = false
    generation = generation + 1
    if timer then timer:Cancel(); timer = nil end
    wipe(dirty)
    wipe(tracked)
    Tools:UnregisterEvent("UNIT_HEALTH", OWNER)
    Tools:UnregisterEvent("UNIT_MAXHEALTH", OWNER)
    Display:ClearHealth()
end
local function OnHealth(_, unit)
    if not tracked[unit] then return end
    if not Alive(State.GetUnit(unit)) or UnitIsDeadOrGhost(unit) then Remove(unit); return end
    Schedule(unit)
end
local function Reconcile()
    if not Allowed() then Stop(); return end
    if not running then
        running = true
        Tools:RegisterEvent("UNIT_HEALTH", OWNER, OnHealth)
        Tools:RegisterEvent("UNIT_MAXHEALTH", OWNER, OnHealth)
    end
    for unit in pairs(tracked) do
        local row = State.GetUnit(unit)
        if not Matches(row) then
            if Keeps(unit, row) then WatchLeave(unit) else Remove(unit) end
        end
    end
    for unit in pairs(State.GetUnits()) do ReconcileUnit(unit) end
end
Tools:RegisterEvent("EXBOSS_TRASH_STATE_CHANGED", OWNER, function(_, unit)
    if not running then return end
    if unit then ReconcileUnit(unit) else Stop(); Reconcile() end
end)
Tools:RegisterEvent("EXBOSS_DUNGEON_EXTRAS_CHANGED", OWNER, Reconcile)
Tools:WatchState("InstanceID", OWNER, Reconcile)
Tools:RegisterEvent("PLAYER_ENTERING_WORLD", OWNER, Reconcile)
Reconcile()
