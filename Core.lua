local ADDON, ns = ...

--==========================================================================
-- Tracked IDs
--
-- The Cooldown Manager reports a buff under an internal cooldownID and a
-- "display" spellID that can differ from the applied-aura id. So each buff is
-- matched by a SET of acceptable cooldownIDs and spellIDs (gathered from
-- "/dkba cdm" and the EQOL tooltips). Matching either is enough.
--==========================================================================
local SCYTHE_ID      = 455397   -- Festering Scythe (primary id, used for display/probes)
local GHOUL_ID       = 1254252  -- Lesser Ghoul (applied-aura id, used for display/probes)
local SCYTHE_TEXTURE = 801266   -- "Backlash Green" proc texture (fileDataID)

ns.SCYTHE_ID = SCYTHE_ID
ns.GHOUL_ID  = GHOUL_ID

local SCYTHE_MATCH = {
    name        = "Festering Scythe",
    spellIDs    = { [455397] = true },
    cooldownIDs = { [102748] = true },
}
local GHOUL_MATCH = {
    name        = "Lesser Ghoul",
    spellIDs    = { [1254252] = true, [1242998] = true, [137007] = true },
    cooldownIDs = { [141686] = true, [73542] = true },
}
ns.SCYTHE_MATCH = SCYTHE_MATCH
ns.GHOUL_MATCH  = GHOUL_MATCH

--==========================================================================
-- Saved-variable defaults
--==========================================================================
local defaults = {
    scythe = {
        enabled  = true,
        locked   = true,           -- false = edit mode (visible + draggable)
        width    = 256,
        height   = 128,
        alpha    = 1.0,
        point    = "CENTER",
        relPoint = "CENTER",
        x        = 0,
        y        = 170,
    },
    ghoul = {
        enabled   = true,
        interval  = 5,             -- seconds between repeats
        soundName = "Ready Check", -- selected sound (matched by name)
    },
    -- Which DK specs run the alerts (spec index: 1=Blood, 2=Frost, 3=Unholy)
    specs = { [1] = true, [2] = true, [3] = true },
    ghoulIcon = {
        enabled       = true,
        locked        = true,      -- false = edit mode (visible + draggable)
        size          = 64,
        alpha         = 1.0,
        point         = "CENTER",
        relPoint      = "CENTER",
        x             = 0,
        y             = 0,
        flashDuration = 0.5,       -- half-cycle of the flash, in seconds
    },
}
ns.defaults = defaults

local function CopyDefaults(src, dst)
    if type(dst) ~= "table" then dst = {} end
    for k, v in pairs(src) do
        if type(v) == "table" then
            dst[k] = CopyDefaults(v, dst[k])
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
    return dst
end

--==========================================================================
-- Sound list (built-in SoundKits + optional LibSharedMedia packs)
--==========================================================================
local function BuildSounds()
    local list = {}
    local function add(name, id, file)
        list[#list + 1] = { name = name, id = id, file = file }
    end

    -- Built-in alert sounds (only added if the SoundKit exists on this client)
    local builtins = {
        { "Ready Check",   "READY_CHECK" },
        { "Raid Warning",  "RAID_WARNING" },
        { "Alarm Clock",   "ALARM_CLOCK_WARNING_3" },
        { "Map Ping",      "MAP_PING" },
        { "Level Up",      "LEVELUP" },
        { "Murloc Aggro",  "MURLOC_AGGRO" },
        { "Bell Toll",     "BELLTOLLALLIANCE" },
        { "PvP Queue",     "PVPTHROUGHQUEUE" },
        { "Auction Open",  "AUCTION_WINDOW_OPEN" },
    }
    for _, e in ipairs(builtins) do
        local id = SOUNDKIT and SOUNDKIT[e[2]]
        if id then add(e[1], id, nil) end
    end

    -- Optional: pull every sound from installed LibSharedMedia packs
    if LibStub then
        local LSM = LibStub("LibSharedMedia-3.0", true)
        if LSM then
            local names = LSM:List("sound")
            if names then
                for _, name in ipairs(names) do
                    local path = LSM:Fetch("sound", name, true)
                    if path then add("LSM: " .. name, nil, path) end
                end
            end
        end
    end

    return list
end

--==========================================================================
-- Sound playback helpers
--==========================================================================
function ns.GetSelectedSound()
    local want = ns.DB and ns.DB.ghoul.soundName
    if ns.SOUNDS then
        for _, s in ipairs(ns.SOUNDS) do
            if s.name == want then return s end
        end
        return ns.SOUNDS[1]
    end
end

function ns.PlaySelected(s)
    s = s or ns.GetSelectedSound()
    if not s then return end
    if s.file then
        PlaySoundFile(s.file, "Master")
    elseif s.id then
        PlaySound(s.id, "Master")
    end
end

--==========================================================================
-- Aura detection (Midnight 12.0 "secret value" safe)
--
-- In 12.0 live aura fields (spellId, name, applications) are "secret": addons
-- may DISPLAY them but may NOT compare them, and C_UnitAuras.GetUnitAuraBySpellID
-- returns nil for these combat buffs. So we read the buff state from Blizzard's
-- Cooldown Manager instead, which resolves the auras in secure code:
--   * GetCooldownViewerCooldownInfo(cooldownID).spellID is non-secret config
--     data, so we CAN match it to our tracked id.
--   * the live item frame carries a non-secret .auraInstanceID while the buff
--     is active; we confirm it's still live via GetAuraDataByAuraInstanceID.
--
-- Requirement: the buff must be present in the Cooldown Manager (Edit Mode ->
-- Cooldown Manager -> Tracked Buffs/Bars). Use "/dkba cdm" to list what's there.
--==========================================================================
local issecretvalue = _G.issecretvalue
local BUFF_VIEWERS = {
    "BuffIconCooldownViewer",
    "BuffBarCooldownViewer",
    "EssentialCooldownViewer",
    "UtilityCooldownViewer",
}

local function GetItemCooldownID(item)
    local cdID = item.cooldownID
    if not cdID and item.GetCooldownID then
        local ok, id = pcall(item.GetCooldownID, item)
        if ok then cdID = id end
    end
    return cdID
end

-- Walk every tracked-buff item; call fn(item, cdID, spellID, overrideSpellID).
-- fn may return a non-nil value to stop early (that value is returned).
local function ForEachTrackedBuff(fn)
    if not (C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCooldownInfo) then
        return nil
    end
    for _, vname in ipairs(BUFF_VIEWERS) do
        local viewer = _G[vname]
        if viewer and viewer.GetItemFrames then
            local ok, items = pcall(viewer.GetItemFrames, viewer)
            if ok and type(items) == "table" then
                for _, item in ipairs(items) do
                    local cdID = GetItemCooldownID(item)
                    if cdID then
                        local info = C_CooldownViewer.GetCooldownViewerCooldownInfo(cdID)
                        if info then
                            local result = fn(item, cdID, info.spellID, info.overrideSpellID)
                            if result ~= nil then return result end
                        end
                    end
                end
            end
        end
    end
    return nil
end
ns.ForEachTrackedBuff = ForEachTrackedBuff

-- True/false if the buff (matched by cooldownID or spellID set) is active in the
-- Cooldown Manager, nil if no matching item is enumerated. A tracked-buff item
-- only carries an .auraInstanceID while the buff is active (the buff viewers only
-- enumerate active buffs), so that field is the reliable active signal -- the
-- same check "/dkba cdm" uses. We deliberately do NOT call
-- GetAuraDataByAuraInstanceID: it returned nil for some live buffs (false negs).
local function CooldownViewerActive(match)
    return ForEachTrackedBuff(function(item, cdID, sid, ov)
        local hit = (cdID and match.cooldownIDs[cdID])
            or (sid and match.spellIDs[sid])
            or (ov and match.spellIDs[ov])
        if hit then
            return (item.auraInstanceID ~= nil) and true or false
        end
    end)
end

local function PlayerHasAura(match)
    -- Primary: Blizzard Cooldown Manager (secure resolution).
    local cdm = CooldownViewerActive(match)
    if cdm ~= nil then
        return cdm
    end
    -- Fallback for non-secret auras: engine-side spellID match.
    if C_UnitAuras and C_UnitAuras.GetUnitAuraBySpellID then
        for sid in pairs(match.spellIDs) do
            local ok, aura = pcall(C_UnitAuras.GetUnitAuraBySpellID, "player", sid)
            if ok and aura ~= nil then return true end
        end
    end
    return false
end
ns.PlayerHasAura = PlayerHasAura

-- True if the alerts should run for the player's current spec.
function ns.SpecActive()
    local i = GetSpecialization and GetSpecialization()
    if not i then return true end          -- unknown spec -> don't block
    return ns.DB.specs[i] ~= false
end

--==========================================================================
-- Festering Scythe alert texture
--==========================================================================
local scytheFrame = CreateFrame("Frame", "DKBuffAlertScytheFrame", UIParent)
scytheFrame:SetFrameStrata("HIGH")
scytheFrame:SetMovable(true)
scytheFrame:RegisterForDrag("LeftButton")
scytheFrame:Hide()
ns.scytheFrame = scytheFrame

local tex = scytheFrame:CreateTexture(nil, "ARTWORK")
tex:SetAllPoints(scytheFrame)
tex:SetTexture(SCYTHE_TEXTURE)

-- Edit-mode helpers (green tint + label so it can be found/dragged when invisible)
local editBG = scytheFrame:CreateTexture(nil, "BACKGROUND")
editBG:SetAllPoints(scytheFrame)
editBG:SetColorTexture(0, 1, 0, 0.20)
editBG:Hide()

local editLabel = scytheFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
editLabel:SetPoint("CENTER", scytheFrame, "CENTER", 0, 0)
editLabel:SetText("Festering Scythe\n(drag to move)")
editLabel:Hide()

scytheFrame:SetScript("OnDragStart", function(self)
    if not ns.DB.scythe.locked then self:StartMoving() end
end)
scytheFrame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    local c = ns.DB.scythe
    c.point, c.relPoint, c.x, c.y = point, relPoint, x, y
    if ns.RefreshConfig then ns.RefreshConfig() end
end)

function ns.ApplyScythe()
    local c = ns.DB.scythe
    scytheFrame:SetSize(c.width, c.height)
    scytheFrame:ClearAllPoints()
    scytheFrame:SetPoint(c.point, UIParent, c.relPoint, c.x, c.y)
    scytheFrame:SetAlpha(c.alpha)

    local editing = not c.locked
    scytheFrame:EnableMouse(editing)
    editBG:SetShown(editing)
    editLabel:SetShown(editing)
    ns.UpdateScythe()
end

-- Force-show the texture (with a visible box) and play the sound for 5s,
-- regardless of combat/buff. Used by "/dkba test" to verify rendering/audio.
function ns.RunTest()
    editBG:Show()           -- green box so the frame is visible even if art is blank
    editLabel:Show()
    scytheFrame:SetAlpha(1)
    scytheFrame:Show()
    ns.PlaySelected()
    C_Timer.After(5, function()
        editBG:Hide()
        editLabel:Hide()
        ns.ApplyScythe()    -- restore normal alpha + visibility rules
    end)
end

function ns.UpdateScythe()
    local c = ns.DB.scythe
    if not c.enabled then
        if c.locked then scytheFrame:Hide() end
        return
    end
    if not c.locked then
        scytheFrame:Show() -- edit mode: always visible
        return
    end
    if not ns.SpecActive() then scytheFrame:Hide(); return end
    local missing = not PlayerHasAura(SCYTHE_MATCH)
    if UnitAffectingCombat("player") and missing then
        scytheFrame:Show()
    else
        scytheFrame:Hide()
    end
end

--==========================================================================
-- Lesser Ghoul flashing alert icon
--==========================================================================
local GHOUL_ICON_SPELL = 1254252  -- use this spell's icon for the texture

local ghoulIconFrame = CreateFrame("Frame", "DKBuffAlertGhoulIconFrame", UIParent)
ghoulIconFrame:SetFrameStrata("HIGH")
ghoulIconFrame:SetMovable(true)
ghoulIconFrame:RegisterForDrag("LeftButton")
ghoulIconFrame:Hide()
ns.ghoulIconFrame = ghoulIconFrame

local ghoulIconTex = ghoulIconFrame:CreateTexture(nil, "ARTWORK")
ghoulIconTex:SetAllPoints(ghoulIconFrame)
ghoulIconTex:SetTexCoord(0.07, 0.93, 0.07, 0.93)  -- trim default icon border

local ghoulEditBG = ghoulIconFrame:CreateTexture(nil, "BACKGROUND")
ghoulEditBG:SetAllPoints(ghoulIconFrame)
ghoulEditBG:SetColorTexture(0, 1, 0, 0.20)
ghoulEditBG:Hide()

local ghoulEditLabel = ghoulIconFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
ghoulEditLabel:SetPoint("TOP", ghoulIconFrame, "BOTTOM", 0, -2)
ghoulEditLabel:SetText("Lesser Ghoul\n(drag to move)")
ghoulEditLabel:Hide()

-- Looping flash animation (alpha pulse).
local ghoulFlash = ghoulIconFrame:CreateAnimationGroup()
ghoulFlash:SetLooping("REPEAT")
local flashOut = ghoulFlash:CreateAnimation("Alpha")
flashOut:SetOrder(1)
local flashIn = ghoulFlash:CreateAnimation("Alpha")
flashIn:SetOrder(2)

local function ConfigureFlash()
    local c = ns.DB.ghoulIcon
    local hi, lo = c.alpha, 0.15
    flashOut:SetFromAlpha(hi); flashOut:SetToAlpha(lo); flashOut:SetDuration(c.flashDuration)
    flashIn:SetFromAlpha(lo);  flashIn:SetToAlpha(hi);  flashIn:SetDuration(c.flashDuration)
end

local function ShowGhoulIcon(flash)
    ghoulIconFrame:Show()
    if flash then
        if not ghoulFlash:IsPlaying() then ghoulFlash:Play() end
    else
        ghoulFlash:Stop()
        ghoulIconFrame:SetAlpha(ns.DB.ghoulIcon.alpha)
    end
end

local function HideGhoulIcon()
    ghoulFlash:Stop()
    ghoulIconFrame:Hide()
end

ghoulIconFrame:SetScript("OnDragStart", function(self)
    if not ns.DB.ghoulIcon.locked then self:StartMoving() end
end)
ghoulIconFrame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    local c = ns.DB.ghoulIcon
    c.point, c.relPoint, c.x, c.y = point, relPoint, x, y
    if ns.RefreshConfig then ns.RefreshConfig() end
end)

function ns.ApplyGhoulIcon()
    local c = ns.DB.ghoulIcon
    ghoulIconTex:SetTexture(C_Spell.GetSpellTexture(GHOUL_ICON_SPELL) or 134400)
    ghoulIconFrame:SetSize(c.size, c.size)
    ghoulIconFrame:ClearAllPoints()
    ghoulIconFrame:SetPoint(c.point, UIParent, c.relPoint, c.x, c.y)
    ghoulIconFrame:SetAlpha(c.alpha)
    ConfigureFlash()

    local editing = not c.locked
    ghoulIconFrame:EnableMouse(editing)
    ghoulEditBG:SetShown(editing)
    ghoulEditLabel:SetShown(editing)
    ns.UpdateGhoulIcon()
end

function ns.UpdateGhoulIcon()
    local c = ns.DB.ghoulIcon
    if not c.enabled then
        if c.locked then HideGhoulIcon() end
        return
    end
    if not c.locked then
        ShowGhoulIcon(false)  -- edit mode: steady so it's easy to position
        return
    end
    if not ns.SpecActive() then HideGhoulIcon(); return end
    local missing = not PlayerHasAura(GHOUL_MATCH)
    if UnitAffectingCombat("player") and missing then
        ShowGhoulIcon(true)   -- flashing alert
    else
        HideGhoulIcon()
    end
end

--==========================================================================
-- Lesser Ghoul missing-buff repeating sound
--==========================================================================
local ghoulTicker

local function StopGhoulTicker()
    if ghoulTicker then
        ghoulTicker:Cancel()
        ghoulTicker = nil
    end
end

function ns.UpdateGhoul()
    local c = ns.DB.ghoul
    local active = c.enabled
        and ns.SpecActive()
        and UnitAffectingCombat("player")
        and (not PlayerHasAura(GHOUL_MATCH))

    if active then
        if not ghoulTicker then
            ns.PlaySelected()                              -- fire immediately
            ghoulTicker = C_Timer.NewTicker(c.interval, function()
                ns.PlaySelected()
            end)
        end
    else
        StopGhoulTicker()
    end
end

-- Restart the ticker so a new interval takes effect right away.
function ns.RestartGhoul()
    StopGhoulTicker()
    ns.UpdateGhoul()
end

--==========================================================================
-- Master update + event driver
--==========================================================================
function ns.UpdateAll()
    ns.UpdateScythe()
    ns.UpdateGhoul()
    ns.UpdateGhoulIcon()
end

local driver = CreateFrame("Frame")
driver:RegisterEvent("PLAYER_LOGIN")
driver:RegisterEvent("PLAYER_ENTERING_WORLD")
driver:RegisterEvent("PLAYER_REGEN_DISABLED")
driver:RegisterEvent("PLAYER_REGEN_ENABLED")
driver:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
driver:RegisterUnitEvent("UNIT_AURA", "player")

-- Throttled poll while in combat.
--
-- Event-only detection lags: the Blizzard Cooldown Manager updates the tracked
-- item's .auraInstanceID inside its OWN UNIT_AURA handler, which may run AFTER
-- ours. So reading the buff state synchronously at UNIT_AURA time can see a
-- stale value (buff already up/down but the field not yet refreshed), leaving
-- the texture lingering for ~1s until the next event re-evaluates. Polling the
-- (cheap) Cooldown Manager every POLL_INTERVAL while in combat closes that gap.
local POLL_INTERVAL = 0.05
local pollAccum = 0
local function OnPollUpdate(self, elapsed)
    pollAccum = pollAccum + elapsed
    if pollAccum < POLL_INTERVAL then return end
    pollAccum = 0
    if ns.DB then ns.UpdateAll() end
end

driver:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        DKBuffAlertDB = CopyDefaults(defaults, DKBuffAlertDB)
        ns.DB = DKBuffAlertDB
        ns.SOUNDS = BuildSounds()

        -- Make sure the saved sound still exists; fall back to the first.
        if not ns.GetSelectedSound() and ns.SOUNDS[1] then
            ns.DB.ghoul.soundName = ns.SOUNDS[1].name
        end

        ns.ApplyScythe()
        ns.ApplyGhoulIcon()
        print("|cff00ff00DK Buff Alert|r loaded. Type |cffffff00/dkba|r to configure.")
    else
        if ns.DB then ns.UpdateAll() end
    end

    -- Run the poll only while in combat (when alerts can show); idle out of it.
    if event ~= "PLAYER_LOGIN" then
        if UnitAffectingCombat("player") then
            pollAccum = 0
            self:SetScript("OnUpdate", OnPollUpdate)
        else
            self:SetScript("OnUpdate", nil)
        end
    end
end)

--==========================================================================
-- Slash command
--==========================================================================
SLASH_DKBUFFALERT1 = "/dkba"
SLASH_DKBUFFALERT2 = "/dkbuffalert"

-- Live probe: which aura API can actually see a given spellID right now?
local function ProbeOne(label, fn, ...)
    if type(fn) ~= "function" then
        print("  " .. label .. ": |cff999999absent (no such API)|r")
        return
    end
    local res = { pcall(fn, ...) }
    if not res[1] then
        print("  " .. label .. ": |cffff0000ERROR|r " .. tostring(res[2]))
        return
    end
    local aura = res[2]
    if aura == nil then
        print("  " .. label .. ": nil")
    else
        local secret = _G.issecretvalue and _G.issecretvalue(aura)
        print("  " .. label .. ": |cff00ff00FOUND|r (type=" .. type(aura) .. ", secret=" .. tostring(secret) .. ")")
    end
end

local function ProbeAPI(id)
    print("|cff00ff00== probe spellID " .. id .. " ==|r")
    ProbeOne("C_UnitAuras.GetUnitAuraBySpellID", C_UnitAuras and C_UnitAuras.GetUnitAuraBySpellID, "player", id)
    ProbeOne("C_UnitAuras.GetPlayerAuraBySpellID", C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID, id)
    ProbeOne("AuraUtil.FindAuraBySpellID", AuraUtil and AuraUtil.FindAuraBySpellID, id, "player", "HELPFUL")
    ProbeOne("C_UnitAuras.GetAuraDataBySpellName", C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName, "player", tostring(C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id) or ""), "HELPFUL")
end

local function PrintStatus()
    local DB = ns.DB
    if not DB then
        print("|cff00ff00DK Buff Alert|r: not loaded yet (try after login).")
        return
    end
    local sc = ns.PlayerHasAura(ns.SCYTHE_MATCH)
    local gh = ns.PlayerHasAura(ns.GHOUL_MATCH)
    local combat = UnitAffectingCombat("player") and "YES" or "no"

    print("|cff00ff00== DK Buff Alert status ==|r")
    print("In combat: " .. combat
        .. " | Scythe enabled: " .. tostring(DB.scythe.enabled)
        .. " | unlocked/edit: " .. tostring(not DB.scythe.locked)
        .. " | Ghoul enabled: " .. tostring(DB.ghoul.enabled))

    if sc then
        print("Festering Scythe (" .. ns.SCYTHE_ID .. "): |cff00ff00FOUND|r  ->  texture HIDDEN")
    else
        print("Festering Scythe (" .. ns.SCYTHE_ID .. "): |cffff0000MISSING|r  ->  texture SHOWS in combat")
    end

    if gh then
        print("Lesser Ghoul (" .. ns.GHOUL_ID .. "): |cff00ff00FOUND|r  ->  sound OFF")
    else
        print("Lesser Ghoul (" .. ns.GHOUL_ID .. "): |cffff0000MISSING|r  ->  sound PLAYS in combat")
    end
end

SlashCmdList.DKBUFFALERT = function(msg)
    msg = (msg or ""):lower():gsub("%s+", "")
    if msg == "debug" then
        print("|cff00ff00DK Buff Alert|r — your current buffs (name | id | stacks):")
        AuraUtil.ForEachAura("player", "HELPFUL", nil, function(a)
            print(string.format("  %s | %d | %d", a.name or "?", a.spellId or 0, a.applications or 0))
        end, true)
        PrintStatus() -- printed last so it stays at the bottom of chat
        return
    elseif msg == "status" then
        PrintStatus()
        return
    elseif msg == "api" then
        ProbeAPI(ns.SCYTHE_ID)
        ProbeAPI(ns.GHOUL_ID)
        return
    elseif msg == "cdm" then
        print("|cff00ff00DK Buff Alert|r — buff-viewer dump (cd | sid | override | auraInstanceID | shown):")
        if not (C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCooldownInfo) then
            print("  |cffff0000Cooldown Manager API unavailable.|r")
            return
        end
        for _, vname in ipairs({ "BuffIconCooldownViewer", "BuffBarCooldownViewer" }) do
            local viewer = _G[vname]
            if viewer and viewer.GetItemFrames then
                local ok, items = pcall(viewer.GetItemFrames, viewer)
                print("|cffffff00[" .. vname .. "]|r items=" .. ((ok and items) and #items or 0))
                if ok and items then
                    for _, item in ipairs(items) do
                        local cdID = item.cooldownID
                        if not cdID and item.GetCooldownID then
                            local o, id = pcall(item.GetCooldownID, item); if o then cdID = id end
                        end
                        local sid, ov = "?", "?"
                        if cdID then
                            local info = C_CooldownViewer.GetCooldownViewerCooldownInfo(cdID)
                            if info then sid = tostring(info.spellID); ov = tostring(info.overrideSpellID) end
                        end
                        local name = "?"
                        local nsid = tonumber(sid)
                        if nsid and C_Spell and C_Spell.GetSpellName then
                            name = C_Spell.GetSpellName(nsid) or "?"
                        end
                        print(string.format("  %s | %s (%s) | ov=%s | aIID=%s | shown=%s",
                            tostring(cdID), name, sid, ov, tostring(item.auraInstanceID),
                            tostring(item.IsShown and item:IsShown())))
                    end
                end
            else
                print("|cffffff00[" .. vname .. "]|r not loaded")
            end
        end
        return
    elseif msg == "test" then
        print("|cff00ff00DK Buff Alert|r: forcing texture + sound for 5s (ignores combat/buff).")
        print("  - See a GREEN BOX but no proc art? -> texture ID 801266 is the problem.")
        print("  - Hear nothing? -> the selected sound is the problem.")
        ns.RunTest()
        return
    end
    if ns.ToggleConfig then ns.ToggleConfig() end
end
