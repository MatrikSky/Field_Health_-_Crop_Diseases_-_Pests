-- Field Health: areas of fields the outlines of the map do not know. The game
-- keeps the outline a field has in the map for good, but players change the
-- land:
--   * land cleared next to a field (forest mulcher) and sown with it belongs to
--     that field, see newExtensionSearch;
--   * field ground made away from every field becomes a field of its own ("own
--     field"), see newOwnSearch. The server finds these fields and gives them a
--     number, the clients get them over the network.
-- Both are read from the terrain, so the player has nothing to set up and no
-- data of the game is changed. The search is spread over many frames.
FHFieldAreas = {}

FHFieldAreas.CHECK_INTERVAL = 500 -- ms between the checks of two fields
FHFieldAreas.CHECK_CELLS = 24 -- cells along the edge, and as many inside, per check
-- A cell looked at on the terrain costs as much as that many cells of a map.
FHFieldAreas.LOOK_WORK = 4
-- Parts narrower than this (m) belong to no field: field ground painted a little
-- beyond the outline, tracks, a single pass of a plow.
FHFieldAreas.STRIP_WIDTH = 8
FHFieldAreas.EXTENSION_MIN_CELLS = 25
FHFieldAreas.EXTENSION_MAX_CELLS = 250000
FHFieldAreas.TOO_LARGE_PAUSE = 10 -- checks left out after a search found more cells than that
FHFieldAreas.OWN_MIN_AREA = 500 -- square metres
FHFieldAreas.OWN_MAX_CELLS = 250000
-- Numbers of own fields, far above the fields of any map and within 16 bits.
FHFieldAreas.OWN_FIRST_ID = 60001
FHFieldAreas.OWN_MAX_FIELDS = 500
-- New own fields are looked for on points this far apart (m).
FHFieldAreas.SCAN_STEP = 8
FHFieldAreas.SCAN_POINTS = 50 -- per frame
FHFieldAreas.SCAN_PAUSE = 15000 -- ms between two passes over the map
-- Ground that is no field (too small, part of a field of the map) is looked at
-- again after this many passes.
FHFieldAreas.SCAN_FORGET = 4
-- Ground is given up as an own field after this many checks without it.
FHFieldAreas.OWN_MAX_MISSES = 3
-- Rows of grapes and olives are no field crop: nobody drives a sprayer there.
FHFieldAreas.VINES = {GRAPE = true, OLIVE = true}

function FHFieldAreas:load()
    self.ready = false
    self.pass = nil
    self.own = {} -- own fields in the order of their numbers
    self.ownById = {}
    self.hidden = {} -- own fields while the setting is off
    self.watched = {} -- what the last search of a field found, see watch
    self.job = nil
    self.timer = FHFieldAreas.CHECK_INTERVAL
    self.checkAt = 0
    self.scan = nil
    self:startScan(0)
end

function FHFieldAreas:unload()
    self:load()
end

-- True when the areas of all fields are known after loading.
function FHFieldAreas:isReady()
    return self.ready == true
end

local function canSearch()
    return g_farmlandManager ~= nil and g_farmlandManager.getFarmlandIdAtWorldPosition ~= nil
end

local function getOpening()
    return math.max(1, math.floor(FHFieldAreas.STRIP_WIDTH * 0.5 / FHFieldMap:getCellSize() + 0.5))
end

function FHFieldAreas:update(dt)
    if FHFieldMap.mapId == nil or g_fieldManager == nil then
        return
    end
    self:applySetting()
    local fields = g_fieldManager:getFields() or {}
    if not self.ready or self.pass.count ~= #fields then
        self:runFirstPass(fields)
        return
    end
    if not canSearch() then
        return
    end
    if self.job ~= nil then
        self:runJob()
        return
    end
    self.timer = self.timer - dt
    if self.timer <= 0 then
        self.timer = FHFieldAreas.CHECK_INTERVAL
        self:checkNextField()
    elseif g_server ~= nil and FHSettings.isOn("ownFields") then
        self:scanForOwnFields(dt)
    end
end

---------------------------------------------------------------------------
-- After loading: cells of all fields, then the areas beyond their outlines
---------------------------------------------------------------------------

function FHFieldAreas:runFirstPass(fields)
    local pass = self.pass
    if pass == nil or pass.count ~= #fields then
        -- also when a map or mod added fields during the game
        pass = {count = #fields, at = 1, index = {}, frames = 0, seconds = 0, longest = 0}
        self.pass, self.ready, self.job = pass, false, nil
        FHFieldMap.cellIndex = nil
    end
    local started = getTimeSec ~= nil and getTimeSec() or nil

    while FHUtil.hasFrameWork() and not self.ready do
        if self.job ~= nil then
            self:runJob()
        elseif pass.search == nil then
            local field = fields[pass.at]
            if field ~= nil then
                FHFieldMap:addToIndex(pass.index, field)
                FHUtil.useFrameWork(#(FHFieldMap:getBaseRuns(field) or {}))
                pass.at = pass.at + 1
            else
                FHFieldMap.cellIndex = pass.index
                pass.search = self:listFieldsToCheck(fields)
                pass.at = 1
            end
        else
            local field = canSearch() and pass.search[pass.at] or nil
            if field ~= nil then
                pass.at = pass.at + 1
                self:startSearch(field)
            else
                self.ready = true
            end
        end
    end

    pass.frames = pass.frames + 1
    if started ~= nil then
        local seconds = getTimeSec() - started
        pass.seconds, pass.longest = pass.seconds + seconds, math.max(pass.longest, seconds)
    end
    if self.ready then
        self:reportFirstPass(fields)
        pass.index, pass.search = nil, nil
    end
end

-- Only fields of players reach beyond the outlines of the map.
function FHFieldAreas:listFieldsToCheck(fields)
    local list = {}
    for _, field in ipairs(fields) do
        if FHUtil.isPlayerField(field) then
            list[#list + 1] = field
        end
    end
    if g_server ~= nil then
        for _, field in ipairs(self.own) do
            list[#list + 1] = field
        end
    end
    return list
end

function FHFieldAreas:reportFirstPass(fields)
    local pass, players, enlarged = self.pass, 0, 0
    for _, field in ipairs(fields) do
        players = players + (FHUtil.isPlayerField(field) and 1 or 0)
        local outline = FHUtil.getOutline(field)
        enlarged = enlarged + ((outline ~= nil and outline.extra ~= nil) and 1 or 0)
    end
    local effort = pass.seconds > 0 and string.format(" (%d frames, %.0f ms in all, at most %.1f ms per frame)",
        pass.frames, pass.seconds * 1000, pass.longest * 1000) or ""
    FHUtil.log("Fields ready: %d of the map (%d of players, %d enlarged), %d made by players%s",
        #fields, players, enlarged, #self.own, effort)
end

---------------------------------------------------------------------------
-- Searching the area of a field
---------------------------------------------------------------------------

local function canGetThreatsAt(wx, wz)
    local fruitIndex = FHRisk.readCropAt(wx, wz)
    if fruitIndex == nil or fruitIndex == 0 or (FruitType ~= nil and fruitIndex == FruitType.UNKNOWN) or g_fruitTypeManager == nil then
        return false
    end
    local desc = g_fruitTypeManager:getFruitTypeByIndex(fruitIndex)
    return desc ~= nil and desc.name ~= nil and FHThreats.canGetThreats(desc.name)
end

-- Cells next to the outline of a field with a crop that can get threats, on
-- its farmland and outside every other field. Cells the field has already stay
-- while they are field ground, so a harvest that begins at the outline does
-- not cut the rest off. nil without an outline.
function FHFieldAreas:newExtensionSearch(field)
    local _, base = FHFieldMap:getBaseRuns(field)
    local farmlandId = field.farmland ~= nil and field.farmland.id or nil
    if base == nil or farmlandId == nil then
        return nil
    end
    local farmlands, size = g_farmlandManager, FHFieldMap.size
    local search = FHSpans.newSearch(size, function(x, z)
        local owner = FHFieldMap:getFieldAtCell(x, z)
        if (owner ~= nil and owner ~= field) or FHSpans.contains(base, x, z) then
            return false
        end
        local wx, wz = FHFieldMap:toWorld(x, z)
        if farmlands:getFarmlandIdAtWorldPosition(wx, wz) ~= farmlandId then
            return false
        end
        local outline = FHUtil.getOutline(field)
        local isKept = outline ~= nil and outline.extra ~= nil and FHSpans.contains(outline.extra, x, z)
        return canGetThreatsAt(wx, wz) or (isKept and FHUtil.isFieldGround(wx, wz) == true)
    end, FHFieldAreas.EXTENSION_MAX_CELLS)
    for z, spans in pairs(FHSpans.border(base, size)) do
        for i = 1, #spans, 2 do
            FHSpans.addStart(search, z, spans[i], spans[i + 1])
        end
    end
    search.base = base
    return search
end

-- Connected field ground of one farmland outside the fields of the map.
-- starts: cells to begin with, {x, z, x, z, ...}.
function FHFieldAreas:newOwnSearch(farmlandId, starts)
    local farmlands = g_farmlandManager
    local search = nil
    search = FHSpans.newSearch(FHFieldMap.size, function(x, z)
        local owner = FHFieldMap:getFieldAtCell(x, z)
        if owner ~= nil and not owner.isOwn then
            if owner.farmland ~= nil and owner.farmland.id == farmlandId then
                search.touchesMapField = true
            end
            return false
        end
        local wx, wz = FHFieldMap:toWorld(x, z)
        return farmlands:getFarmlandIdAtWorldPosition(wx, wz) == farmlandId and FHUtil.isFieldGround(wx, wz) == true
    end, FHFieldAreas.OWN_MAX_CELLS)
    for i = 1, #starts, 2 do
        FHSpans.addStart(search, starts[i + 1], starts[i], starts[i])
    end
    return search
end

-- Begins the search for the area of a field; it ends in finishSearch.
function FHFieldAreas:startSearch(field)
    local search = nil
    if field.isOwn then
        search = self:newOwnSearch(field.farmland.id, self:getStarts(field))
    elseif FHUtil.isPlayerField(field) then
        search = self:newExtensionSearch(field)
    end
    if search ~= nil then
        self.job = {field = field, search = search}
    else
        self.watched[field] = nil
        self:setArea(field, nil)
    end
end

-- Continues the search as long as there is work left in this frame.
function FHFieldAreas:runJob()
    local job = self.job
    repeat
        local done, looked = FHSpans.runSearch(job.search, 32)
        FHUtil.useFrameWork(looked * FHFieldAreas.LOOK_WORK)
        if done then
            self.job = nil
            self:finishSearch(job)
            return
        end
    until not FHUtil.hasFrameWork()
end

-- Searches the area of a field at once. Returns true when it changed.
function FHFieldAreas:refresh(field)
    local before, running = FHUtil.getOutline(field), self.job
    self.job = nil
    self:startSearch(field)
    local job = self.job
    if job ~= nil then
        while not FHSpans.runSearch(job.search, 10000) do end
        self:finishSearch(job)
    end
    self.job = running
    return FHUtil.getOutline(field) ~= before
end

function FHFieldAreas:finishSearch(job)
    local field, search = job.field, job.search
    if field == nil or field.isOwn then
        self:finishOwnSearch(field, search, job.farmlandId)
        return
    end
    if search.tooLarge then
        -- the field keeps the area it had
        self:watch(field, search, search.base)
        return
    end
    local rows = nil
    if search.count >= FHFieldAreas.EXTENSION_MIN_CELLS then
        rows = FHSpans.open(search.rows, getOpening(), FHFieldMap.size, search.base)
        if FHSpans.measure(rows) < FHFieldAreas.EXTENSION_MIN_CELLS then
            rows = nil
        end
    end
    self:watch(field, search, search.base)
    self:setArea(field, rows)
end

-- Gives a field its cells beyond the outline of the map and tells everybody.
function FHFieldAreas:setArea(field, rows)
    local oldRuns, outline = FHFieldMap:getFieldRuns(field), FHUtil.getOutline(field)
    local oldRows = outline ~= nil and outline.extra or nil
    if not FHUtil.setArea(field, rows) then
        return false
    end
    if g_server ~= nil and not field.isOwn then
        -- land that left the field takes no protection or threat into a later season
        for z, spans in pairs(oldRows or {}) do
            local gone = FHSpans.subtract(spans, rows ~= nil and rows[z] or {})
            for i = 1, #gone, 2 do
                FHFieldMap:fillRow(z, gone[i], gone[i + 1], 0)
            end
        end
    end
    local count = rows ~= nil and FHSpans.measure(rows) or 0
    if field.isOwn then
        local cellSize = FHFieldMap:getCellSize()
        field.areaHa = count * cellSize * cellSize / 10000
    end
    FHUtil.trace("Field %s: %d cells beyond the outlines of the map", FHUtil.getFieldLabel(FHUtil.getFieldId(field)), count)
    FHFieldMap:onFieldAreaChanged(field)
    FHDisplayMap:onFieldAreaChanged(field, oldRuns)
    FHSimulation:onFieldAreaChanged(field)
    return true
end

---------------------------------------------------------------------------
-- Regular checks
---------------------------------------------------------------------------

-- Notes where the ground ended and where it did not, so later checks only have
-- to look at a few cells to see that nothing changed.
function FHFieldAreas:watch(field, search, base)
    if search.tooLarge then
        -- searched again only now and then
        self.watched[field] = {pause = FHFieldAreas.TOO_LARGE_PAUSE}
        return
    end
    local area = base ~= nil and FHSpans.join(base, search.rows) or search.rows
    self.watched[field] = {
        accepts = search.accepts,
        outside = FHSpans.listCells(FHSpans.border(area, FHFieldMap.size)),
        inside = FHSpans.toRuns(search.rows)
    }
end

-- Looks at cells spread over the edge and the inside, other ones every time.
function FHFieldAreas:hasChanged(field)
    local watched = self.watched[field]
    if watched == nil then
        return true
    elseif watched.pause ~= nil then
        watched.pause = watched.pause - 1
        return watched.pause <= 0
    end
    -- counted per field: all cells get their turn whatever the number of fields
    watched.checks = (watched.checks or 0) + 1
    local offset = watched.checks
    local outside, inside = watched.outside, watched.inside
    local cells, runs = #outside / 2, #inside / 3
    local step = math.max(1, math.floor(cells / FHFieldAreas.CHECK_CELLS))
    for i = offset % step, cells - 1, step do
        if watched.accepts(outside[i * 2 + 1], outside[i * 2 + 2]) then
            return true
        end
    end
    step = math.max(1, math.floor(runs / FHFieldAreas.CHECK_CELLS))
    for i = offset % step, runs - 1, step do
        local z, first, last = inside[i * 3 + 1], inside[i * 3 + 2], inside[i * 3 + 3]
        if not watched.accepts(first + (offset * 7 + i * 3) % (last - first + 1), z) then
            return true
        end
    end
    FHUtil.useFrameWork(FHFieldAreas.CHECK_CELLS * 2 * FHFieldAreas.LOOK_WORK)
    return false
end

-- Checks one field of a player, or one that reached beyond its outline while
-- it was one.
function FHFieldAreas:checkNextField()
    local fields = g_server ~= nil and FHUtil.getFields() or (g_fieldManager:getFields() or {})
    for _ = 1, math.min(#fields, 50) do
        self.checkAt = self.checkAt % #fields + 1
        local field = fields[self.checkAt]
        if field.isOwn then
            self:checkOwnField(field)
            return
        elseif FHUtil.isPlayerField(field) then
            if self:hasChanged(field) then
                self:startSearch(field)
            end
            return
        elseif self.watched[field] ~= nil then
            self.watched[field] = nil
            self:setArea(field, nil)
            return
        end
    end
end

---------------------------------------------------------------------------
-- Own fields
---------------------------------------------------------------------------

function FHFieldAreas.isOwnId(fieldId)
    return type(fieldId) == "number" and fieldId >= FHFieldAreas.OWN_FIRST_ID
end

function FHFieldAreas:getOwnFields()
    return self.own
end

function FHFieldAreas:getOwnField(fieldId)
    return self.ownById ~= nil and self.ownById[fieldId] or nil
end

-- A field object with the members the mod uses of the fields of the game.
function FHFieldAreas:addOwnField(farmlandId, fieldId)
    local own = self.own
    if fieldId == nil then
        fieldId = FHFieldAreas.OWN_FIRST_ID
        while self:getOwnField(fieldId) ~= nil do
            fieldId = fieldId + 1
        end
    end
    local farmland = g_farmlandManager ~= nil and g_farmlandManager.getFarmlandById ~= nil
        and g_farmlandManager:getFarmlandById(farmlandId) or {id = farmlandId}
    local field = {isOwn = true, fieldId = fieldId, farmland = farmland, areaHa = 0, misses = 0}
    local at = #own + 1
    while at > 1 and own[at - 1].fieldId > fieldId do
        at = at - 1
    end
    table.insert(own, at, field)
    self:onOwnFieldsChanged()
    return field
end

-- The list is a new one after every change, so others notice it.
function FHFieldAreas:onOwnFieldsChanged()
    local own, byId = {}, {}
    for i, field in ipairs(self.own) do
        own[i], byId[field.fieldId] = field, field
    end
    self.own, self.ownById = own, byId
end

function FHFieldAreas:removeOwnField(field)
    self:setArea(field, nil)
    self.watched[field] = nil
    for i, other in ipairs(self.own) do
        if other == field then
            table.remove(self.own, i)
            break
        end
    end
    self:onOwnFieldsChanged()
    FHSimulation:forgetField(field.fieldId)
    if g_server ~= nil then
        FHNetwork:sendOwnField(field, true)
    end
end

-- Cells to begin the search of an own field with: some of its area as it was
-- known last, or those of the savegame.
function FHFieldAreas:getStarts(field)
    local outline = FHUtil.getOutline(field)
    return outline ~= nil and FHFieldAreas.pickStarts(outline.extra) or field.starts or {}
end

-- The middle of the spans on every eighth row and of the longest one. All
-- parts of a field are met, so a road built through it does not cut a part off.
function FHFieldAreas.pickStarts(rows)
    local starts = {}
    for z, spans in pairs(rows) do
        if z % 8 == 0 then
            for i = 1, #spans, 2 do
                starts[#starts + 1], starts[#starts + 2] = math.floor((spans[i] + spans[i + 1]) * 0.5), z
            end
        end
    end
    local x, z = FHSpans.findCentre(rows)
    starts[#starts + 1], starts[#starts + 2] = x, z
    return starts
end

local function isVineyard(rows)
    local runs = FHSpans.toRuns(rows)
    local count = #runs / 3
    local looked, vines = 0, 0
    for i = 0, count - 1, math.max(1, math.floor(count / 40)) do
        local z, first, last = runs[i * 3 + 1], runs[i * 3 + 2], runs[i * 3 + 3]
        -- at another place of every row, rows of vines may run along them
        local fruitIndex = FHRisk.readCropAt(FHFieldMap:toWorld(first + (i * 7) % (last - first + 1), z))
        local desc = fruitIndex ~= nil and g_fruitTypeManager ~= nil and g_fruitTypeManager:getFruitTypeByIndex(fruitIndex) or nil
        looked = looked + 1
        if desc ~= nil and FHFieldAreas.VINES[desc.name] then
            vines = vines + 1
        end
    end
    return vines > 0 and vines >= looked * 0.25
end

-- field nil: ground found by the scan that is no field yet.
function FHFieldAreas:finishOwnSearch(field, search, farmlandId)
    if search.tooLarge then
        -- a field keeps the area it had
        if field ~= nil then
            self:watch(field, search, nil)
        else
            self:reject(search.rows)
        end
        return
    end
    local rows, isNew = nil, false
    if search.count > 0 then
        rows = FHSpans.open(search.rows, getOpening(), FHFieldMap.size)
        local cellSize = FHFieldMap:getCellSize()
        if FHSpans.measure(rows) * cellSize * cellSize < FHFieldAreas.OWN_MIN_AREA or isVineyard(rows) then
            rows = nil
        end
    end

    if field == nil then
        -- new ground at the edge of an own field belongs to it
        field = self:findLargestIn(search.rows, farmlandId)
    end
    if field == nil then
        if rows == nil or search.touchesMapField or #self.own >= FHFieldAreas.OWN_MAX_FIELDS then
            self:reject(search.rows)
            return
        end
        field, isNew = self:addOwnField(farmlandId, nil), true
    elseif rows == nil then
        -- the ground is gone, but the field is only given up when it stays so
        field.misses = field.misses + 1
        if field.misses >= FHFieldAreas.OWN_MAX_MISSES then
            FHUtil.log("Field %s made by a player no longer exists", FHUtil.getFieldLabel(field.fieldId))
            self:removeOwnField(field)
        end
        return
    end

    field = self:mergeOwnFields(field, search.rows)
    field.misses = 0
    self:watch(field, search, nil)
    if field.posX == nil or not FHSpans.contains(rows, FHFieldMap:toCell(field.posX, field.posZ)) then
        field.posX, field.posZ = FHFieldMap:toWorld(FHSpans.findCentre(rows))
    end
    local hasChanged = self:setArea(field, rows)
    if field.hasForeignThreats then
        field.hasForeignThreats = nil
        FHSimulation:healForeignThreats(field)
    end
    if hasChanged then
        if isNew then
            FHUtil.log("Field %s made by a player: %.2f ha", FHUtil.getFieldLabel(field.fieldId), field.areaHa)
            FHUtil.protect("tips", FHTips.onOwnField, FHTips, field)
        end
        FHNetwork:sendOwnField(field, false)
    end
end

-- Ground that is no field is not searched again for a while.
function FHFieldAreas:reject(rows)
    local rejected = self.scan.rejected
    for z, spans in pairs(rows) do
        rejected[z] = FHSpans.unite(rejected[z], spans)
    end
end

-- Own fields of a farmland whose centre lies in the cells.
function FHFieldAreas:listOwnFieldsIn(rows, farmlandId)
    local list = {}
    for _, field in ipairs(self.own) do
        if field.posX ~= nil and field.farmland.id == farmlandId and FHSpans.contains(rows, FHFieldMap:toCell(field.posX, field.posZ)) then
            list[#list + 1] = field
        end
    end
    return list
end

function FHFieldAreas:findLargestIn(rows, farmlandId)
    local largest = nil
    for _, field in ipairs(self:listOwnFieldsIn(rows, farmlandId)) do
        if largest == nil or field.areaHa > largest.areaHa then
            largest = field
        end
    end
    return largest
end

-- Own fields that grew together become one: the largest stays and takes over
-- threats of a kind it does not have. Returns the field that stays.
function FHFieldAreas:mergeOwnFields(field, rows)
    local together = self:listOwnFieldsIn(rows, field.farmland.id)
    local stays, isListed = field, false
    for _, other in ipairs(together) do
        isListed = isListed or other == field
        if other.areaHa > stays.areaHa then
            stays = other
        end
    end
    if not isListed then
        table.insert(together, field)
    end
    for _, other in ipairs(together) do
        if other ~= stays then
            FHUtil.log("Field %s made by a player grew together with field %s", FHUtil.getFieldLabel(other.fieldId), FHUtil.getFieldLabel(stays.fieldId))
            FHSimulation:takeOverField(stays.fieldId, other.fieldId)
            self:removeOwnField(other)
            stays.hasForeignThreats = true
        end
    end
    return stays
end

function FHFieldAreas:checkOwnField(field)
    if not FHUtil.isPlayerField(field) then
        -- the land was sold
        self:removeOwnField(field)
    elseif self:hasChanged(field) then
        self:startSearch(field)
    end
end

-- Looks for field ground without a field on the land of players.
function FHFieldAreas:startScan(pause)
    local step = 4
    if FHFieldMap.size ~= nil then
        step = math.max(2, math.floor(FHFieldAreas.SCAN_STEP / FHFieldMap:getCellSize() + 0.5))
    end
    local passes = self.scan ~= nil and self.scan.passes + 1 or 0
    local rejected = self.scan ~= nil and self.scan.rejected or {}
    if passes % FHFieldAreas.SCAN_FORGET == 0 then
        rejected = {}
    end
    -- the grid moves from pass to pass, so narrow ground is met as well
    local shift = passes % step
    self.scan = {passes = passes, rejected = rejected, step = step, x = shift, z = shift, shift = shift, pause = pause, land = nil}
end

local function listPlayerLand()
    local land = {}
    local farmlands = g_farmlandManager.getFarmlands ~= nil and g_farmlandManager:getFarmlands() or {}
    for _, farmland in pairs(farmlands) do
        if farmland.id ~= nil and FHUtil.isPlayerFarm(g_farmlandManager:getFarmlandOwner(farmland.id)) then
            land[farmland.id] = true
        end
    end
    return land
end

function FHFieldAreas:scanForOwnFields(dt)
    local scan = self.scan
    if scan.pause > 0 then
        scan.pause = scan.pause - dt
        return
    end
    if scan.land == nil then
        scan.land = listPlayerLand()
        if next(scan.land) == nil then
            self:startScan(FHFieldAreas.SCAN_PAUSE)
            return
        end
    end
    local farmlands, size = g_farmlandManager, FHFieldMap.size
    for _ = 1, FHFieldAreas.SCAN_POINTS do
        if scan.x >= size then
            scan.x, scan.z = scan.shift, scan.z + scan.step
        end
        if scan.z >= size then
            self:startScan(FHFieldAreas.SCAN_PAUSE)
            break
        end
        local x, z = scan.x, scan.z
        scan.x = x + scan.step
        local wx, wz = FHFieldMap:toWorld(x, z)
        local farmlandId = farmlands:getFarmlandIdAtWorldPosition(wx, wz)
        if scan.land[farmlandId] and FHFieldMap:getFieldAtCell(x, z) == nil and not FHSpans.contains(scan.rejected, x, z)
            and FHUtil.isFieldGround(wx, wz) then
            self.job = {farmlandId = farmlandId, search = self:newOwnSearch(farmlandId, {x, z})}
            break
        end
    end
    FHUtil.useFrameWork(FHFieldAreas.SCAN_POINTS)
end

-- Whether no field took the cells meanwhile (a look at every fourth one).
local function isFree(rows)
    for z, spans in pairs(rows) do
        for i = 1, #spans, 2 do
            for x = spans[i], spans[i + 1], 4 do
                if FHFieldMap:getFieldAtCell(x, z) ~= nil then
                    return false
                end
            end
        end
    end
    return true
end

-- With the setting off the own fields are kept aside, also in the savegame.
function FHFieldAreas:applySetting()
    if g_server == nil then
        return
    end
    local isOn = FHSettings.isOn("ownFields")
    if not isOn and self.own[1] ~= nil then
        self.job = nil
        for _, field in ipairs(self.own) do
            local outline = FHUtil.getOutline(field)
            field.starts, field.rows = self:getStarts(field), outline ~= nil and outline.extra or field.rows
            self.watched[field] = nil
            self:setArea(field, nil)
            FHNetwork:sendOwnField(field, true)
        end
        self.hidden, self.own = self.own, {}
        self:onOwnFieldsChanged()
    elseif isOn and self.hidden[1] ~= nil then
        self.own, self.hidden = self.hidden, {}
        self:onOwnFieldsChanged()
        -- with the area they had at once: without cells their threats would count as gone
        for _, field in ipairs(self.own) do
            if field.rows ~= nil and isFree(field.rows) and self:setArea(field, field.rows) then
                FHNetwork:sendOwnField(field, false)
            end
            field.rows = nil
        end
        self:startScan(0)
    end
end

---------------------------------------------------------------------------
-- Savegame and network
---------------------------------------------------------------------------

-- Numbers per part of an area in the savegame, so no text gets long.
FHFieldAreas.SAVED_NUMBERS = 150

-- For the savegame: {fieldId, farmlandId, starts, area} of every own field,
-- starts as text with the cells in metres, so they do not depend on the field
-- map. area: the cells as runs, in parts. With the starts alone a neighbour
-- field that grew up to it would take the whole ground after loading.
function FHFieldAreas:listForSaving()
    local list = {}
    for _, fields in ipairs({self.own or {}, self.hidden or {}}) do
        for _, field in ipairs(fields) do
            local parts = {}
            local starts = self:getStarts(field)
            for i = 1, #starts, 2 do
                local x, z = FHFieldMap:toWorld(starts[i], starts[i + 1])
                parts[#parts + 1] = string.format("%.1f %.1f", x, z)
            end
            if parts[1] ~= nil then
                local outline = FHUtil.getOutline(field)
                local rows, area = outline ~= nil and outline.extra or field.rows, {}
                for i, part in ipairs(FHNetwork.split(rows ~= nil and FHSpans.toRuns(rows) or {}, FHFieldAreas.SAVED_NUMBERS)) do
                    area[i] = table.concat(part, " ")
                end
                list[#list + 1] = {fieldId = field.fieldId, farmlandId = field.farmland.id, starts = table.concat(parts, " "), area = area}
            end
        end
    end
    return list
end

-- An own field of the savegame; its area is searched right after loading.
-- area: the cells it had, nil when they are of another size.
function FHFieldAreas:restore(fieldId, farmlandId, text, area)
    local starts, numbers = {}, {}
    for number in string.gmatch(text or "", "%S+") do
        numbers[#numbers + 1] = tonumber(number)
    end
    for i = 1, #numbers - 1, 2 do
        starts[#starts + 1], starts[#starts + 2] = FHFieldMap:toCell(numbers[i], numbers[i + 1])
    end
    if not FHFieldAreas.isOwnId(fieldId) or farmlandId == nil or starts[1] == nil or self:getOwnField(fieldId) ~= nil then
        return false
    end
    local field = self:addOwnField(farmlandId, fieldId)
    field.starts = starts
    field.posX, field.posZ = FHFieldMap:toWorld(starts[#starts - 1], starts[#starts])
    local rows, run = {}, {}
    for number in string.gmatch(area or "", "%d+") do
        run[#run + 1] = tonumber(number)
        if #run == 3 then
            if run[1] < FHFieldMap.size and run[2] <= run[3] and run[3] < FHFieldMap.size then
                FHSpans.add(rows, run[1], run[2], run[3])
            end
            run = {}
        end
    end
    if next(rows) ~= nil then
        self:setArea(field, rows)
    end
    return true
end

-- On a client: an own field or a part of its area from the server.
function FHFieldAreas:receiveOwnField(data)
    if self.own == nil or not FHFieldAreas.isOwnId(data.fieldId) then
        return
    end
    local field = self:getOwnField(data.fieldId)
    if data.isRemoved then
        if field ~= nil then
            self:removeOwnField(field)
        end
        return
    end
    field = field or self:addOwnField(data.farmlandId, data.fieldId)
    if data.isFirst then
        field.incoming = {}
    end
    for i = 1, #data.runs, 3 do
        FHSpans.add(field.incoming or {}, data.runs[i], data.runs[i + 1], data.runs[i + 2])
    end
    if data.isLast and field.incoming ~= nil then
        field.posX, field.posZ = FHFieldMap:toWorld(data.x, data.z)
        self:setArea(field, field.incoming)
        field.incoming = nil
        FHUtil.protect("tips", FHTips.onOwnField, FHTips, field)
    end
end
