-- Field Health: the simulation. Crop seasons, the daily infection check, how
-- threats grow, spray treatment and protection. It runs on the server only;
-- clients receive the results (FHNetwork).
FHSimulation = {}

FHSimulation.TUNING = {
    -- field states are unreliable right after loading (ms)
    startupDelay = 5000,
    -- one field is checked for sowing and harvest in this time (ms)
    seasonWatchInterval = 62.5,
    seasonWatchMaxFields = 4,
    dailyFieldsPerFrame = 1,
    -- fields are checked again this long after they were sprayed (ms)
    rescanDelay = 3000,
    -- protection of larger fields is counted on every second cell
    countStrideCells = 4000,
    -- days a crop grows before a threat may appear
    minActiveDays = 2,
    -- Crops with many common threats get one more often: the sum of the
    -- prevalences of a crop's threats against this reference, within limits.
    prevalenceReference = 2.5,
    cropPressureMin = 0.5,
    cropPressureMax = 1.4,
    -- largest share of a field a threat covers per severity (times the "spread" setting)
    maxInfectedShare = {0.015, 0.03, 0.05},
    -- new infection: 1-2 patches; radius between min and max, small ones more common
    outbreakPatchesMin = 1,
    outbreakPatchesMax = 2,
    outbreakRadiusMin = 4.0,
    outbreakRadiusMax = 10.0,
    -- a patch never covers more than this share of a small field
    outbreakMaxFieldShare = 0.02,
    -- daily growth: chance per severity of a healthy neighbour cell, plus a
    -- few small new patches nearby, mostly in the direction of the wind
    creepChance = 0.12,
    satellitesPerDay = 2,
    satelliteDistanceMin = 4.0,
    satelliteDistanceMax = 12.0,
    satelliteRadiusMin = 2.0,
    satelliteRadiusMax = 5.0,
    -- days for a new stage to cover the whole infected area
    stageSpreadDays = 3,
    -- jump to a touching player field: daily chance at high severity and the
    -- largest distance between an infected cell and the other field (m)
    neighbourChance = {pest = 0.04, disease = 0.02},
    neighbourReach = 8.0,
    -- crop losses start at this severity, in small patches inside the infection
    damageSeverity = 3,
    damageRadiusMin = 1.0,
    damageRadiusMax = 2.0
}

-- Names of the per-category values of a field entry.
FHSimulation.SLOT = {
    disease = {
        key = "diseaseKey", state = "diseaseState", stageDays = "diseaseStageDays", used = "diseaseUsed",
        pressure = "diseasePressure", target = "diseasePressureTarget", protection = "diseaseProtection",
        sprayDay = "diseaseSprayDay", risk = "diseaseRisk", cause = "diseaseCause", chance = "diseaseChance"
    },
    pest = {
        key = "pestKey", state = "pestState", stageDays = "pestStageDays", used = "pestUsed",
        pressure = "pestPressure", target = "pestPressureTarget", protection = "pestProtection",
        sprayDay = "pestSprayDay", risk = "pestRisk", cause = "pestCause", chance = "pestChance"
    }
}

-- State of a field. "save": stored in the savegame, "net": sent to clients
-- (they need it for the HUD, the map and the console).
FHSimulation.ENTRY = {
    {name = "cropActive", type = "bool", default = false, save = true, net = true},
    {name = "cropFruitName", type = "string", save = true, net = true},
    {name = "lastMainCropName", type = "string", save = true},
    {name = "previousCropFruitName", type = "string", save = true, net = true},
    {name = "catchCropPending", type = "bool", default = false, save = true},
    {name = "catchCropBefore", type = "bool", default = false, save = true, net = true},
    {name = "fertilizerFlags", type = "int", default = 0, save = true, net = true},
    {name = "activeDays", type = "int", default = 0, save = true, net = true},
    -- crop the severe stage destroyed this season, in square metres (field info)
    {name = "damagedArea", type = "float", default = 0, save = true, net = true},
    -- the crop is in the protected growth stage (setting stageProtection);
    -- worked out again on every check, so it is not saved
    {name = "stageProtected", type = "bool", default = false, net = true}
}
for _, category in ipairs(FHThreats.CATEGORIES) do
    local slot = FHSimulation.SLOT[category]
    for _, def in ipairs({
        {name = slot.key, type = "string", save = true, net = true},
        {name = slot.state, type = "int", default = 0, save = true, net = true},
        {name = slot.stageDays, type = "int", default = 0, save = true},
        {name = slot.used, type = "bool", default = false, save = true, net = true},
        {name = slot.pressure, type = "float", default = 0, save = true},
        {name = slot.target, type = "float", save = true},
        {name = slot.protection, type = "float", default = 0, save = true, net = true},
        {name = slot.sprayDay, type = "int", save = true},
        {name = slot.risk, type = "float", default = 1, save = true, net = true},
        {name = slot.cause, type = "string", save = true, net = true}
    }) do
        table.insert(FHSimulation.ENTRY, def)
    end
end

function FHSimulation.newEntry()
    local entry = {}
    for _, def in ipairs(FHSimulation.ENTRY) do
        entry[def.name] = def.default
    end
    return entry
end

-- Infection pressure a field can take this season before a threat appears.
-- With an exponential target the chance of a threat per season is
-- 1 - exp(-pressure of the whole season), see buildPressure.
local function rollPressureTarget()
    return -math.log(1 - math.random() * 0.999999)
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function FHSimulation:load()
    FHWeather:reset()
    self.fields = {}
    self.farmThreats = {}
    self.dailyQueue = {}
    self.rescans = {}
    self.rescanJob = nil
    self.sweepJob = nil
    self.startupTimer = FHSimulation.TUNING.startupDelay
    self.watchTimer = 0
    self.watchIndex = 1
    g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
end

-- After the savegame data was read: fields with crops are checked soon.
function FHSimulation:onDataLoaded(mapLoadedFromFile)
    if mapLoadedFromFile then
        self.sweepJob = {row = 0}
    end
    local delay = FHSimulation.TUNING.rescanDelay
    for fieldId, entry in pairs(self.fields) do
        if entry.cropActive then
            self.rescans[fieldId] = delay
            delay = delay + 50
        end
    end
end

function FHSimulation:unload()
    if g_messageCenter ~= nil then
        g_messageCenter:unsubscribeAll(self)
    end
    self.fields = nil
    self.dailyQueue = {}
    self.rescans = {}
    self.rescanJob = nil
end

function FHSimulation:getEntry(fieldId)
    return self.fields ~= nil and fieldId ~= nil and self.fields[fieldId] or nil
end

function FHSimulation:getOrCreateEntry(fieldId)
    local entry = self.fields[fieldId]
    if entry == nil then
        entry = FHSimulation.newEntry()
        self.fields[fieldId] = entry
    end
    return entry
end

function FHSimulation:getProtection(entry, category)
    return entry[FHSimulation.SLOT[category].protection] or 0
end

function FHSimulation:getActiveThreat(entry, category)
    return FHThreats.get(entry[FHSimulation.SLOT[category].key])
end

function FHSimulation:clearThreat(entry, category)
    local slot = FHSimulation.SLOT[category]
    entry[slot.key] = nil
    entry[slot.state] = 0
    entry[slot.stageDays] = 0
end

function FHSimulation:update(dt)
    if g_server == nil or self.fields == nil then
        return
    end
    FHWeather:update()
    if self.startupTimer > 0 then
        self.startupTimer = self.startupTimer - dt
        return
    elseif not FHFieldAreas:isReady() then
        return
    end
    self:watchSeasons(dt)
    self:runDailyQueue()
    self:runRescans(dt)
    self:runSweep()
end

---------------------------------------------------------------------------
-- Crop seasons
---------------------------------------------------------------------------

-- Detects sowing and harvest; returns the entry and the field snapshot.
function FHSimulation:checkSeason(field)
    local fieldId = FHUtil.getFieldId(field)
    if field.isOwn and FHFieldAreas:getOwnField(fieldId) ~= field then
        -- given up since it was queued
        return nil
    end
    local known = fieldId ~= nil and self:getEntry(fieldId) or nil
    local seasonCrop = known ~= nil and known.cropActive and known.cropFruitName or nil
    local snapshot = fieldId ~= nil and FHRisk.getFieldSnapshot(field, seasonCrop) or nil
    if snapshot == nil then
        return nil
    end

    local entry = self:getOrCreateEntry(fieldId)
    if snapshot.isActiveCrop then
        if not entry.cropActive or entry.cropFruitName ~= snapshot.fruitName then
            self:startSeason(field, entry, snapshot)
        end
    elseif entry.cropActive then
        self:endSeason(field, entry)
    end
    entry.stageProtected = entry.cropActive and snapshot.isActiveCrop and self:isStageProtected(snapshot.stage) or false
    return entry, snapshot
end

-- True from the growth stage chosen in the settings on.
function FHSimulation:isStageProtected(stage)
    local from = FHSettings.get("stageProtection")
    if from <= 0 or stage == nil then
        return false
    end
    for index, name in ipairs(FHThreats.STAGES) do
        if name == stage then
            return index >= from
        end
    end
    return false
end

function FHSimulation:startSeason(field, entry, snapshot)
    if snapshot.isCatchCrop then
        -- catch crops do not count for the rotation; they help the next main crop
        entry.catchCropPending = true
    else
        if entry.lastMainCropName ~= nil then
            entry.previousCropFruitName = entry.lastMainCropName
        end
        entry.lastMainCropName = snapshot.fruitName
        entry.catchCropBefore = entry.catchCropPending == true
        entry.catchCropPending = false
    end

    -- the sowing is noticed with a short delay: a spraying of today or
    -- yesterday already belongs to the new crop; with preSowingSpray also any
    -- spraying of the bare field since the harvest (endSeason clears sprayDay)
    local anyBareSpray = not entry.cropActive and FHSettings.isOn("preSowingSpray")
    -- on a split field another crop takes over when the crop of the season is
    -- gone (e.g. wheat harvested next to potatoes): its sprayed parts stay
    -- protected. A main crop sown into a living catch crop does not inherit
    -- the spraying of the catch crop.
    local handover = entry.cropActive == true and not FHThreats.isCatchCrop(entry.cropFruitName, FHUtil.getFruitDesc(entry.cropFruitName))
    entry.cropFruitName = snapshot.fruitName
    entry.cropActive = true
    entry.activeDays = 0
    local kept = {}
    for _, category in ipairs(FHThreats.CATEGORIES) do
        local slot = FHSimulation.SLOT[category]
        entry[slot.used] = false
        entry[slot.pressure] = 0
        entry[slot.target] = rollPressureTarget()
        local sprayDay = entry[slot.sprayDay]
        if handover and (entry[slot.protection] or 0) > 0 then
            kept[category] = sprayDay or FHUtil.getDay()
        elseif sprayDay ~= nil and (anyBareSpray or FHUtil.getDay() - sprayDay <= 1) then
            kept[category] = sprayDay
        end
    end
    self:resetSeasonState(field, entry, kept)
    local filter = handover and next(kept) ~= nil and self:getCropFilter(entry) or nil
    if filter ~= nil then
        FHFieldMap:removeProtectionOffCrop(field, filter)
    end
    if next(kept) ~= nil then
        local fieldId = FHUtil.getFieldId(field)
        if fieldId ~= nil then
            self.rescans[fieldId] = FHSimulation.TUNING.rescanDelay
        end
    end
end

-- Fertilizer spread after the harvest belongs to the next crop.
function FHSimulation:endSeason(field, entry)
    entry.cropActive = false
    entry.activeDays = 0
    entry.fertilizerFlags = 0
    self:resetSeasonState(field, entry)
end

-- Threats and spray protection belong to one crop season. keep: categories
-- whose fresh spraying stays, mapped to its day.
function FHSimulation:resetSeasonState(field, entry, keep)
    keep = keep or {}
    entry.damagedArea = 0
    self:dropCount(FHUtil.getFieldId(field))
    for _, category in ipairs(FHThreats.CATEGORIES) do
        local slot = FHSimulation.SLOT[category]
        self:clearThreat(entry, category)
        if keep[category] == nil then
            entry[slot.protection] = 0
        end
        entry[slot.sprayDay] = keep[category]
        entry[slot.risk] = 1
        entry[slot.cause] = nil
    end
    FHFieldMap:resetField(field, true, next(keep) == nil)
    for _, category in ipairs(FHThreats.CATEGORIES) do
        if next(keep) ~= nil and keep[category] == nil then
            FHFieldMap:removeProtection(field, category)
        end
    end
end

function FHSimulation:watchSeasons(dt)
    local tuning = FHSimulation.TUNING
    local fields = FHUtil.getFields()
    -- with long frames several fields, so the whole map takes the same time
    self.watchTimer = math.max(self.watchTimer - dt, -tuning.seasonWatchInterval * (tuning.seasonWatchMaxFields - 1))
    local checked = 0
    while self.watchTimer <= 0 and checked < #fields do
        self.watchTimer = self.watchTimer + tuning.seasonWatchInterval
        checked = checked + 1
        if self.watchIndex > #fields then
            self.watchIndex = 1
        end
        self:checkSeason(fields[self.watchIndex])
        self.watchIndex = self.watchIndex + 1
    end
end

-- Called whenever fertilizer, manure, slurry or digestate is spread.
function FHSimulation:recordFertilizer(x, z, sprayTypeName)
    if self.fields == nil or FHRisk.FERTILIZERS[sprayTypeName] == nil then
        return
    end
    local fieldId = FHUtil.getFieldId(FHUtil.getFieldAt(x, z))
    if fieldId ~= nil then
        local entry = self:getOrCreateEntry(fieldId)
        entry.fertilizerFlags = FHRisk.addFertilizerFlag(entry.fertilizerFlags or 0, sprayTypeName)
    end
end

---------------------------------------------------------------------------
-- Daily check
---------------------------------------------------------------------------

function FHSimulation:onDayChanged()
    if g_server ~= nil then
        FHWeather:closeDay()
        self:queueDay()
    end
end

function FHSimulation:queueDay()
    for _, field in ipairs(FHUtil.getFields()) do
        table.insert(self.dailyQueue, field)
    end
end

function FHSimulation:runDailyQueue()
    for _ = 1, FHSimulation.TUNING.dailyFieldsPerFrame do
        local field = table.remove(self.dailyQueue, 1)
        if field == nil then
            return
        end
        FHFieldMap.cropFilter = nil
        self:processDay(field)
        FHFieldMap.cropFilter = nil
    end
end

-- Test of a world point for the crop of the season (FHFieldMap.cropFilter);
-- nil when the crop is unknown, so nothing is filtered.
function FHSimulation:getCropFilter(entry)
    local desc = entry ~= nil and entry.cropActive and FHUtil.getFruitDesc(entry.cropFruitName) or nil
    if desc == nil or desc.index == nil then
        return nil
    end
    local fruitIndex = desc.index
    return function(x, z)
        return FHRisk.isCropAt(x, z, fruitIndex) ~= false
    end
end

function FHSimulation:updateRisk(entry, snapshot)
    local evaluations = {}
    local work = snapshot ~= nil and snapshot.isActiveCrop and FHRisk.getFieldWork(snapshot, entry) or nil
    for _, category in ipairs(FHThreats.CATEGORIES) do
        local slot = FHSimulation.SLOT[category]
        local evaluation = FHRisk.evaluateCategory(snapshot, entry, category, work)
        entry[slot.risk] = evaluation.multiplier
        entry[slot.cause] = evaluation.mainCause
        evaluations[category] = evaluation
    end
    return evaluations
end

function FHSimulation:processDay(field)
    local entry, snapshot = self:checkSeason(field)
    if entry == nil or not entry.cropActive then
        return
    end

    -- sprayed moments ago: the day needs the protection of now
    local fieldId = FHUtil.getFieldId(field)
    local isBeingSprayed = self.rescans[fieldId] ~= nil
    local isBeingCounted = self:dropCount(fieldId)
    if isBeingSprayed or isBeingCounted then
        self:rescan(fieldId)
    end

    entry.activeDays = entry.activeDays + 1
    local evaluations = self:updateRisk(entry, snapshot)
    if not isBeingSprayed then
        -- spraying that goes on over midnight does not lose its first half
        self:expireProtection(field, entry)
    end

    -- only fields of player farms get threats
    if not FHUtil.isPlayerField(field) then
        if entry.diseaseKey ~= nil or entry.pestKey ~= nil then
            FHFieldMap:removeThreat(field, nil)
            self:clearThreat(entry, "disease")
            self:clearThreat(entry, "pest")
        end
        return
    end
    if not FHSettings.isOn("enabled") then
        return
    end
    FHFieldMap.cropFilter = self:getCropFilter(entry)

    -- a threat the crop can no longer get (e.g. fodder crops or its kind
    -- switched off in the settings) ends
    for _, category in ipairs(FHThreats.CATEGORIES) do
        local threat = self:getActiveThreat(entry, category)
        if threat ~= nil and (not FHSettings.isCategoryOn(category) or not FHThreats.attacks(threat, snapshot.fruitName)) then
            FHFieldMap:removeThreat(field, threat.id)
            self:clearThreat(entry, category)
        end
    end

    -- a crop in the protected stage gets no new threats, and threats already
    -- there neither grow nor destroy crop
    if entry.stageProtected then
        return
    end

    for _, category in ipairs(FHThreats.CATEGORIES) do
        if not FHSettings.isCategoryOn(category) then
            -- switched off: nothing builds up
        elseif self:getActiveThreat(entry, category) ~= nil then
            self:advanceThreat(field, entry, category)
        else
            self:buildPressure(field, entry, snapshot, category, evaluations[category])
        end
    end
end

-- The calm start of a new game: no new threats in its first game years.
function FHSimulation:isGracePeriod()
    local years = FHSettings.get("gracePeriod")
    return years > 0 and FHUtil.getYear() <= years
end

-- Share of the season pressure each threat of a crop gets: its prevalence
-- against the sum of the crop's threats, times how strongly the crop is
-- attacked overall (crops with many common threats more often).
function FHSimulation.getCropPressureScale(threats)
    local tuning = FHSimulation.TUNING
    local sum = 0
    for _, item in ipairs(threats) do
        sum = sum + item.threat.prevalence
    end
    if sum <= 0 then
        return 0
    end
    return FHUtil.clamp(sum / tuning.prevalenceReference, tuning.cropPressureMin, tuning.cropPressureMax) / sum
end

-- Today's infection pressure of each threat of the crop. A threat adds its
-- share of the season pressure spread over its months of activity, so on a
-- field that grows through all of them it reaches its full share; outside its
-- months and growth stages it adds nothing. Risk and weather scale it.
function FHSimulation:getDailyHazards(snapshot, category, evaluation)
    local chance = FHSettings.get(FHSimulation.SLOT[category].chance)
    local hazards, total = {}, 0
    if chance <= 0 then
        return hazards, total
    end
    local seasonPressure = -math.log(1 - math.min(chance, 0.99))
    local scale = FHSimulation.getCropPressureScale(evaluation.threats)
    local month, days = FHUtil.getMonth(), FHUtil.getDaysPerPeriod()
    for _, item in ipairs(evaluation.threats) do
        local threat = item.threat
        local timing = FHThreats.getTiming(threat, snapshot.stage, month)
        if timing > 0 then
            local hazard = seasonPressure * scale * threat.prevalence * item.multiplier * timing * FHWeather:getFactor(threat)
                / (threat.exposure * days)
            hazards[#hazards + 1] = {threat = threat, weight = hazard}
            total = total + hazard
        end
    end
    return hazards, total
end

-- Infection pressure grows during the season; when it reaches the field's
-- target, a threat active today appears unless the field is sprayed. The
-- threat is picked by today's pressure of each threat.
function FHSimulation:buildPressure(field, entry, snapshot, category, evaluation)
    local slot = FHSimulation.SLOT[category]
    if entry[slot.used] or not evaluation.hasThreats then
        return
    end

    local hazards, total = self:getDailyHazards(snapshot, category, evaluation)
    entry[slot.pressure] = (entry[slot.pressure] or 0) + total

    entry[slot.target] = entry[slot.target] or rollPressureTarget()
    if entry[slot.pressure] < entry[slot.target] or entry.activeDays < FHSimulation.TUNING.minActiveDays or #hazards == 0 then
        return
    end

    -- this season's infection happens now
    entry[slot.used] = true
    local fieldId = FHUtil.getFieldId(field)
    if self:getProtection(entry, category) >= FHSettings.get("protectionThreshold") then
        FHUtil.trace("field %s: %s infection stopped by spraying", FHUtil.getFieldLabel(fieldId), category)
        return
    end
    if self:isGracePeriod() then
        FHUtil.trace("field %s: %s infection skipped in the calm start of the game", FHUtil.getFieldLabel(fieldId), category)
        return
    end
    local farmId = FHUtil.getOwnerFarmId(field)
    if not self:farmMayGetThreat(farmId) then
        FHUtil.trace("field %s: %s infection skipped by the farm limit", FHUtil.getFieldLabel(fieldId), category)
        return
    end
    local threat = FHRisk.pickCandidate(hazards)
    self:startThreat(field, entry, threat, farmId, FHRisk.getWeedSpots(threat, snapshot, entry))
end

-- spots: places where the outbreak starts (weeds that brought it), or nil
function FHSimulation:startThreat(field, entry, threat, farmId, spots)
    if threat == nil or self:placeOutbreak(field, threat, 1, spots) <= 0 then
        return false
    end
    local slot = FHSimulation.SLOT[threat.category]
    entry[slot.key] = threat.key
    entry[slot.state] = 1
    entry[slot.stageDays] = 0
    entry[slot.used] = true
    self:countFarmThreat(farmId)
    self:alert(field, entry, threat, "new")
    FHUtil.trace("field %s: new threat %s", tostring(FHUtil.getFieldId(field)), threat.key)
    return true
end

---------------------------------------------------------------------------
-- Infections
---------------------------------------------------------------------------

-- Random patch radius: small patches are more common, the "patch size"
-- setting scales them and small fields get small patches.
function FHSimulation:rollPatchRadius(field)
    local tuning = FHSimulation.TUNING
    local radius = tuning.outbreakRadiusMin + (tuning.outbreakRadiusMax - tuning.outbreakRadiusMin) * math.random() ^ 1.6
    radius = radius * FHSettings.get("patchSize")

    local cellSize = FHFieldMap:getCellSize()
    local fieldArea = FHFieldMap:countFieldCells(field) * cellSize * cellSize
    return math.max(cellSize, math.min(radius, math.sqrt(fieldArea * tuning.outbreakMaxFieldShare / math.pi)))
end

-- One or two irregular patches on parts of the field that are not sprayed
-- against the threat, around one of the spots when given. Returns the number
-- of infected cells.
function FHSimulation:placeOutbreak(field, threat, severity, spots)
    local tuning = FHSimulation.TUNING
    local infected = 0
    for _ = 1, math.random(tuning.outbreakPatchesMin, tuning.outbreakPatchesMax) do
        for attempt = 1, 6 do
            local patch = FHFieldMap.newPatch(self:rollPatchRadius(field))
            local x, z = nil, nil
            if spots ~= nil and #spots > 0 and attempt <= 4 then
                local spot = spots[math.random(#spots)]
                x, z = FHFieldMap:usablePoint(field, spot.x, spot.z, threat.category)
            end
            if x == nil then
                x, z = FHFieldMap:randomPoint(field, patch.radius * 0.5, threat.category)
            end
            local placed = x ~= nil and FHFieldMap:paintPatch(field, x, z, patch, severity, threat.id) or 0
            if placed > 0 then
                infected = infected + placed
                break
            end
        end
    end
    return infected
end

function FHSimulation:getStageDays()
    return math.max(1, math.ceil(FHUtil.getDaysPerPeriod() * FHSettings.get("progression")))
end

-- Daily course of a threat: it gets worse, grows a little up to a small share
-- of the field, may jump to a touching neighbour field and destroys crop
-- when severe.
function FHSimulation:advanceThreat(field, entry, category)
    local tuning = FHSimulation.TUNING
    local slot = FHSimulation.SLOT[category]
    local threat = self:getActiveThreat(entry, category)
    local state = FHFieldMap:inspect(field, threat.id)
    if state.infected > 0 and FHFieldMap.cropFilter ~= nil and FHFieldMap:removeThreatOffCrop(field, threat.id, FHFieldMap.cropFilter) > 0 then
        state = FHFieldMap:inspect(field, threat.id)
    end
    if state.infected == 0 then
        self:clearThreat(entry, category)
        return
    end

    local severity = state.maxSeverity
    entry[slot.stageDays] = entry[slot.stageDays] + 1
    if severity < FHThreats.MAX_SEVERITY and entry[slot.stageDays] >= self:getStageDays() then
        severity = severity + 1
        entry[slot.stageDays] = 0
        if severity == FHThreats.MAX_SEVERITY then
            self:alert(field, entry, threat, "severe")
        end
    end
    entry[slot.state] = severity

    -- a new stage covers the infected area in patches over a few days
    local share = math.min(1, (entry[slot.stageDays] + 1) / tuning.stageSpreadDays)
    FHFieldMap:raiseSeverity(field, severity, threat.id, share, (FHUtil.getFieldId(field) or 0) * 31 + threat.id)

    local limit = math.floor(state.cells * tuning.maxInfectedShare[severity] * FHSettings.get("spread"))
    if state.infected < limit then
        self:growThreat(field, threat, severity, limit - state.infected)
    end

    self:tryNeighbourJump(field, threat, severity)

    local patches = FHSettings.get("damage")
    if severity >= tuning.damageSeverity and patches > 0 then
        for _, spot in ipairs(FHFieldMap:pickInfected(field, patches, threat.id, tuning.damageSeverity)) do
            local pixels = FHCropDamage.destroyAt(field, spot.x, spot.z, MathUtil.randomFloat(tuning.damageRadiusMin, tuning.damageRadiusMax))
            entry.damagedArea = (entry.damagedArea or 0) + FHCropDamage.toSquareMetres(pixels)
        end
    end
end

-- Growth by at most maxNew cells: the edge creeps outward unevenly and now
-- and then a small new patch appears nearby, mostly downwind. New cells start
-- one stage lower.
function FHSimulation:growThreat(field, threat, severity, maxNew)
    local tuning = FHSimulation.TUNING
    local newSeverity = math.max(1, severity - 1)
    maxNew = maxNew - FHFieldMap:creep(field, threat.id, newSeverity, tuning.creepChance * severity, maxNew)

    local wind = MathUtil.randomFloat(0, math.pi * 2)
    for _, origin in ipairs(FHFieldMap:pickInfected(field, math.random(0, tuning.satellitesPerDay), threat.id)) do
        if maxNew <= 0 then
            break
        end
        local heading = wind + MathUtil.randomFloat(-1.0, 1.0)
        local distance = MathUtil.randomFloat(tuning.satelliteDistanceMin, tuning.satelliteDistanceMax)
        local patch = FHFieldMap.newPatch(MathUtil.randomFloat(tuning.satelliteRadiusMin, tuning.satelliteRadiusMax) * FHSettings.get("patchSize"))
        maxNew = maxNew - FHFieldMap:paintPatch(field, origin.x + math.cos(heading) * distance, origin.z + math.sin(heading) * distance,
            patch, newSeverity, threat.id)
    end
end

-- A threat near the edge of a field may jump to a player field that touches
-- it or lies across a narrow strip. Pests jump more often than diseases,
-- and only from the medium stage on.
function FHSimulation:tryNeighbourJump(field, threat, severity)
    local tuning = FHSimulation.TUNING
    local chance = (tuning.neighbourChance[threat.category] or 0) * FHSettings.get("neighbourSpread") * (severity - 1) / (FHThreats.MAX_SEVERITY - 1)
    if chance <= 0 or math.random() >= chance then
        return false
    end

    local step = FHFieldMap:getCellSize()
    for _, origin in ipairs(FHFieldMap:pickInfected(field, 24, threat.id)) do
        for side = 0, 7 do
            local heading = side * math.pi / 4 + MathUtil.randomFloat(-0.3, 0.3)
            local dx, dz = math.cos(heading), math.sin(heading)
            for distance = step, tuning.neighbourReach, step do
                local x, z = origin.x + dx * distance, origin.z + dz * distance
                local other = FHUtil.getFieldAt(x, z)
                if other ~= nil and other ~= field then
                    if self:infectNeighbour(other, threat, x, z) then
                        return true
                    end
                    break
                end
            end
        end
    end
    return false
end

-- Starts a threat that came from a neighbour field at (x, z): only player
-- fields with a crop the threat attacks in this growth stage and month, no
-- threat of the kind yet this season and no full spray protection.
function FHSimulation:infectNeighbour(field, threat, x, z)
    if not FHUtil.isPlayerField(field) or not FHSettings.isCategoryOn(threat.category) or self:isGracePeriod() then
        return false
    end
    local entry = self:getEntry(FHUtil.getFieldId(field))
    local slot = FHSimulation.SLOT[threat.category]
    if entry == nil or not entry.cropActive or entry.stageProtected or entry[slot.used] or self:getActiveThreat(entry, threat.category) ~= nil
        or self:getProtection(entry, threat.category) >= FHSettings.get("protectionThreshold") then
        return false
    end

    local snapshot = FHRisk.getFieldSnapshot(field, entry.cropFruitName)
    if snapshot == nil or not snapshot.isActiveCrop or FHThreats.getTiming(threat, snapshot.stage, FHUtil.getMonth()) <= 0
        or not FHThreats.attacks(threat, snapshot.fruitName) then
        return false
    end
    local farmId = FHUtil.getOwnerFarmId(field)
    if not self:farmMayGetThreat(farmId) then
        return false
    end
    local sourceFilter = FHFieldMap.cropFilter
    FHFieldMap.cropFilter = self:getCropFilter(entry)
    local placed = FHFieldMap:paintPatch(field, x, z, FHFieldMap.newPatch(self:rollPatchRadius(field) * 0.5), 1, threat.id)
    FHFieldMap.cropFilter = sourceFilter
    if placed <= 0 then
        return false
    end

    entry[slot.key] = threat.key
    entry[slot.state] = 1
    entry[slot.stageDays] = 0
    entry[slot.used] = true
    self:countFarmThreat(farmId)
    self:alert(field, entry, threat, "neighbour")
    FHUtil.trace("field %s: %s came from a neighbouring field", tostring(FHUtil.getFieldId(field)), threat.key)
    return true
end

-- With a limited spray duration, the protection of a category ends a fixed
-- time after the last spraying of the field.
function FHSimulation:expireProtection(field, entry)
    local periods = FHSettings.get("protectionDuration")
    if periods <= 0 then
        return
    end
    local days = math.max(1, math.floor(periods * FHUtil.getDaysPerPeriod() + 0.5))
    local isReported = false
    for _, category in ipairs(FHThreats.CATEGORIES) do
        local slot = FHSimulation.SLOT[category]
        if entry[slot.sprayDay] ~= nil and FHUtil.getDay() - entry[slot.sprayDay] >= days then
            local wasProtected = self:getProtection(entry, category) >= FHSettings.get("protectionThreshold")
            FHFieldMap:removeProtection(field, category)
            entry[slot.protection] = 0
            entry[slot.sprayDay] = nil
            -- with one spray for both kinds one reminder is enough
            if wasProtected and not (isReported and FHSettings.isOn("oneSpray")) and self:canGetNewThreat(field, entry, category) then
                self:alert(field, entry, nil, category == "pest" and "expiredPest" or "expiredDisease")
                isReported = true
            end
        end
    end
end

-- True while a new threat of the category may still come this season, so
-- spraying the field again makes sense.
function FHSimulation:canGetNewThreat(field, entry, category)
    return FHSettings.isCategoryOn(category) and FHUtil.isPlayerField(field) and entry.cropActive and not entry.stageProtected
        and not entry[FHSimulation.SLOT[category].used] and #FHThreats.forCrop(entry.cropFruitName, category) > 0
end

function FHSimulation:farmMayGetThreat(farmId)
    local limit = FHSettings.get("farmLimit")
    local record = farmId ~= nil and self.farmThreats[farmId] or nil
    return limit <= 0 or record == nil or record.year ~= FHUtil.getYear() or record.count < limit
end

function FHSimulation:countFarmThreat(farmId)
    if farmId == nil then
        return
    end
    local year = FHUtil.getYear()
    local record = self.farmThreats[farmId]
    if record == nil or record.year ~= year then
        record = {year = year, count = 0}
        self.farmThreats[farmId] = record
    end
    record.count = record.count + 1
end

---------------------------------------------------------------------------
-- Spraying
---------------------------------------------------------------------------

-- Cells touched at the edge of a work area count as sprayed, so treatment
-- leaves no thin stripes. A quarter cell is enough for that; a wider margin
-- counted cells next to the work area that never got any liquid.
function FHSimulation:getSprayMargin()
    return math.max(0.75, FHFieldMap:getCellSize() * 0.25)
end

-- Kinds of threats a liquid of the category treats: its own, or both with
-- the setting "one spray for both".
function FHSimulation.getTreatedCategories(category)
    if FHSettings.isOn("oneSpray") then
        return FHThreats.CATEGORIES
    end
    return {category}
end

-- True when a liquid of the category treats a kind of threat that is on.
function FHSimulation.treatsActiveCategory(category)
    for _, treated in ipairs(FHSimulation.getTreatedCategories(category)) do
        if FHSettings.isCategoryOn(treated) then
            return true
        end
    end
    return false
end

-- Every active sprayer section with insecticide or fungicide ends here.
function FHSimulation:onSprayed(workArea, category)
    if self.fields == nil then
        return
    end
    local treated = FHSimulation.getTreatedCategories(category)
    for _, kind in ipairs(treated) do
        FHFieldMap:sprayWorkArea(workArea, self:getSprayMargin(), kind)
    end

    local x, z = FHFieldMap.getWorkAreaCenter(workArea)
    local fieldId = FHUtil.getFieldId(x ~= nil and FHUtil.getFieldAt(x, z) or nil)
    if fieldId ~= nil then
        local entry = self:getOrCreateEntry(fieldId)
        for _, kind in ipairs(treated) do
            entry[FHSimulation.SLOT[kind].sprayDay] = FHUtil.getDay()
        end
        self.rescans[fieldId] = FHSimulation.TUNING.rescanDelay
    end
end

-- Counts one field after the other, each spread over several frames.
function FHSimulation:runRescans(dt)
    local due = nil
    for fieldId, remaining in pairs(self.rescans) do
        remaining = remaining - dt
        self.rescans[fieldId] = remaining
        if remaining <= 0 and (due == nil or remaining < self.rescans[due]) then
            due = fieldId
        end
    end
    if self.rescanJob == nil and due ~= nil then
        self.rescans[due] = nil
        self.rescanJob = self:startRescan(due)
    end
    while self.rescanJob ~= nil and FHUtil.hasFrameWork() do
        local done, work = FHFieldMap:runCount(self.rescanJob.count)
        FHUtil.useFrameWork(work)
        if done then
            local job = self.rescanJob
            self.rescanJob = nil
            self.rescanJob = self:finishRescan(job)
        end
    end
end

-- Protection share, risk and threat states of a field from the field map, at once.
function FHSimulation:rescan(fieldId)
    local job = self:startRescan(fieldId)
    while job ~= nil do
        repeat
            local done = FHFieldMap:runCount(job.count)
        until done
        job = self:finishRescan(job)
    end
end

-- The cells of a field were changed, so a count of it that is under way would
-- end with numbers of before. Returns true when there was one.
function FHSimulation:dropCount(fieldId)
    if self.rescanJob == nil or self.rescanJob.fieldId ~= fieldId then
        return false
    end
    self.rescanJob = nil
    return true
end

local function isGround(x, z)
    return FHUtil.isFieldGround(x, z) ~= false
end

function FHSimulation:startRescan(fieldId)
    local field = FHUtil.getField(fieldId)
    local entry = self:getEntry(fieldId)
    if field == nil or entry == nil or not entry.cropActive then
        return nil
    end
    -- on a split field only the parts with the crop of the season count,
    -- otherwise all field ground: not a farmyard built on a part of the field
    local filter = FHRisk.isMixedField(field, entry.cropFruitName) and self:getCropFilter(entry) or nil
    local stride = (filter ~= nil or FHFieldMap:countFieldCells(field) > FHSimulation.TUNING.countStrideCells) and 2 or 1
    return {fieldId = fieldId, field = field, entry = entry, revision = FHFieldMap.revision,
        count = FHFieldMap:newCount(field, filter or isGround, stride)}
end

-- Returns the job again when it has to go on.
function FHSimulation:finishRescan(job)
    local field, entry, count = job.field, job.entry, job.count
    if self:getEntry(job.fieldId) ~= entry or not entry.cropActive then
        return nil
    end
    if count.cells == 0 and count.isCounted ~= nil then
        -- nothing of the crop was met: all cells count
        job.count = FHFieldMap:newCount(field)
        return job
    elseif count.cells == 0 then
        -- an own field whose area is not known yet: nothing can be said about it
        return nil
    end

    entry.diseaseProtection = count.cells > 0 and count.disease / count.cells or 0
    entry.pestProtection = count.cells > 0 and count.pest / count.cells or 0
    self:updateRisk(entry, FHRisk.getFieldSnapshot(field, entry.cropFruitName))
    -- cells written while the field was counted may be missing
    local isExact = FHFieldMap.revision == job.revision
    if isExact and FHFieldMap.threatRows ~= nil then
        FHFieldMap.threatRows[field] = count.rows
    end
    for _, category in ipairs(FHThreats.CATEGORIES) do
        local threat = self:getActiveThreat(entry, category)
        if threat ~= nil then
            local state = isExact and count.threats[threat.id] or FHFieldMap:inspect(field, threat.id)
            if state.infected == 0 then
                self:clearThreat(entry, category)
            else
                entry[FHSimulation.SLOT[category].state] = state.maxSeverity
            end
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Fields that change their area (FHFieldAreas)
---------------------------------------------------------------------------

-- New parts are not sprayed yet, so the protection is counted again.
function FHSimulation:onFieldAreaChanged(field)
    local fieldId = FHUtil.getFieldId(field)
    local entry = g_server ~= nil and self:getEntry(fieldId) or nil
    if fieldId ~= nil and entry ~= nil and entry.cropActive then
        self:dropCount(fieldId)
        self.rescans[fieldId] = self.rescans[fieldId] or FHSimulation.TUNING.rescanDelay
    end
end

function FHSimulation:forgetField(fieldId)
    if self.fields ~= nil then
        self.fields[fieldId] = nil
        self.rescans[fieldId] = nil
    end
end

-- A field grew together with another one that disappears: its threats stay
-- unless the field has one of that kind already. The season of a growing crop
-- goes before bare ground, whichever field is larger.
function FHSimulation:takeOverField(fieldId, otherId)
    local entry, other = self:getEntry(fieldId), self:getEntry(otherId)
    if other == nil then
        return
    elseif entry == nil or (other.cropActive and not entry.cropActive) then
        self.fields[fieldId] = other
        return
    end
    for _, category in ipairs(FHThreats.CATEGORIES) do
        local slot = FHSimulation.SLOT[category]
        if entry.cropActive and other.cropActive and entry.cropFruitName == other.cropFruitName and entry[slot.key] == nil and other[slot.key] ~= nil then
            for _, name in ipairs({slot.key, slot.state, slot.stageDays, slot.used}) do
                entry[name] = other[name]
            end
        end
    end
    entry.damagedArea = (entry.damagedArea or 0) + (other.damagedArea or 0)
end

-- Threat cells the entry of the field knows nothing about are healed.
function FHSimulation:healForeignThreats(field)
    local entry, ids = self:getEntry(FHUtil.getFieldId(field)), {}
    for _, category in ipairs(FHThreats.CATEGORIES) do
        local threat = entry ~= nil and self:getActiveThreat(entry, category) or nil
        if threat ~= nil then
            ids[threat.id] = true
        end
    end
    FHFieldMap:keepThreats(field, ids)
end

function FHSimulation:runSweep()
    if self.sweepJob == nil then
        return
    elseif #FHFieldAreas.hidden > 0 then
        -- own fields that are switched off keep their cells
        self.sweepJob = nil
        return
    end
    -- threat cells of fields without a known threat are leftovers
    local function isInfected(field)
        local entry = self:getEntry(FHUtil.getFieldId(field))
        return entry ~= nil and entry.cropActive and (entry.diseaseKey ~= nil or entry.pestKey ~= nil) and FHUtil.isPlayerField(field)
    end
    while self.sweepJob ~= nil and FHUtil.hasFrameWork() do
        if FHFieldMap:sweep(self.sweepJob, 1, isInfected) then
            self.sweepJob = nil
        end
        FHUtil.useFrameWork(FHFieldMap.size)
    end
end

-- Whether the crop of a field can get threats of a category at all (cotton
-- has no diseases, grass has neither).
function FHSimulation.needsProtection(entry, category)
    return FHSettings.isCategoryOn(category) and #FHThreats.forCrop(entry.cropFruitName, category) > 0
end

-- AI helpers spray while the field is not protected yet (preventive) or
-- while threats of the category remain in the area.
function FHSimulation:isSprayNeeded(sx, sz, wx, wz, hx, hz, category)
    local x, z = (wx + hx) * 0.5, (wz + hz) * 0.5
    local field = FHUtil.getFieldAt(x, z)
    local entry = self:getEntry(FHUtil.getFieldId(field))
    if entry == nil and (field ~= nil or FHUtil.isFieldGround(x, z)) then
        -- not looked at yet (right after loading, or field ground just made by
        -- a player): the game decides
        return nil
    end
    if entry == nil or not entry.cropActive or entry.stageProtected then
        return false
    end
    for _, kind in ipairs(FHSimulation.getTreatedCategories(category)) do
        if FHSettings.isCategoryOn(kind) and ((FHSimulation.needsProtection(entry, kind)
            and self:getProtection(entry, kind) < FHSettings.get("protectionThreshold"))
            or FHFieldMap:countThreatsInArea(sx, sz, wx, wz, hx, hz, kind) > 0) then
            return true
        end
    end
    return false
end

-- State of a growing field for the overview on the map.
FHSimulation.STATUS = {fine = 1, unprotected = 2, threat = 3}

function FHSimulation:getFieldStatus(entry)
    local status = FHSimulation.STATUS.fine
    for _, category in ipairs(FHThreats.CATEGORIES) do
        if FHSettings.isCategoryOn(category) then
            if self:getActiveThreat(entry, category) ~= nil then
                return FHSimulation.STATUS.threat
            elseif not entry.stageProtected and FHSimulation.needsProtection(entry, category)
                and self:getProtection(entry, category) < FHSettings.get("protectionThreshold") then
                status = FHSimulation.STATUS.unprotected
            end
        end
    end
    return status
end

-- Lowest protection of the growing fields of a farmland, nil without crops
-- that can get threats. Crops without threats of a category leave it out.
function FHSimulation:getFarmlandProtection(farmlandId)
    local disease, pest, found = 1, 1, false
    for _, field in ipairs(FHUtil.getFields()) do
        if field.farmland ~= nil and field.farmland.id == farmlandId then
            local entry = self:getEntry(FHUtil.getFieldId(field))
            if entry ~= nil and entry.cropActive and FHThreats.canGetThreats(entry.cropFruitName) then
                found = true
                if not entry.stageProtected then
                    if FHSimulation.needsProtection(entry, "disease") then
                        disease = math.min(disease, entry.diseaseProtection or 0)
                    end
                    if FHSimulation.needsProtection(entry, "pest") then
                        pest = math.min(pest, entry.pestProtection or 0)
                    end
                end
            end
        end
    end
    if found then
        return disease, pest
    end
    return nil
end

---------------------------------------------------------------------------
-- Alerts
---------------------------------------------------------------------------

-- Alerts about a protection that ended, with its category; all others are
-- about a threat.
FHSimulation.EXPIRED_KINDS = {expiredDisease = "disease", expiredPest = "pest"}
FHSimulation.PRODUCT_TEXT = {disease = "fh_fillType_fungicide", pest = "fh_fillType_insecticide"}

function FHSimulation:alert(field, entry, threat, kind)
    if not FHSettings.isOn("notifications") then
        return
    end
    local message = {
        kind = kind,
        fieldId = FHUtil.getFieldId(field),
        threatKey = threat ~= nil and threat.key or nil,
        fruitName = entry.cropFruitName,
        farmId = FHUtil.getOwnerFarmId(field)
    }
    if FHUtil.isMultiplayer() then
        FHSyncEvent.broadcastAlert(message)
    end
    self:showAlert(message)
end

-- Every player builds the text in their own language.
function FHSimulation:showAlert(message)
    if g_currentMission == nil or (message.farmId ~= nil and FHUtil.getLocalFarmId() ~= message.farmId) then
        return
    end
    local label, crop = FHUtil.getFieldLabel(message.fieldId), FHUtil.getCropTitle(message.fruitName)
    local threat, expired = FHThreats.get(message.threatKey), FHSimulation.EXPIRED_KINDS[message.kind]
    local text = nil
    if expired ~= nil then
        text = string.format(FHUtil.text("fh_alert_" .. message.kind), label, crop, FHUtil.text(FHSimulation.PRODUCT_TEXT[expired]))
    elseif threat ~= nil then
        local textKey = ({severe = "fh_alert_severe", neighbour = "fh_alert_neighbour"})[message.kind] or "fh_alert_new"
        text = string.format(FHUtil.text(textKey), label, crop, FHUtil.text(threat.key), FHUtil.text(FHSimulation.PRODUCT_TEXT[threat.category]))
    else
        return
    end
    -- in the panel of the tips, which stays until the player closes it (the
    -- small notification of the game was easy to miss), unless the player
    -- chose the small notification or no alerts at all
    local style = (FHTips ~= nil and FHTips.getAlertStyle ~= nil) and FHTips:getAlertStyle() or "small"
    if style == "panel" and FHTips.addAlert ~= nil and g_dedicatedServer == nil then
        FHUtil.protect("tips", FHTips.addAlert, FHTips, message.kind, text)
    elseif style ~= "off" then
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_CRITICAL, text)
    end
    if FHTips ~= nil and FHTips.onAlert ~= nil then
        FHUtil.protect("tips", FHTips.onAlert, FHTips, message.kind, message.threatKey)
    end
end

---------------------------------------------------------------------------
-- Admin tools (console)
---------------------------------------------------------------------------

function FHSimulation:forceThreat(fieldId, threatKey, severity)
    local field = FHUtil.getField(fieldId)
    local entry = self:getEntry(fieldId)
    local threat = FHThreats.get(threatKey)
    if field == nil then
        return "Unknown field: " .. tostring(fieldId)
    elseif entry == nil or not entry.cropActive then
        return "Field " .. FHUtil.getFieldLabel(fieldId) .. " has no growing crop"
    elseif threat == nil then
        return "Unknown threat: " .. tostring(threatKey) .. " (see fhList)"
    end

    local slot = FHSimulation.SLOT[threat.category]
    local previous = self:getActiveThreat(entry, threat.category)
    if previous ~= nil then
        FHFieldMap:removeThreat(field, previous.id)
    end
    severity = FHUtil.clamp(tonumber(severity) or 1, 1, FHThreats.MAX_SEVERITY)
    FHFieldMap.cropFilter = self:getCropFilter(entry)
    local placed = self:placeOutbreak(field, threat, severity)
    FHFieldMap.cropFilter = nil
    if placed <= 0 then
        self:clearThreat(entry, threat.category)
        return "Could not place the threat (is the field sprayed against it?)"
    end

    entry[slot.key] = threat.key
    entry[slot.state] = severity
    entry[slot.stageDays] = 0
    entry[slot.used] = true
    return string.format("Field %s: %s, severity %d, %d cells", FHUtil.getFieldLabel(fieldId), threat.key, severity, placed)
end

function FHSimulation:clearFieldThreats(fieldId)
    local field = FHUtil.getField(fieldId)
    local entry = self:getEntry(fieldId)
    if field == nil or entry == nil then
        return "Unknown field: " .. tostring(fieldId)
    end
    FHFieldMap:removeThreat(field, nil)
    self:clearThreat(entry, "disease")
    self:clearThreat(entry, "pest")
    return "Field " .. FHUtil.getFieldLabel(fieldId) .. ": threats removed"
end
