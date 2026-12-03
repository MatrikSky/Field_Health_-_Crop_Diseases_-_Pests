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

local function entryAtPlayer(x, z)
    if FHSimulation.fields == nil then
        return nil, nil
    end
    local field = nil
    if x ~= nil and z ~= nil then
        field = FHUtil.getFieldAt(x, z)
    else
        field = FHUtil.getFieldAtPlayer()
    end
    return FHSimulation:getEntry(FHUtil.getFieldId(field)), field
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

-- Threats, risks and protection.
function FHFieldInfo:addThreatLines(box, x, z)
    local entry, field = entryAtPlayer(x, z)
    if entry == nil or not entry.cropActive then
        return
    end

    -- kinds of threats switched off in the settings are left out
    local categories = {}
    for _, category in ipairs(FHThreats.CATEGORIES) do
        if FHSettings.isCategoryOn(category) then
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
    self:addDamageLine(box, entry, field)

    if FHSettings.isOn("fieldInfoRisk") then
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
            text = FHUtil.percent(share)
        end
        box:addLine(FHUtil.text(FHFieldInfo.LABELS[category].protection), text)
    end
end

local function areaHa(field)
    return field ~= nil and (field.areaHa or (field.getAreaHa ~= nil and field:getAreaHa())) or 0
end

-- Share of the field with the crop, for fields split into several crops.
-- The box is refreshed often, so the grid is read at most every few seconds.
FHFieldInfo.SHARE_REFRESH = 5000
local shareCache = setmetatable({}, {__mode = "k"})

function FHFieldInfo.getCropShare(field, fruitIndex)
    local now = g_time or 0
    local cached = shareCache[field]
    if cached ~= nil and cached.fruitIndex == fruitIndex and now - cached.time < FHFieldInfo.SHARE_REFRESH then
        return cached.share
    end
    local points, onCrop = 0, 0
    for _, point in ipairs(FHUtil.getSamplePoints(field, FHRisk.CROP_SAMPLES)) do
        local index = FHRisk.readCropAt(point.x, point.z)
        points = points + 1
        if index == fruitIndex then
            onCrop = onCrop + 1
        end
    end
    -- unreadable grid or a crop between the grid points: the whole field
    local share = (points > 0 and onCrop > 0) and onCrop / points or 1
    shareCache[field] = {fruitIndex = fruitIndex, time = now, share = share}
    return share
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
function FHFieldInfo:addHintLines(box, x, z)
    local entry = entryAtPlayer(x, z)
    if entry == nil or not entry.cropActive then
        return
    end
    for _, category in ipairs(FHThreats.CATEGORIES) do
        if FHSettings.isCategoryOn(category) and FHSimulation:getActiveThreat(entry, category) ~= nil then
            box:addLine(FHUtil.text(FHFieldInfo.LABELS[category].hint), nil, true)
        end
    end
end

-- The box of the mod while the player stands on a field (PlayerHUDUpdater.
-- showFieldInfo). Each mod keeps its own box, so boxes of other mods stay as
-- they are; nothing is shown when there is nothing to tell.
function FHFieldInfo:showBox(updater, x, z)
    local mission = g_currentMission
    local display = mission ~= nil and mission.hud ~= nil and mission.hud.infoDisplay or nil
    if updater == nil or display == nil or display.createBox == nil or InfoDisplayKeyValueBox == nil
        or not FHSettings.isOn("enabled") or not FHSettings.isOn("fieldInfo") then
        return
    end
    local lines = {}
    local collector = {addLine = function(_, title, text, accentuate)
        lines[#lines + 1] = {title, text, accentuate}
    end}
    self:addThreatLines(collector, x, z)
    self:addHintLines(collector, x, z)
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
    box:addLine(FHUtil.text("fh_field_area"), g_i18n:formatArea(areaHa(field), 2))

    local litres, tonsPerUnit = expectedHarvest(fieldState, field)
    if litres ~= nil then
        box:addLine(FHUtil.text("fh_potential_harvest"), g_i18n:formatVolume(litres, 0))
        box:addLine(FHUtil.text("fh_potential_yield"), string.format("%1.2f t/%s", tonsPerUnit, g_i18n:getAreaUnit()))
    end

    if entry ~= nil and not FHFieldInfo.hasOwnBox then
        self:addHintLines(box)
    end
end
