local ADDON, ns = ...

local panel  -- main config window (created lazily)
local widgets = {}

--==========================================================================
-- Small widget helpers
--==========================================================================
local function MakeHeader(parent, text, x, y)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    fs:SetPoint("TOPLEFT", x, y)
    fs:SetText(text)
    return fs
end

local function MakeCheck(parent, label, x, y, onClick)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    cb.text = cb:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    cb.text:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    cb.text:SetText(label)
    cb:SetScript("OnClick", function(self) onClick(self:GetChecked()) end)
    return cb
end

local function MakeSlider(parent, label, x, y, minV, maxV, step, onChange, width)
    local s = CreateFrame("Slider", nil, parent, "OptionsSliderTemplate")
    s:SetPoint("TOPLEFT", x, y)
    s:SetWidth(width or 350)
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    s:SetObeyStepOnDrag(true)
    s.Text:SetText(label)
    s.Low:SetText(tostring(minV))
    s.High:SetText(tostring(maxV))

    local decimals = step < 1
    local fmt = decimals and "%.2f" or "%d"
    s.decimals, s.fmt = decimals, fmt

    local function clean(v)
        if not decimals then v = math.floor(v + 0.5) end
        return v
    end

    -- Editable value box below the slider.
    local edit = CreateFrame("EditBox", nil, s, "InputBoxTemplate")
    edit:SetSize(64, 18)
    edit:SetPoint("TOP", s, "BOTTOM", 0, 2)
    edit:SetAutoFocus(false)
    edit:SetJustifyH("CENTER")
    edit:SetMaxLetters(9)
    s.edit = edit

    s:SetScript("OnValueChanged", function(self, value)
        value = clean(value)
        self.edit:SetText(string.format(fmt, value))
        if self._lock then return end
        onChange(value)
    end)

    edit:SetScript("OnEnterPressed", function(self)
        local v = tonumber(self:GetText())
        if v then
            if v < minV then v = minV elseif v > maxV then v = maxV end
            v = clean(v)
            s:SetValue(v)                       -- fires OnValueChanged if changed
            self:SetText(string.format(fmt, v))
            onChange(v)                         -- ensure apply even if value was unchanged
        else
            self:SetText(string.format(fmt, clean(s:GetValue())))
        end
        self:ClearFocus()
    end)
    edit:SetScript("OnEscapePressed", function(self)
        self:SetText(string.format(fmt, clean(s:GetValue())))
        self:ClearFocus()
    end)

    return s
end

local function SetSlider(s, value)
    s._lock = true
    s:SetValue(value)
    s._lock = false
    if not s.decimals then value = math.floor(value + 0.5) end
    s.edit:SetText(string.format(s.fmt, value))
end

local function MakeReset(parent, x, y, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(140, 22)
    b:SetPoint("TOPLEFT", x, y)
    b:SetText("Reset position")
    b:SetScript("OnClick", onClick)
    return b
end

--==========================================================================
-- Sound list (scrollable, each row has a play button)
--==========================================================================
local soundRows = {}

local function RefreshSoundRows()
    local sel = ns.DB and ns.DB.ghoul.soundName
    for _, row in ipairs(soundRows) do
        row.selected:SetShown(row.soundName == sel)
    end
end

local function BuildSoundList(parent, x, yTop, width, height)
    local scroll = CreateFrame("ScrollFrame", "DKBuffAlertSoundScroll", parent, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", x, yTop)
    scroll:SetSize(width, height)

    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(width, 1)
    scroll:SetScrollChild(content)

    local rowH = 22
    for i, snd in ipairs(ns.SOUNDS) do
        local row = CreateFrame("Button", nil, content)
        row:SetSize(width - 22, rowH)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * rowH)
        row.soundName = snd.name

        row.selected = row:CreateTexture(nil, "BACKGROUND")
        row.selected:SetAllPoints()
        row.selected:SetColorTexture(0.2, 0.5, 1, 0.35)
        row.selected:Hide()

        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.12)

        -- play button
        local play = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        play:SetSize(26, 18)
        play:SetPoint("LEFT", 2, 0)
        play:SetText("|cff00ff00>|r")
        play:SetScript("OnClick", function() ns.PlaySelected(snd) end)

        local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("LEFT", play, "RIGHT", 6, 0)
        fs:SetPoint("RIGHT", -4, 0)
        fs:SetJustifyH("LEFT")
        fs:SetText(snd.name)

        row:SetScript("OnClick", function()
            ns.DB.ghoul.soundName = snd.name
            RefreshSoundRows()
        end)

        soundRows[#soundRows + 1] = row
    end

    content:SetHeight(#ns.SOUNDS * rowH)
    return scroll
end

--==========================================================================
-- Build the config window
--==========================================================================
local function Build()
    panel = CreateFrame("Frame", "DKBuffAlertConfig", UIParent, "BasicFrameTemplateWithInset")
    panel:SetSize(770, 650)
    panel:SetPoint("CENTER")
    panel:SetFrameStrata("DIALOG")
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:SetClampedToScreen(true)
    table.insert(UISpecialFrames, "DKBuffAlertConfig") -- closes with Escape

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", 0, -5)
    title:SetText("DK Buff Alert")

    local LX = 18   -- left column
    local RX = 400  -- right column

    ----------------------------------------------------------------------
    -- Festering Scythe texture (left column)
    ----------------------------------------------------------------------
    MakeHeader(panel, "|cffff8040Festering Scythe|r texture", LX, -34)

    widgets.scytheEnable = MakeCheck(panel, "Enabled", LX, -58, function(v)
        ns.DB.scythe.enabled = v; ns.ApplyScythe()
    end)
    widgets.scytheLock = MakeCheck(panel, "Unlock (drag to move)", LX, -82, function(v)
        ns.DB.scythe.locked = not v; ns.ApplyScythe()
    end)
    widgets.width = MakeSlider(panel, "Width", LX, -122, 16, 600, 1, function(v)
        ns.DB.scythe.width = v; ns.ApplyScythe()
    end)
    widgets.height = MakeSlider(panel, "Height", LX, -166, 16, 600, 1, function(v)
        ns.DB.scythe.height = v; ns.ApplyScythe()
    end)
    widgets.alpha = MakeSlider(panel, "Opacity", LX, -210, 0, 1, 0.05, function(v)
        ns.DB.scythe.alpha = v; ns.ApplyScythe()
    end)
    widgets.x = MakeSlider(panel, "X offset", LX, -254, -900, 900, 1, function(v)
        ns.DB.scythe.x = v; ns.ApplyScythe()
    end)
    widgets.y = MakeSlider(panel, "Y offset", LX, -298, -900, 900, 1, function(v)
        ns.DB.scythe.y = v; ns.ApplyScythe()
    end)
    MakeReset(panel, LX, -332, function()
        local d, c = ns.defaults.scythe, ns.DB.scythe
        c.point, c.relPoint, c.x, c.y = d.point, d.relPoint, d.x, d.y
        ns.ApplyScythe(); ns.RefreshConfig()
    end)

    ----------------------------------------------------------------------
    -- Lesser Ghoul flashing icon (right column)
    ----------------------------------------------------------------------
    MakeHeader(panel, "|cff80ff80Lesser Ghoul|r flashing icon", RX, -34)

    widgets.giEnable = MakeCheck(panel, "Enabled", RX, -58, function(v)
        ns.DB.ghoulIcon.enabled = v; ns.ApplyGhoulIcon()
    end)
    widgets.giLock = MakeCheck(panel, "Unlock (drag to move)", RX, -82, function(v)
        ns.DB.ghoulIcon.locked = not v; ns.ApplyGhoulIcon()
    end)
    widgets.giSize = MakeSlider(panel, "Size", RX, -122, 16, 400, 1, function(v)
        ns.DB.ghoulIcon.size = v; ns.ApplyGhoulIcon()
    end)
    widgets.giAlpha = MakeSlider(panel, "Opacity", RX, -166, 0, 1, 0.05, function(v)
        ns.DB.ghoulIcon.alpha = v; ns.ApplyGhoulIcon()
    end)
    widgets.giX = MakeSlider(panel, "X offset", RX, -210, -900, 900, 1, function(v)
        ns.DB.ghoulIcon.x = v; ns.ApplyGhoulIcon()
    end)
    widgets.giY = MakeSlider(panel, "Y offset", RX, -254, -900, 900, 1, function(v)
        ns.DB.ghoulIcon.y = v; ns.ApplyGhoulIcon()
    end)
    widgets.giFlash = MakeSlider(panel, "Flash speed (s, lower = faster)", RX, -298, 0.1, 2, 0.05, function(v)
        ns.DB.ghoulIcon.flashDuration = v; ns.ApplyGhoulIcon()
    end)
    MakeReset(panel, RX, -332, function()
        local d, c = ns.defaults.ghoulIcon, ns.DB.ghoulIcon
        c.point, c.relPoint, c.x, c.y = d.point, d.relPoint, d.x, d.y
        ns.ApplyGhoulIcon(); ns.RefreshConfig()
    end)

    ----------------------------------------------------------------------
    -- Lesser Ghoul sound (full width, bottom)
    ----------------------------------------------------------------------
    MakeHeader(panel, "|cff80ff80Lesser Ghoul|r sound alert", LX, -374)

    widgets.ghoulEnable = MakeCheck(panel, "Enabled", LX, -396, function(v)
        ns.DB.ghoul.enabled = v; ns.RestartGhoul()
    end)
    widgets.interval = MakeSlider(panel, "Repeat every (seconds)", LX, -434, 1, 30, 0.5, function(v)
        ns.DB.ghoul.interval = v; ns.RestartGhoul()
    end)

    local soundLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    soundLabel:SetPoint("TOPLEFT", LX, -470)
    soundLabel:SetText("Alert sound (click to select, |cff00ff00>|r to preview):")

    BuildSoundList(panel, LX, -490, 360, 130)

    ----------------------------------------------------------------------
    -- Active in spec (right of the sound list)
    ----------------------------------------------------------------------
    MakeHeader(panel, "Active in spec", RX, -374)

    local SPECS = { { 1, "Blood" }, { 2, "Frost" }, { 3, "Unholy" } }
    widgets.specs = {}
    for n, e in ipairs(SPECS) do
        local idx, name = e[1], e[2]
        widgets.specs[idx] = MakeCheck(panel, name, RX, -396 - (n - 1) * 24, function(v)
            ns.DB.specs[idx] = v
            ns.UpdateAll()
        end)
    end

    panel:Hide()
end

--==========================================================================
-- Sync widgets to saved values
--==========================================================================
function ns.RefreshConfig()
    if not panel then return end

    local s = ns.DB.scythe
    widgets.scytheEnable:SetChecked(s.enabled)
    widgets.scytheLock:SetChecked(not s.locked)
    SetSlider(widgets.width, s.width, 1)
    SetSlider(widgets.height, s.height, 1)
    SetSlider(widgets.alpha, s.alpha, 0.05)
    SetSlider(widgets.x, s.x, 1)
    SetSlider(widgets.y, s.y, 1)

    local gi = ns.DB.ghoulIcon
    widgets.giEnable:SetChecked(gi.enabled)
    widgets.giLock:SetChecked(not gi.locked)
    SetSlider(widgets.giSize, gi.size, 1)
    SetSlider(widgets.giAlpha, gi.alpha, 0.05)
    SetSlider(widgets.giX, gi.x, 1)
    SetSlider(widgets.giY, gi.y, 1)
    SetSlider(widgets.giFlash, gi.flashDuration, 0.05)

    local g = ns.DB.ghoul
    widgets.ghoulEnable:SetChecked(g.enabled)
    SetSlider(widgets.interval, g.interval, 0.5)
    RefreshSoundRows()

    for idx, cb in pairs(widgets.specs) do
        cb:SetChecked(ns.DB.specs[idx] ~= false)
    end
end

function ns.ToggleConfig()
    if not panel then Build() end
    if panel:IsShown() then
        panel:Hide()
    else
        ns.RefreshConfig()
        panel:Show()
    end
end
