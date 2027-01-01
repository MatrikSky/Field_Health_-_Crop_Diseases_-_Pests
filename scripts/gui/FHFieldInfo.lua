-- Field Health: a box of its own among the info boxes of the HUD (like
-- Precision Farming and other mods), with threats, risks and protection of the
-- field the player stands on. Every line holds one short piece of
-- information, because the box cuts long lines off. The field info box of the
-- game only gets the area and expected harvest of the crop's part.
FHFieldInfo = {}

FHFieldInfo.SEVERITY = {"fh_severity_low", "fh_severity_medium", "fh_severity_high"}
-- shown risk level by multiplier
FHFieldInfo.RISK_LEVELS = {
    {upTo = 0.85, text = "fh_risk_low"},
    {upTo = 1.25, text = "fh_risk_normal"},
    {upTo = 2.0, text = "fh_risk_elevated"},
    {upTo = math.huge, text = "fh_risk_high"}
}
-- the main cause is shown above this multiplier
FHFieldInfo.CAUSE_FROM = 1.25

FHFieldInfo.LABELS = {
    disease = {threat = "fh_hud_disease", risk = "fh_hud_diseaseRisk", protection = "fh_hud_diseaseProtection", hint = "fh_hint_fungicide"},
    pest = {threat = "fh_hud_pest", risk = "fh_hud_pestRisk", protection = "fh_hud_pestProtection", hint = "fh_hint_insecticide"}
}

-- Whether anything of the mod is shown in the info boxes: a setting of the
-- admin, and a choice of each player.
function FHFieldInfo.isShown()
    return FHSettings.isOn("enabled") and FHSettings.isOn("fieldInfo") and FHTips:getHudStyle() ~= "off"
end

-- Whether the season crop of a field grows at a point.
local function isSeasonCropAt(entry, x, z)
    local desc = entry ~= nil and entry.cropActive and FHUtil.getFruitDesc(entry.cropFruitName) or nil
    return desc ~= nil and desc.index ~= nil and FHRisk.isCropAt(x, z, desc.index) == true
end

-- Entry and field at a point (without one where the player is). The outline
-- of a field stays when a player builds on a part of it, so there must be
-- field ground or the crop as well: on the farmyard there is nothing to tell.
local function entryAtPlayer(x, z)
    if FHSimulation.fields == nil then
        return nil, nil
    end
    if x == nil or z == nil then
        local _
        x, _, z = FHUtil.getPlayerPosition()
    end
    local field = FHUtil.getFieldAt(x, z)
    local entry = FHSimulation:getEntry(FHUtil.getFieldId(field))
    if FHUtil.isFieldGround(x, z) == false then
        if not isSeasonCropAt(entry, x, z) then
            return nil, nil
        elseif not FHFieldInfo.groundNoted then
            FHFieldInfo.groundNoted = true
            FHUtil.log("The game finds no field ground under the crop of field %s; the crop decides where the field info box is shown", FHUtil.getFieldLabel(FHUtil.getFieldId(field)))
        end
    end
    return entry, field
end

-- What decides about the box at a point, for the console.
function FHFieldInfo:describe(x, z)
    local field = FHUtil.getFieldAt(x, z)
    local entry = FHSimulation:getEntry(FHUtil.getFieldId(field))
    return string.format("field info box: on=%s (%s), asked for by the game=%s, field=%s, field ground=%s, season crop here=%s, lines=%d",
        tostring(FHFieldInfo.isShown()), FHTips:getHudStyle(), tostring(self.isAsked == true), tostring(FHUtil.getFieldId(field)),
        tostring(FHUtil.isFieldGround(x, z)), tostring(isSeasonCropAt(entry, x, z)), #self:getLines(x, z, FHTips:getHudStyle()))
end

function FHFieldInfo.riskText(multiplier)
    for _, level in ipairs(FHFieldInfo.RISK_LEVELS) do
        if (multiplier or 1) <= level.upTo then
            return FHUtil.text(level.text)
        end
    end
    return ""
end

-- e.g. "Septoria (medium)"
function FHFieldInfo.threatText(entry, category)
    local threat = FHSimulation:getActiveThreat(entry, category)
    if threat == nil then
        return nil
    end
    local state = FHUtil.clamp(entry[FHSimulation.SLOT[category].state] or 1, 1, FHThreats.MAX_SEVERITY)
    return string.format("%s (%s)", FHThreats.shortName(threat), FHUtil.text(FHFieldInfo.SEVERITY[state]))
end

-- Threats, risks and protection. style: FHTips:getHudStyle(), the short box
-- leaves out the risks and the destroyed crop.
function FHFieldInfo:addThreatLines(box, entry, field, style)
    -- nothing to tell about grass and other crops without threats
    if entry == nil or not entry.cropActive or not FHThreats.canGetThreats(entry.cropFruitName) then
        return
    end

    -- kinds of threats switched off in the settings or unknown to the crop are left out
    local categories = {}
    for _, category in ipairs(FHThreats.CATEGORIES) do
        if FHSimulation.needsProtection(entry, category) then
            categories[#categories + 1] = category
        end
    end
    if #categories == 0 then
        return
    end

    local anyThreat = false
    for _, category in ipairs(categories) do
        local text = FHFieldInfo.threatText(entry, category)
        if text ~= nil then
            anyThreat = true
            box:addLine(FHUtil.text(FHFieldInfo.LABELS[category].threat), text)
        end
    end
    if not anyThreat then
        box:addLine(FHUtil.text("fh_hud_threats"), FHUtil.text("fh_hud_none"))
    end
    if style ~= "short" then
        self:addDamageLine(box, entry, field)
    end

    if style ~= "short" and FHSettings.isOn("fieldInfoRisk") then
        for _, category in ipairs(categories) do
            local slot = FHSimulation.SLOT[category]
            local risk = entry[slot.risk] or 1
            box:addLine(FHUtil.text(FHFieldInfo.LABELS[category].risk), FHFieldInfo.riskText(risk))
            if entry[slot.cause] ~= nil and risk > FHFieldInfo.CAUSE_FROM then
                box:addLine(FHUtil.text("fh_hud_cause"), FHUtil.text("fh_cause_" .. entry[slot.cause]))
            end
        end
    end

    local anyProtection = entry.stageProtected == true
    for _, category in ipairs(categories) do
        anyProtection = anyProtection or FHSimulation:getProtection(entry, category) > 0
    end
    if not anyProtection then
        box:addLine(FHUtil.text("fh_hud_protection"), FHUtil.text("fh_hud_none"))
        return
    end
    for _, category in ipairs(categories) do
        local share = FHSimulation:getProtection(entry, category)
        local text = FHUtil.text("fh_hud_none")
        -- a crop in the protected growth stage needs no spraying
        if entry.stageProtected or share >= FHSettings.get("protectionThreshold") then
            text = FHUtil.text("fh_hud_protected")
        elseif share > 0 then
            text = FHUtil.coveragePercent(share)
        end
        box:addLine(FHUtil.text(FHFieldInfo.LABELS[category].protection), text)
    end
end

-- Area of the field as the map has it, with the land added to it.
local function areaHa(field)
    local area = field ~= nil and (field.areaHa or (field.getAreaHa ~= nil and field:getAreaHa())) or 0
    local outline = FHUtil.getOutline(field)
    if outline ~= nil and outline.extraCount ~= nil and not field.isOwn then
        local cellSize = FHFieldMap:getCellSize()
        area = area + outline.extraCount * cellSize * cellSize / 10000
    end
    return area
end

-- Shares of the field with field ground (less than 1 with a farmyard on a
-- part of it) and with the crop (fields split into several crops). The box is
-- refreshed often, so the grid is read at most every few seconds.
FHFieldInfo.SHARE_REFRESH = 5000
FHFieldInfo.SHARE_SAMPLES = 14
-- the edge of a field seldom has ground everywhere: up to here it is whole
FHFieldInfo.WHOLE_FROM = 0.9
local shareCache = setmetatable({}, {__mode = "k"})

local function getShares(field, fruitIndex)
    local now, key = g_time or 0, fruitIndex or 0
    local ofField = shareCache[field] or {}
    local cached = ofField[key]
    if cached ~= nil and now >= cached.time and now - cached.time < FHFieldInfo.SHARE_REFRESH then
        return cached
    end
    local points, onGround, onCrop = 0, 0, 0
    for _, point in ipairs(FHUtil.getSamplePoints(field, FHFieldInfo.SHARE_SAMPLES)) do
        points = points + 1
        if FHUtil.isFieldGround(point.x, point.z) ~= false then
            onGround = onGround + 1
        end
        if FHRisk.readCropAt(point.x, point.z) == fruitIndex then
            onCrop = onCrop + 1
        end
    end
    -- unreadable grid or a crop between the grid points: the whole field
    local shares = {time = now, ground = onGround > 0 and onGround / points or 1, crop = onCrop > 0 and onCrop / points or 1}
    ofField[key] = shares
    shareCache[field] = ofField
    return shares
end

function FHFieldInfo.getCropShare(field, fruitIndex)
    return getShares(field, fruitIndex).crop
end

-- Area of the field, without the part a player built on.
function FHFieldInfo.getFieldArea(field, fruitIndex)
    local ground = getShares(field, fruitIndex).ground
    return areaHa(field) * (ground < FHFieldInfo.WHOLE_FROM and ground or 1)
end

-- Expected harvest of a ripe field: litres and tons per area unit.
local function expectedHarvest(fieldState, field)
    local desc = fieldState ~= nil and g_fruitTypeManager ~= nil and g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex) or nil
    local growth = fieldState ~= nil and fieldState.growthState or nil
    if desc == nil or growth == nil or desc.minHarvestingGrowthState == nil
        or growth < desc.minHarvestingGrowthState or growth > desc.maxHarvestingGrowthState then
        return nil
    end
    local hectares, litresPerSqm = areaHa(field) * FHFieldInfo.getCropShare(field, desc.index), desc.literPerSqm or 0
    if hectares <= 0 or litresPerSqm <= 0 then
        return nil
    end

    local scale = fieldState.getHarvestScaleMultiplier ~= nil and fieldState:getHarvestScaleMultiplier() or 1
    local litres = litresPerSqm * hectares * 10000 * scale
    -- fill type masses are tons per litre
    local fillType = g_fruitTypeManager:getFillTypeByFruitTypeIndex(desc.index)
    local tonsPerLitre = type(fillType) == "table" and fillType.massPerLiter or 0.001
    local units = g_i18n:getArea(hectares)
    return litres, litres * tonsPerLitre / ((units ~= nil and units > 0) and units or 1)
end

-- Crop the severe stage destroyed this season: area and share of the crop.
-- Below a square metre nothing is shown.
function FHFieldInfo:addDamageLine(box, entry, field)
    local area = entry.damagedArea or 0
    if area < 1 or field == nil then
        return
    end
    local cellSize = FHFieldMap:getCellSize()
    local cropArea = FHFieldMap:countFieldCells(field) * cellSize * cellSize
    local desc = FHUtil.getFruitDesc(entry.cropFruitName)
    if desc ~= nil then
        cropArea = cropArea * FHFieldInfo.getCropShare(field, desc.index)
    end
    local text = g_i18n:formatArea(area / 10000, 2)
    if cropArea > 0 then
        text = string.format("%s (%s)", text, FHUtil.percent(math.min(1, area / cropArea)))
    end
    box:addLine(FHUtil.text("fh_hud_damage"), text)
end

-- What to spray against the threats of the field.
function FHFieldInfo:addHintLines(box, entry)
    if entry == nil or not entry.cropActive then
        return
    end
    for _, category in ipairs(FHThreats.CATEGORIES) do
        if FHSettings.isCategoryOn(category) and FHSimulation:getActiveThreat(entry, category) ~= nil then
            box:addLine(FHUtil.text(FHFieldInfo.LABELS[category].hint), nil, true)
        end
    end
end

-- The box is drawn every frame, its lines are collected this often (ms).
FHFieldInfo.LINES_REFRESH = 200

function FHFieldInfo:getLines(x, z, style)
    local now, kept = g_time or 0, self.keptLines
    if kept ~= nil and kept.style == style and now >= kept.time and now - kept.time < FHFieldInfo.LINES_REFRESH then
        return kept.lines
    end
    local lines = {}
    local collector = {addLine = function(_, title, text, accentuate)
        lines[#lines + 1] = {title, text, accentuate}
    end}
    local entry, field = entryAtPlayer(x, z)
    self:addThreatLines(collector, entry, field, style)
    self:addHintLines(collector, entry)
    self.keptLines = {lines = lines, time = now, style = style}
    return lines
end

-- The box of the mod while the player stands on a field (PlayerHUDUpdater.
-- showFieldInfo). Each mod keeps its own box, so boxes of other mods stay as
-- they are; nothing is shown when there is nothing to tell.
function FHFieldInfo:showBox(updater, x, z)
    local mission = g_currentMission
    local display = mission ~= nil and mission.hud ~= nil and mission.hud.infoDisplay or nil
    if updater == nil or display == nil or display.createBox == nil or InfoDisplayKeyValueBox == nil or not FHFieldInfo.isShown() then
        return
    end
    local lines = self:getLines(x, z, FHTips:getHudStyle())
    if #lines == 0 then
        return
    end
    if updater.fieldHealthBox == nil then
        updater.fieldHealthBox = display:createBox(InfoDisplayKeyValueBox)
    end
    local box = updater.fieldHealthBox
    if box == nil then
        return
    end
    box:clear()
    box:setTitle(FHUtil.text("fh_hud_title"))
    for _, line in ipairs(lines) do
        box:addLine(line[1], line[2], line[3])
    end
    box:showNextFrame()
end

-- The game asks for the boxes of a field with showFieldInfo. When it never
-- does while the player walks on a field, the mod shows its box by itself.
FHFieldInfo.ASK_TIMEOUT = 3000

function FHFieldInfo:onAsked(updater, x, z)
    self.isAsked = true
    self:showBox(updater, x, z)
end

function FHFieldInfo:watch(updater, dt, x, z)
    if self.isAsked or x == nil or z == nil or not FHFieldInfo.isShown() then
        return
    end
    local key = GameSettings ~= nil and GameSettings.SETTING ~= nil and GameSettings.SETTING.SHOW_FIELD_INFO or nil
    if key ~= nil and g_gameSettings ~= nil and g_gameSettings.getValue ~= nil and g_gameSettings:getValue(key) == false then
        return
    end
    if #self:getLines(x, z, FHTips:getHudStyle()) == 0 then
        self.waited = 0
        return
    end
    self.waited = (self.waited or 0) + dt
    if self.waited < FHFieldInfo.ASK_TIMEOUT then
        return
    end
    if not self.timeoutNoted then
        self.timeoutNoted = true
        FHUtil.log("The game did not ask for the field info boxes; the mod shows its own by itself")
    end
    self:showBox(updater, x, z)
end

function FHFieldInfo:deleteBox(updater)
    local mission = g_currentMission
    local box = updater ~= nil and updater.fieldHealthBox or nil
    if box ~= nil and mission ~= nil and mission.hud ~= nil and mission.hud.infoDisplay ~= nil then
        mission.hud.infoDisplay:destroyBox(box)
    end
    if updater ~= nil then
        updater.fieldHealthBox = nil
    end
end

-- Field area and expected harvest of the crop's part (in the field info box
-- of the game); without a box of its own the hints come here too.
function FHFieldInfo:addCropLines(fieldState, box)
    local entry, field = entryAtPlayer()
    if field == nil then
        return
    end
    box:addLine(FHUtil.text("fh_field_area"), g_i18n:formatArea(FHFieldInfo.getFieldArea(field, fieldState ~= nil and fieldState.fruitTypeIndex or nil), 2))

    local litres, tonsPerUnit = expectedHarvest(fieldState, field)
    if litres ~= nil then
        box:addLine(FHUtil.text("fh_potential_harvest"), g_i18n:formatVolume(litres, 0))
        box:addLine(FHUtil.text("fh_potential_yield"), string.format("%1.2f t/%s", tonsPerUnit, g_i18n:getAreaUnit()))
    end

    if not FHFieldInfo.hasOwnBox then
        self:addHintLines(box, entry)
    end
end

-- Threat lines in the field info box of the game (without a box of its own).
function FHFieldInfo:addToGameBox(box)
    local entry, field = entryAtPlayer()
    self:addThreatLines(box, entry, field, FHTips:getHudStyle())
end
