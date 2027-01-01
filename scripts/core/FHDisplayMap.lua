-- Field Health: what the in-game map and the minimap show. Only growing crops
-- that can get threats on fields of the local farm are drawn (on a field split
-- into crops only the cells of the season crop, and nothing where the field has
-- no field ground). One bit vector map holds a value per
-- layer, a second one the threat id of each cell:
--   protection (bits 0-1): 1 = not sprayed, 2 = one product, 3 = both products
--   disease    (bits 2-4): 1 = healthy, 2..4 = severity low, medium, high
--   pest       (bits 5-7): same as disease
--   field      (bits 8-9): state of the whole field (FHSimulation.STATUS)
FHDisplayMap = {}

FHDisplayMap.BITS = 10
FHDisplayMap.LAYERS = {
    protection = {first = 0, bits = 2},
    disease = {first = 2, bits = 3},
    pest = {first = 5, bits = 3},
    field = {first = 8, bits = 2},
    threatType = {first = 0, bits = FHThreats.ID_BITS, typeMap = true}
}
-- Fields are checked this often for sowing, harvest and owner changes (ms).
FHDisplayMap.SCAN_INTERVAL = 1000
-- Shown fields are checked this often for a second crop or a harvested part
-- (ms), a few per frame because each check reads the terrain.
FHDisplayMap.MIXED_INTERVAL = 15000
FHDisplayMap.CHECKS_PER_FRAME = 3
-- A look at the terrain counts as that many cells for the work of a frame.
FHDisplayMap.TEST_WORK = 3

function FHDisplayMap:load()
    self.revision = 0
    self:forgetFields()
    self.mixedTimer = FHDisplayMap.MIXED_INTERVAL
    self.valueMapId, self.typeMapId = nil, nil
    -- a dedicated server shows no map
    if g_dedicatedServer ~= nil then
        return
    end
    local size = FHFieldMap.size
    self.valueMapId = createBitVectorMap("FieldHealthDisplay")
    loadBitVectorMapNew(self.valueMapId, size, size, FHDisplayMap.BITS, false)
    self.typeMapId = createBitVectorMap("FieldHealthDisplayTypes")
    loadBitVectorMapNew(self.typeMapId, size, size, FHThreats.ID_BITS, false)
end

function FHDisplayMap:unload()
    if self.valueMapId ~= nil then
        delete(self.valueMapId)
        delete(self.typeMapId)
    end
    self.valueMapId, self.typeMapId = nil, nil
    self:forgetFields()
end

function FHDisplayMap:forgetFields()
    self.visible = {} -- what a field shows: {[field id] = text}, nil = not drawn
    self.views = {} -- how its cells are drawn: {test, fullProtection, enough, status}
    self.crops = {} -- grid points with the crop: {crop, count, points, isOld}
    self.jobs = {}
    self.scanTimer = 0
end

-- Display value and threat id of a field cell (see the layer table above),
-- worked out once for every value a cell of the field map can have.
local valueOf, threatOf, protectionOf = {}, {}, {}

local function translate(raw)
    local severity, threatId, protection = FHFieldMap.split(raw)
    local threat = severity > 0 and FHThreats.getById(threatId) or nil
    local protectionValue = protection == 0 and 1 or (protection == 3 and 3 or 2)
    local disease = (threat ~= nil and threat.category == "disease") and severity + 1 or 1
    local pest = (threat ~= nil and threat.category == "pest") and severity + 1 or 1
    valueOf[raw] = protectionValue + disease * 4 + pest * 32
    threatOf[raw] = threat ~= nil and threatId or 0
    protectionOf[raw] = protection
end

-- Draws cells of a row the way their field is shown (view nil = erased);
-- equal neighbours are written at once.
function FHDisplayMap:drawCells(view, z, first, last)
    local start, startValue, startThreat = first, nil, nil
    local function write(to)
        FHFieldMap.fillCells(self.valueMapId, z, start, to, FHDisplayMap.BITS, startValue)
        FHFieldMap.fillCells(self.typeMapId, z, start, to, FHThreats.ID_BITS, startThreat)
    end
    if view == nil then
        startValue, startThreat = 0, 0
        write(last)
        return
    end
    for x = first, last do
        local value, threatId = 0, 0
        if view.test(FHFieldMap:toWorld(x, z)) then
            local raw = FHFieldMap:readRaw(x, z)
            if valueOf[raw] == nil then
                translate(raw)
            end
            value, threatId = valueOf[raw], threatOf[raw]
            if view.fullProtection or protectionOf[raw] == view.enough then
                value = value - value % 4 + 3
            end
            value = value + view.status * 256
        end
        if value ~= startValue or threatId ~= startThreat then
            if startValue ~= nil then
                write(x - 1)
            end
            start, startValue, startThreat = x, value, threatId
        end
    end
    write(last)
end

-- Protection bits that are enough for a crop with threats of one category
-- only (1 pest, 2 disease); nil when it takes both products.
local function getEnough(entry)
    local disease, pest = FHSimulation.needsProtection(entry, "disease"), FHSimulation.needsProtection(entry, "pest")
    if disease == pest then
        return nil
    end
    return disease and 2 or 1
end

-- Season crop the field shows, nil = not drawn.
function FHDisplayMap:getShownCrop(field)
    local entry = FHSimulation:getEntry(FHUtil.getFieldId(field))
    -- a player without a farm has the same number as fields without an owner
    if entry == nil or entry.cropActive ~= true or FHUtil.getOwnerFarmId(field) ~= FHUtil.getLocalFarmId()
        or not FHUtil.isPlayerField(field) or not FHThreats.canGetThreats(entry.cropFruitName) then
        return nil
    end
    return entry.cropFruitName or "?"
end

local function isGround(x, z)
    return FHUtil.isFieldGround(x, z) ~= false
end

-- A cell of the field map changed.
function FHDisplayMap:onCellChanged(x, z)
    if self.valueMapId == nil or next(self.visible) == nil then
        return
    end
    local fieldId = FHUtil.getFieldId(FHFieldMap:getFieldAtCell(x, z))
    if fieldId ~= nil and self.visible[fieldId] ~= nil then
        self:drawCells(self.views[fieldId], z, x, x)
        self.revision = self.revision + 1
    end
end

-- Cells of a row changed (from the server); drawn over the next frames.
function FHDisplayMap:onRowChanged(z, first, last)
    if self.valueMapId == nil or next(self.visible) == nil then
        return
    end
    local field = FHFieldMap:getFieldAtCell(first, z)
    if field ~= FHFieldMap:getFieldAtCell(last, z) then
        for x = first, last do
            self:onCellChanged(x, z)
        end
        return
    end
    local fieldId = FHUtil.getFieldId(field)
    if fieldId == nil or self.visible[fieldId] == nil then
        return
    end
    local job = self.jobs[#self.jobs]
    if job == nil or job.fieldId ~= fieldId or not job.isParts then
        job = {fieldId = fieldId, runs = {}, at = 1, isParts = true}
        table.insert(self.jobs, job)
    end
    local runs = job.runs
    runs[#runs + 1], runs[#runs + 2], runs[#runs + 3] = z, first, last
end

-- Many cells of a field changed: it is drawn again over the next frames.
function FHDisplayMap:onFieldChanged(field)
    local fieldId = FHUtil.getFieldId(field)
    if self.valueMapId ~= nil and fieldId ~= nil and self.visible[fieldId] ~= nil then
        self:queueField(fieldId, FHFieldMap:getFieldRuns(field))
    end
end

-- The area of a field changed: the old area (its runs) is erased and the
-- field drawn again at the next scan.
function FHDisplayMap:onFieldAreaChanged(field, oldRuns)
    local fieldId = FHUtil.getFieldId(field)
    if self.valueMapId == nil or fieldId == nil then
        return
    end
    self.crops[fieldId] = nil
    if self.visible[fieldId] ~= nil then
        self:queueField(fieldId, oldRuns, true)
        self.visible[fieldId], self.views[fieldId] = nil, nil
        self.scanTimer = 0
    end
end

-- Everything is drawn again, e.g. after the field map was replaced.
function FHDisplayMap:reset()
    if self.valueMapId == nil then
        return
    end
    FHFieldMap.clearMap(self.valueMapId, FHFieldMap.size, FHDisplayMap.BITS)
    FHFieldMap.clearMap(self.typeMapId, FHFieldMap.size, FHThreats.ID_BITS)
    self:forgetFields()
    self.revision = self.revision + 1
end

function FHDisplayMap:update(dt)
    if self.valueMapId == nil or FHSimulation.fields == nil then
        return
    end

    self.mixedTimer = self.mixedTimer - dt
    if self.mixedTimer <= 0 then
        self.mixedTimer = FHDisplayMap.MIXED_INTERVAL
        for _, crop in pairs(self.crops) do
            crop.isOld = true
        end
        self.scanTimer = 0
    end
    self.scanTimer = self.scanTimer - dt
    -- the areas of the fields are searched first after loading
    if self.scanTimer <= 0 and FHFieldAreas:isReady() and self:scan() then
        self.scanTimer = FHDisplayMap.SCAN_INTERVAL
    end

    self:runJobs()
end

-- Compares what every field shows with what it should show. Returns false
-- while fields are left whose crop still has to be looked at.
function FHDisplayMap:scan()
    local checks, complete = FHDisplayMap.CHECKS_PER_FRAME, true
    for _, field in ipairs(FHUtil.getFields()) do
        local fieldId = FHUtil.getFieldId(field)
        if fieldId ~= nil then
            local name = self:getShownCrop(field)
            local crop = name ~= nil and self.crops[fieldId] or nil
            if name ~= nil and (crop == nil or crop.name ~= name or crop.isOld) then
                if checks > 0 then
                    checks = checks - 1
                    local count, points = FHRisk.countCropPoints(field, name)
                    crop = {name = name, count = count, points = points}
                    self.crops[fieldId] = crop
                else
                    complete = false
                end
            end
            if name == nil then
                self.crops[fieldId] = nil
                self:setView(field, fieldId, nil)
            elseif crop ~= nil and crop.name == name then
                self:setView(field, fieldId, crop)
            end
        end
    end
    return complete
end

function FHDisplayMap:setView(field, fieldId, crop)
    local text, entry, status, enough = nil, FHSimulation:getEntry(fieldId), 0, nil
    if crop ~= nil and entry ~= nil then
        -- while a part is harvested the number of points changes and the
        -- field is drawn again
        local isPart = crop.count < crop.points
        status, enough = FHSimulation:getFieldStatus(entry), getEnough(entry)
        text = crop.name .. "|" .. (isPart and "part" .. crop.count or "all") .. (entry.stageProtected and "|ripe" or "")
            .. (enough ~= nil and "|one" .. enough or "") .. "|" .. status
    end
    if text == self.visible[fieldId] then
        return
    end
    self.visible[fieldId] = text
    self.views[fieldId] = nil
    if crop ~= nil and entry ~= nil then
        local filter = crop.count < crop.points and FHSimulation:getCropFilter(entry) or nil
        self.views[fieldId] = {test = filter or isGround, fullProtection = entry.stageProtected == true, enough = enough, status = status}
    end
    self:queueField(fieldId, FHFieldMap:getFieldRuns(field))
end

-- isErased: the cells no longer belong to the field.
function FHDisplayMap:queueField(fieldId, runs, isErased)
    if runs == nil or runs[1] == nil then
        return
    end
    for _, job in ipairs(self.jobs) do
        if job.fieldId == fieldId and job.runs == runs and job.at == 1 and job.isErased == isErased then
            return
        end
    end
    table.insert(self.jobs, {fieldId = fieldId, runs = runs, at = 1, isErased = isErased})
end

function FHDisplayMap:runJobs()
    if self.jobs[1] == nil then
        return
    end
    while self.jobs[1] ~= nil and FHUtil.hasFrameWork() do
        local job = self.jobs[1]
        local runs, at = job.runs, job.at
        local view = not job.isErased and self.views[job.fieldId] or nil
        self:drawCells(view, runs[at], runs[at + 1], runs[at + 2])
        FHUtil.useFrameWork((runs[at + 2] - runs[at + 1] + 1) * (view ~= nil and FHDisplayMap.TEST_WORK or 0.1))
        job.at = at + 3
        if runs[at + 3] == nil then
            table.remove(self.jobs, 1)
        end
    end
    self.revision = self.revision + 1
end
