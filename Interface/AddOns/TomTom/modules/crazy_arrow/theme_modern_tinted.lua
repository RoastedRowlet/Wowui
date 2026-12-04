--[[--------------------------------------------------------------------------
--  TomTom by Cladhaire <cladhaire@gmail.com>
--
--  All Rights Reserved
----------------------------------------------------------------------------]]

local addonName, addon = ...

local L = addon.L

local IMAGE_PATH = "Interface\\AddOns\\TomTom\\Images\\Modern\\"
-- The modern colour sheets with the fill made grey. The fill layer is not
-- opaque at its edge, or when the arrow alpha is below 1, and the baked green
-- and red must not show through it.
local IMAGE_ARROW = IMAGE_PATH .. "ArrowNavNeutral"
local IMAGE_ARROW_UP = IMAGE_PATH .. "ArrowArrivalNeutral"
-- The fill sheets have the grid of the colour sheets at half the size. RGB is
-- the fill brightness divided by 0.62, alpha is the fill mask. See
-- scripts/arrow_art/README.md.
local IMAGE_FILL = IMAGE_PATH .. "ArrowNavFill"
local IMAGE_FILL_UP = IMAGE_PATH .. "ArrowArrivalFill"

local NAV_FRAMES = 9 * 12
local navSpriteConfig = {2304, 3072, 256, 256, 9, 12, nil, 0, 0}
local arrivalSpriteConfig = {2304, 3072, 256, 256, 9, 12, NAV_FRAMES}

local twopi = math.pi * 2

-- The colour changes with the sprite cell, not with the exact angle, so a
-- cell always has one colour, as in the baked sheet.
local function DirectionPercent(angle)
    local cell = math.floor(angle / twopi * NAV_FRAMES + 0.5) % NAV_FRAMES
    return 1 - math.min(cell, NAV_FRAMES - cell) / (NAV_FRAMES / 2)
end

local function NewTintedTheme(key, spec)
    local theme = {
        arrival_throttle = 0.016,
        navigation_throttle = 0.016,
        frame = 0,
        elapsedTime = 0,
        fillColor = {1, 1, 1},
        -- A hijacking addon sets this with SetCrazyArrowColor. It multiplies
        -- the whole arrow, as it does on the baked modern sheet.
        hijackColor = {1, 1, 1, 1},
    }

    function theme:ApplyFillColor()
        local f, h = self.fillColor, self.hijackColor
        self.fillTexture:SetVertexColor(f[1] * h[1], f[2] * h[2], f[3] * h[3], h[4])
    end

    function theme:SetFillColor(r, g, b)
        local f = self.fillColor
        if f[1] == r and f[2] == g and f[3] == b then
            return
        end
        f[1], f[2], f[3] = r, g, b
        self:ApplyFillColor()
    end

    function theme:SetCoords(left, right, top, bottom)
        self.arrowTexture:SetTexCoord(left, right, top, bottom)
        self.fillTexture:SetTexCoord(left, right, top, bottom)
    end

    function theme:ShowDirection(angle)
        self:SetCoords(self.navCoordResolver(angle))
        self:SetFillColor(addon:ColorGradient(DirectionPercent(angle), unpack(spec.gradient)))
    end

    function theme:ApplyTheme(button)
        button:SetHeight(80)
        button:SetWidth(80)

        if not self.arrowTexture then
            self.arrowTexture = button:CreateTexture("TomTomCrazyArrow" .. key .. "Arrow", "OVERLAY", nil, 0)
            self.fillTexture = button:CreateTexture("TomTomCrazyArrow" .. key .. "Fill", "OVERLAY", nil, 1)
        end

        self.arrowTexture:SetTexture(IMAGE_ARROW)
        self.arrowTexture:ClearAllPoints()
        self.arrowTexture:SetPoint("TOPLEFT", 0, 0)
        self.arrowTexture:SetPoint("BOTTOMRIGHT", 0, -10)
        self.arrowTexture:Show()

        self.fillTexture:SetTexture(IMAGE_FILL)
        self.fillTexture:ClearAllPoints()
        self.fillTexture:SetAllPoints(self.arrowTexture)
        self.fillTexture:Show()

        if not self.navCoordResolver then
            self.navCoordResolver = addon:GetSpriteRotateTexCoordsResolver(unpack(navSpriteConfig))
            self.arrivalCoordResolver = addon:GetSpriteAnimationTexCoordsResolver(unpack(arrivalSpriteConfig))
        end

        self:ShowDirection(0)
        self:ApplyFillColor()
    end

    function theme:RemoveTheme(button)
        self.arrowTexture:ClearAllPoints()
        self.arrowTexture:Hide()
        self.fillTexture:ClearAllPoints()
        self.fillTexture:Hide()
    end

    function theme:SwitchToArrivalArrow(button)
        self.arrowTexture:SetTexture(IMAGE_ARROW_UP)
        self.fillTexture:SetTexture(IMAGE_FILL_UP)
        self:SetFillColor(unpack(spec.arrival))
    end

    function theme:ArrivalArrow_OnUpdate(elapsed)
        self.elapsedTime = self.elapsedTime + elapsed
        if self.elapsedTime < self.arrival_throttle then
            return
        end
        local iterations = math.floor(self.elapsedTime / self.arrival_throttle)
        self.elapsedTime = 0

        local left, right, top, bottom, clampedFrame = self.arrivalCoordResolver(self.frame + iterations)
        self:SetCoords(left, right, top, bottom)
        self.frame = clampedFrame
    end

    function theme:SwitchToNavigationArrow(button)
        self.arrowTexture:SetTexture(IMAGE_ARROW)
        self.fillTexture:SetTexture(IMAGE_FILL)
        -- The next update must set the direction colour, or the arrival
        -- colour stays for one throttle period.
        self.elapsedTime = self.navigation_throttle
    end

    function theme:NavigationArrow_OnUpdate(elapsed, angle)
        self.elapsedTime = self.elapsedTime + elapsed
        if self.elapsedTime < self.navigation_throttle then
            return
        end
        self.elapsedTime = 0
        self:ShowDirection(angle)
    end

    -- A hijacking addon calls only this and SetColor. The baked sheet changes
    -- its colour with the direction, so the fill does too.
    function theme:SetDirection(angle)
        self:ShowDirection(angle)
    end

    function theme:SetColor(r, g, b, a)
        local h = self.hijackColor
        h[1], h[2], h[3], h[4] = r, g, b, a or 1
        self.arrowTexture:SetVertexColor(r, g, b, a)
        self:ApplyFillColor()
    end

    function theme:ResetColor()
        if self.arrowTexture then
            self:SetColor(1, 1, 1, 1)
        end
    end

    return theme
end

-- Vertex colours for the fill, bad (behind) to good (ahead), for
-- ColorGradient. The fill sheet stores the brightness divided by 0.62, so
-- (baked colour x 0.62) gives the original look, and 1 is brighter.
local PURPLE_GRADIENT = {
    0.620, 0.160, 0.300,
    0.700, 0.200, 0.620,
    0.620, 0.300, 0.900,
    0.560, 0.380, 1.000,
}

local PURPLE_ARRIVAL = {0.560, 0.380, 1.000}

addon.CrazyArrowThemeHandler:RegisterCrazyArrowTheme("modern-purple", L["Modern purple theme"],
    NewTintedTheme("ModernPurple", {gradient = PURPLE_GRADIENT, arrival = PURPLE_ARRIVAL}))
