-- Field Health: one bit vector map over the whole terrain with the state of
-- every cell (about 2 x 2 m on a 2 km map):
--   bits 0-1  severity of a threat (0 = healthy, 1..3)
--   bits 2-7  id of the threat (FHThreats)
--   bits 8-9  spray protection (1 = insecticide, 2 = fungicide)
FHFieldMap = {}

FHFieldMap.SIZE = 1024
FHFieldMap.FILENAME = "fieldHealthMap.grle"
FHFieldMap.SEVERITY = {first = 0, bits = 2}
FHFieldMap.THREAT = {first = 2, bits = FHThreats.ID_BITS}
FHFieldMap.PROTECTION = {first = 2 + FHThreats.ID_BITS, bits = 2}
FHFieldMap.BITS = 2 + FHThreats.ID_BITS + 2
FHFieldMap.PROTECTION_BIT = {pest = 1, disease = 2}
-- Earlier layouts by their number of bits: bits of the threat id (the
-- severity always comes first, the protection last).
FHFieldMap.OLD_LAYOUTS = {[9] = {threatBits = 5}}
-- Patch shape: how much noise frays the edge (share of the radius) and how
-- many healthy gaps stay inside, mostly towards the edge.
FHFieldMap.EDGE_NOISE = 0.35
FHFieldMap.GAP_SHARE = 0.3

local function terrainSize()
    return g_currentMission ~= nil and g_currentMission.terrainSize or 2048
end

local function hasBit(value, bit)
    return bit ~= nil and bit > 0 and value % (bit * 2) >= bit
end

local THREAT_FACTOR = 2 ^ FHFieldMap.THREAT.first
local THREAT_IDS = 2 ^ FHFieldMap.THREAT.bits
local PROTECTION_FACTOR = 2 ^ FHFieldMap.PROTECTION.first

local function compose(severity, threatId, protection)
    return severity + (severity > 0 and threatId or 0) * THREAT_FACTOR + protection * PROTECTION_FACTOR
end

-- Parts of a whole cell value: severity, threat id (0 for healthy cells), protection.
function FHFieldMap.split(value)
    local severity = value % 4
    return severity, severity > 0 and math.floor(value / THREAT_FACTOR) % THREAT_IDS or 0, math.floor(value / PROTECTION_FACTOR)
end
local split = FHFieldMap.split

---------------------------------------------------------------------------
-- Writing to bit vector maps
---------------------------------------------------------------------------

local function writePoint(mapId, x, z, bits, value)
    if setBitVectorMapPoint ~= nil then
        setBitVectorMapPoint(mapId, x, z, 0, bits, value)
    else
        setBitVectorMapParallelogram(mapId, x, z, 1, 0, 0, 1, 0, bits, value)
    end
end

-- Filling a part of a row in one call is much faster than cell by cell, but
-- the engine function for it is not documented. It is tried once on a small
-- map; unless exactly the wanted cells change, cells are written one by one.
function FHFieldMap.testRowFill()
    if setBitVectorMapParallelogram == nil then
        return false
    end
    local size, bits, value = 16, FHFieldMap.BITS, 2 ^ FHFieldMap.BITS - 3
    local mapId = createBitVectorMap("FieldHealthTest")
    local ok, result = pcall(function()
        loadBitVectorMapNew(mapId, size, size, bits, false)
        setBitVectorMapParallelogram(mapId, 3, 5, 6, 0, 0, 1, 0, bits, value)
        for z = 0, size - 1 do
            for x = 0, size - 1 do
                local wanted = (z == 5 and x >= 3 and x <= 8) and value or 0
                if getBitVectorMapPoint(mapId, x, z, 0, bits) ~= wanted then
                    return false
                end
            end
        end
        return true
    end)
    delete(mapId)
    return ok and result == true
end

-- Writes a value into the cells first..last of a row of a bit vector map.
function FHFieldMap.fillCells(mapId, z, first, last, bits, value)
    if first < last and FHFieldMap.rowFill then
        setBitVectorMapParallelogram(mapId, first, z, last - first + 1, 0, 0, 1, 0, bits, value)
        return
    end
    for x = first, last do
        writePoint(mapId, x, z, bits, value)
    end
end

function FHFieldMap.clearMap(mapId, size, bits)
    for z = 0, size - 1 do
        if FHFieldMap.rowFill then
            FHFieldMap.fillCells(mapId, z, 0, size - 1, bits, 0)
        else
            for x = 0, size - 1 do
                if (getBitVectorMapPoint(mapId, x, z, 0, bits) or 0) ~= 0 then
                    writePoint(mapId, x, z, bits, 0)
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Lifecycle and persistence
---------------------------------------------------------------------------

function FHFieldMap:load(directory)
    FHFieldMap.rowFill = FHFieldMap.testRowFill()
    if not FHFieldMap.rowFill then
        FHUtil.log("Rows of cells cannot be written at once in this version of the game; cells are written one by one")
    end
    self.mapId = createBitVectorMap("FieldHealthMap")
    local loaded = false
    local path = directory ~= nil and (directory .. "/" .. FHFieldMap.FILENAME) or nil
    if path ~= nil and fileExists(path) then
        -- the savegame data names the layout the map was saved with
        local bits = FHSavegame.getMapBits(directory) or FHFieldMap.BITS
        local known = bits == FHFieldMap.BITS or FHFieldMap.OLD_LAYOUTS[bits] ~= nil
        loaded = known and loadBitVectorMapFromFile(self.mapId, path, bits) == true
        local width, height = getBitVectorMapSize(self.mapId)
        if not loaded or (width or 0) < 2 or width ~= height then
            FHUtil.log("Ignoring unreadable %s", FHFieldMap.FILENAME)
            delete(self.mapId)
            self.mapId = createBitVectorMap("FieldHealthMap")
            loaded = false
        elseif bits ~= FHFieldMap.BITS then
            self:convertLayout(bits, width)
        end
    end
    if not loaded then
        loadBitVectorMapNew(self.mapId, FHFieldMap.SIZE, FHFieldMap.SIZE, FHFieldMap.BITS, false)
    end

    self.size = getBitVectorMapSize(self.mapId)
    self.loadedFromFile = loaded
    self.revision = 0
    self:dropPending()
    -- rows with threat cells per field (see eachThreatCell)
    self.threatRows = {}
    self.cellIndex = nil
    return loaded
end

-- Moves every cell of a map saved with an earlier layout into the current one.
function FHFieldMap:convertLayout(oldBits, size)
    local threatBits = FHFieldMap.OLD_LAYOUTS[oldBits].threatBits
    local oldId = self.mapId
    self.mapId = createBitVectorMap("FieldHealthMap")
    loadBitVectorMapNew(self.mapId, size, size, FHFieldMap.BITS, false)
    local cells = 0
    for z = 0, size - 1 do
        for x = 0, size - 1 do
            local value = getBitVectorMapPoint(oldId, x, z, 0, oldBits) or 0
            if value ~= 0 then
                local severity = value % 4
                local threatId = math.floor(value / 4) % (2 ^ threatBits)
                local protection = math.floor(value / 2 ^ (2 + threatBits)) % 4
                local converted = severity + threatId * 2 ^ FHFieldMap.THREAT.first + protection * 2 ^ FHFieldMap.PROTECTION.first
                writePoint(self.mapId, x, z, FHFieldMap.BITS, converted)
                cells = cells + 1
            end
        end
    end
    delete(oldId)
    FHUtil.log("Converted %s to the new layout (%d cells)", FHFieldMap.FILENAME, cells)
end

function FHFieldMap:unload()
    if self.mapId ~= nil then
        delete(self.mapId)
    end
    self.mapId = nil
    self:dropPending()
    self.threatRows = nil
    self.cellIndex = nil
end

function FHFieldMap:save(directory)
    if self.mapId ~= nil and directory ~= nil then
        saveBitVectorMapToFile(self.mapId, directory .. "/" .. FHFieldMap.FILENAME)
    end
end

---------------------------------------------------------------------------
-- Coordinates
---------------------------------------------------------------------------

function FHFieldMap:getCellSize()
    return terrainSize() / (self.size or FHFieldMap.SIZE)
end

function FHFieldMap:toCell(worldX, worldZ)
    local size, terrain = self.size, terrainSize()
    local x = math.floor((worldX / terrain + 0.5) * size)
    local z = math.floor((worldZ / terrain + 0.5) * size)
    return FHUtil.clamp(x, 0, size - 1), FHUtil.clamp(z, 0, size - 1)
end

function FHFieldMap:toWorld(x, z)
    local size, terrain = self.size, terrainSize()
    return ((x + 0.5) / size - 0.5) * terrain, ((z + 0.5) / size - 0.5) * terrain
end

---------------------------------------------------------------------------
-- Cells
---------------------------------------------------------------------------

local function read(mapId, x, z, channel)
    return getBitVectorMapPoint(mapId, x, z, channel.first, channel.bits) or 0
end

function FHFieldMap:readRaw(x, z)
    return self.mapId ~= nil and (getBitVectorMapPoint(self.mapId, x, z, 0, FHFieldMap.BITS) or 0) or 0
end

-- Writes the whole cell value and shows it on the maps at once.
function FHFieldMap:writeRaw(x, z, value)
    if self.mapId == nil or self:readRaw(x, z) == value then
        return false
    end
    writePoint(self.mapId, x, z, FHFieldMap.BITS, value)
    self.revision = self.revision + 1
    if g_server ~= nil and FHUtil.isMultiplayer() then
        self.pending[z * self.size + x] = true
    end
    FHDisplayMap:onCellChanged(x, z)
    return true
end

-- Writes one value into the cells first..last of a row. Whoever calls it has
-- the field drawn again (FHDisplayMap:onFieldChanged).
function FHFieldMap:fillRow(z, first, last, value)
    FHFieldMap.fillCells(self.mapId, z, first, last, FHFieldMap.BITS, value)
    self.revision = self.revision + 1
    if g_server ~= nil and FHUtil.isMultiplayer() then
        local rows = self.pendingRows
        rows[#rows + 1], rows[#rows + 2], rows[#rows + 3] = z, first, last
    end
end

-- severity, threat id (0 for healthy cells)
function FHFieldMap:getThreat(x, z)
    if self.mapId == nil then
        return 0, 0
    end
    local severity = read(self.mapId, x, z, FHFieldMap.SEVERITY)
    return severity, severity > 0 and read(self.mapId, x, z, FHFieldMap.THREAT) or 0
end

function FHFieldMap:getProtection(x, z)
    return self.mapId ~= nil and read(self.mapId, x, z, FHFieldMap.PROTECTION) or 0
end

function FHFieldMap:isProtected(x, z, category)
    return hasBit(self:getProtection(x, z), FHFieldMap.PROTECTION_BIT[category])
end

-- Sets the threat of a cell. Cells sprayed against the threat's category
-- never get infected. Returns true when the cell changed.
function FHFieldMap:setThreat(x, z, severity, threatId)
    severity = FHUtil.clamp(severity, 0, FHThreats.MAX_SEVERITY)
    if severity > 0 then
        local threat = FHThreats.getById(threatId)
        if threat == nil or self:isProtected(x, z, threat.category) then
            return false
        end
    end
    return self:writeRaw(x, z, compose(severity, threatId, self:getProtection(x, z)))
end

function FHFieldMap:setProtection(x, z, protection)
    local severity, threatId = self:getThreat(x, z)
    return self:writeRaw(x, z, compose(severity, threatId, protection))
end

-- A threat may cover healthy cells and its own cells of lower severity;
-- cells of another threat stay as they are.
-- While the simulation works on a field it sets cropFilter(worldX, worldZ):
-- threats only go where the crop of the season grows, not on parts of the
-- field with another crop or bare soil, nor on a farmyard built on the field.
function FHFieldMap:canInfect(x, z, severity, threatId)
    local current, currentId = self:getThreat(x, z)
    if current ~= 0 and (currentId ~= threatId or current >= severity) then
        return false
    end
    return self:hasCrop(self:toWorld(x, z))
end

function FHFieldMap:hasCrop(x, z)
    if self.cropFilter ~= nil then
        return self.cropFilter(x, z)
    end
    return FHUtil.isFieldGround(x, z) ~= false
end

function FHFieldMap:clearAll()
    if self.mapId ~= nil then
        FHFieldMap.clearMap(self.mapId, self.size, FHFieldMap.BITS)
        self.revision = self.revision + 1
        FHDisplayMap:reset()
    end
end

---------------------------------------------------------------------------
-- Iteration
---------------------------------------------------------------------------

-- The cells of a field as runs along the rows (z, first x, last x, ...),
-- found once and kept with the outline of the field.
local function isCurrent(self, runs)
    return runs ~= nil and runs.size == self.size and runs.terrain == terrainSize()
end

-- Cells whose centre lies in an outline given by its points (x, z, x, z, ...).
-- Every edge notes where it crosses the rows; between an odd and the next even
-- crossing the row is inside. The result is the same as testing every cell
-- against the outline, at a fraction of the work.
local function findOutlineCells(points, size, terrain)
    local crossings = {}
    local xj, zj = points[#points - 1], points[#points]
    for i = 1, #points - 1, 2 do
        local xi, zi = points[i], points[i + 1]
        if zi ~= zj then
            local low, high = math.min(zi, zj), math.max(zi, zj)
            local from = math.max(math.floor((low / terrain + 0.5) * size - 0.5), 0)
            local to = math.min(math.ceil((high / terrain + 0.5) * size - 0.5), size - 1)
            for z = from, to do
                local wz = ((z + 0.5) / size - 0.5) * terrain
                if (zi > wz) ~= (zj > wz) then
                    local row = crossings[z] or {}
                    row[#row + 1] = (xj - xi) * (wz - zi) / (zj - zi) + xi
                    crossings[z] = row
                end
            end
        end
        xj, zj = xi, zi
    end

    local rows = {}
    for z, row in pairs(crossings) do
        table.sort(row)
        for i = 1, #row - 1, 2 do
            local first = math.max(math.ceil((row[i] / terrain + 0.5) * size - 0.5), 0)
            local last = math.min(math.ceil((row[i + 1] / terrain + 0.5) * size - 0.5) - 1, size - 1)
            if first <= last then
                FHSpans.add(rows, z, first, last)
            end
        end
    end
    return rows
end

-- Cells (FHSpans) and runs of the outline of the map alone: runs, rows.
function FHFieldMap:getBaseRuns(field)
    local outline = FHUtil.getBaseOutline(field)
    if outline == nil or self.mapId == nil then
        return nil
    end
    if not isCurrent(self, outline.cellRuns) then
        outline.cellRows = findOutlineCells(outline.points, self.size, terrainSize())
        outline.cellRuns = FHSpans.toRuns(outline.cellRows)
        outline.cellRuns.size, outline.cellRuns.terrain = self.size, terrainSize()
    end
    return outline.cellRuns, outline.cellRows
end

function FHFieldMap:getFieldRuns(field)
    local outline = FHUtil.getOutline(field)
    if outline == nil or self.mapId == nil then
        return nil
    end
    if outline.extra == nil then
        return (self:getBaseRuns(field))
    end
    if not isCurrent(self, outline.cellRuns) then
        local _, base = self:getBaseRuns(field)
        outline.cellRuns = FHSpans.toRuns(FHSpans.join(base or {}, outline.extra))
        outline.cellRuns.size, outline.cellRuns.terrain = self.size, terrainSize()
    end
    return outline.cellRuns
end

-- Index of the cells in the outlines of the map, filled field by field
-- (FHFieldAreas): {[z] = {first x, last x, field, ...}} from left to right.
function FHFieldMap:addToIndex(index, field)
    local runs = self:getBaseRuns(field) or {}
    for i = 1, #runs, 3 do
        local row = index[runs[i]] or {}
        local first, at = runs[i + 1], #row + 1
        while at > 1 and row[at - 3] > first do
            row[at], row[at + 1], row[at + 2] = row[at - 3], row[at - 2], row[at - 1]
            at = at - 3
        end
        row[at], row[at + 1], row[at + 2] = first, runs[i + 2], field
        index[runs[i]] = row
    end
end

-- Field whose area holds a cell, nil when none.
function FHFieldMap:getFieldAtCell(x, z)
    if self.cellIndex == nil then
        return FHUtil.getFieldAt(self:toWorld(x, z))
    end
    local row = self.cellIndex[z]
    if row ~= nil then
        for i = 1, #row, 3 do
            if x < row[i] then
                break
            elseif x <= row[i + 1] then
                return row[i + 2]
            end
        end
    end
    return FHUtil.getAreaOwner(x, z)
end

-- Number of cells of the field.
function FHFieldMap:countFieldCells(field)
    local runs = self:getFieldRuns(field)
    return runs ~= nil and runs.count or 0
end

-- Calls visit(x, z) for every cell of the field, row by row; returns the
-- cell count. With rows ({[z] = true}) only the cells of those rows.
function FHFieldMap:eachFieldCell(field, visit, rows)
    local runs = self:getFieldRuns(field)
    if runs == nil then
        return 0
    end
    for i = 1, #runs, 3 do
        local z = runs[i]
        if rows == nil or rows[z] then
            for x = runs[i + 1], runs[i + 2] do
                visit(x, z)
            end
        end
    end
    return runs.count
end

-- Threat cells of a field lie in the rows found by the last inspect() of the
-- field and the rows patches were painted into since; other rows are skipped.
function FHFieldMap:eachThreatCell(field, visit)
    return self:eachFieldCell(field, visit, self.threatRows ~= nil and self.threatRows[field] or nil)
end

-- The area of a field changed: its rows with threats are looked up again.
function FHFieldMap:onFieldAreaChanged(field)
    if self.threatRows ~= nil then
        self.threatRows[field] = nil
    end
end

local function markThreatRow(self, field, z)
    local rows = self.threatRows ~= nil and self.threatRows[field] or nil
    if rows ~= nil then
        rows[z] = true
    end
end

-- Cells whose centre lies in the parallelogram start, start->width, start->height.
function FHFieldMap:eachCellInArea(sx, sz, wx, wz, hx, hz, visit)
    local ux, uz = wx - sx, wz - sz
    local vx, vz = hx - sx, hz - sz
    local det = ux * vz - uz * vx
    if self.mapId == nil or math.abs(det) < 0.0001 then
        return
    end
    local fx, fz = wx + vx, wz + vz
    local x0, z0 = self:toCell(math.min(sx, wx, hx, fx), math.min(sz, wz, hz, fz))
    local x1, z1 = self:toCell(math.max(sx, wx, hx, fx), math.max(sz, wz, hz, fz))
    for z = z0, z1 do
        for x = x0, x1 do
            local cx, cz = self:toWorld(x, z)
            local dx, dz = cx - sx, cz - sz
            local a = (dx * vz - dz * vx) / det
            local b = (ux * dz - uz * dx) / det
            if a >= 0 and a <= 1 and b >= 0 and b <= 1 then
                visit(x, z)
            end
        end
    end
end

local function direction(x, z)
    local length = math.sqrt(x * x + z * z)
    if length < 0.0001 then
        return 0, 0
    end
    return x / length, z / length
end

-- Corner points of a vehicle work area, grown by a margin on every side so
-- that every touched cell is covered. Work areas without depth (some
-- implements of other mods) become a narrow strip.
function FHFieldMap:getWorkAreaCorners(workArea, margin)
    if workArea == nil or workArea.start == nil or workArea.width == nil or workArea.height == nil then
        return nil
    end
    local sx, _, sz = getWorldTranslation(workArea.start)
    local wx, _, wz = getWorldTranslation(workArea.width)
    local hx, _, hz = getWorldTranslation(workArea.height)

    local ax, az = direction(wx - sx, wz - sz)
    if math.abs((wx - sx) * (hz - sz) - (wz - sz) * (hx - sx)) < 0.0001 then
        hx, hz = sx - az, sz + ax
    end
    local bx, bz = direction(hx - sx, hz - sz)
    return sx - (ax + bx) * margin, sz - (az + bz) * margin,
        wx + (ax - bx) * margin, wz + (az - bz) * margin,
        hx + (bx - ax) * margin, hz + (bz - az) * margin
end

function FHFieldMap:eachCellUnderWorkArea(workArea, margin, visit)
    local sx, sz, wx, wz, hx, hz = self:getWorkAreaCorners(workArea, margin)
    if sx ~= nil then
        self:eachCellInArea(sx, sz, wx, wz, hx, hz, visit)
    end
end

function FHFieldMap.getWorkAreaCenter(workArea)
    if workArea == nil or workArea.width == nil or workArea.height == nil then
        return nil
    end
    local wx, _, wz = getWorldTranslation(workArea.width)
    local hx, _, hz = getWorldTranslation(workArea.height)
    return (wx + hx) * 0.5, (wz + hz) * 0.5
end

---------------------------------------------------------------------------
-- Spraying
---------------------------------------------------------------------------

local function threatCategory(threatId)
    local threat = FHThreats.getById(threatId)
    return threat ~= nil and threat.category or nil
end

-- Removes threats of the category under a work area and protects the cells
-- that lie on a field. Returns the number of cured cells.
function FHFieldMap:sprayWorkArea(workArea, margin, category)
    local bit = FHFieldMap.PROTECTION_BIT[category]
    local cured = 0
    self:eachCellUnderWorkArea(workArea, margin, function(x, z)
        local severity, threatId, protection = split(self:readRaw(x, z))
        local cure = severity > 0 and threatCategory(threatId) == category
        local protect = not hasBit(protection, bit) and self:getFieldAtCell(x, z) ~= nil
        if cure then
            severity, threatId = 0, 0
            cured = cured + 1
        end
        if cure or protect then
            self:writeRaw(x, z, compose(severity, threatId, protect and protection + bit or protection))
        end
    end)
    return cured
end

-- Number of cells of the area with a threat of the category (AI helpers).
function FHFieldMap:countThreatsInArea(sx, sz, wx, wz, hx, hz, category)
    local found = 0
    self:eachCellInArea(sx, sz, wx, wz, hx, hz, function(x, z)
        local severity, threatId = self:getThreat(x, z)
        if severity > 0 and threatCategory(threatId) == category then
            found = found + 1
        end
    end)
    return found
end

---------------------------------------------------------------------------
-- Whole fields
---------------------------------------------------------------------------

-- Changes the cells of a field: change(value) returns the new value of a cell
-- and is asked once for every value there is. Equal neighbours are written at
-- once and the field is drawn again over the next frames. rows: as in
-- eachFieldCell. Returns true when cells changed.
function FHFieldMap:changeField(field, change, rows)
    local runs = self:getFieldRuns(field) or {}
    local results, changed = {}, false
    for i = 1, #runs, 3 do
        local z, last = runs[i], runs[i + 2]
        if rows == nil or rows[z] then
            local first, target = nil, nil
            for x = runs[i + 1], last do
                local value = self:readRaw(x, z)
                local result = results[value]
                if result == nil then
                    result = change(value)
                    results[value] = result
                end
                if first ~= nil and (result == value or result ~= target) then
                    self:fillRow(z, first, x - 1, target)
                    first = nil
                end
                if first == nil and result ~= value then
                    first, target = x, result
                    changed = true
                end
            end
            if first ~= nil then
                self:fillRow(z, first, last, target)
            end
        end
    end
    if changed then
        FHDisplayMap:onFieldChanged(field)
    end
    return changed
end

-- Threat and/or protection data of a field are removed (new crop season).
function FHFieldMap:resetField(field, threats, protection)
    if threats and protection and FHFieldMap.rowFill then
        -- nothing stays, so nothing has to be read
        local runs = self:getFieldRuns(field) or {}
        for i = 1, #runs, 3 do
            self:fillRow(runs[i], runs[i + 1], runs[i + 2], 0)
        end
        FHDisplayMap:onFieldChanged(field)
    else
        self:changeField(field, function(value)
            local severity, threatId, bits = split(value)
            return compose(threats and 0 or severity, threatId, protection and 0 or bits)
        end)
    end
    if threats and self.threatRows ~= nil then
        self.threatRows[field] = {}
    end
end

function FHFieldMap:removeThreat(field, threatId)
    self:changeField(field, function(value)
        local severity, cellThreatId, protection = split(value)
        if severity > 0 and (threatId == nil or cellThreatId == threatId) then
            return compose(0, 0, protection)
        end
        return value
    end, self.threatRows ~= nil and self.threatRows[field] or nil)
end

-- Threat cells of other kinds than the given ones ({[id] = true}) are healed.
function FHFieldMap:keepThreats(field, ids)
    self:changeField(field, function(value)
        local severity, threatId, protection = split(value)
        return severity > 0 and not ids[threatId] and compose(0, 0, protection) or value
    end, self.threatRows ~= nil and self.threatRows[field] or nil)
end

function FHFieldMap:removeProtection(field, category)
    local bit = FHFieldMap.PROTECTION_BIT[category]
    self:changeField(field, function(value)
        local _, _, protection = split(value)
        return hasBit(protection, bit) and value - bit * PROTECTION_FACTOR or value
    end)
end

-- {cells, infected, maxSeverity} of a threat (any threat when nil). It also
-- notes the rows with threat cells for the next steps of the day; once they
-- are known only those are read.
function FHFieldMap:inspect(field, threatId)
    local result = {cells = 0, infected = 0, maxSeverity = 0}
    local rows = {}
    result.cells = self:eachThreatCell(field, function(x, z)
        local severity, cellThreatId = split(self:readRaw(x, z))
        if severity > 0 then
            rows[z] = true
            if threatId == nil or cellThreatId == threatId then
                result.infected = result.infected + 1
                result.maxSeverity = math.max(result.maxSeverity, severity)
            end
        end
    end)
    if self.threatRows ~= nil and field ~= nil then
        self.threatRows[field] = rows
    end
    return result
end

-- Counts the sprayed cells and the threats of a field row by row, so a large
-- field can be spread over several frames. With isCounted(worldX, worldZ) only
-- those cells count for the protection, looked at on every stride-th cell in
-- both directions because a look at the terrain is expensive.
function FHFieldMap:newCount(field, isCounted, stride)
    return {field = field, runs = self:getFieldRuns(field) or {}, at = 1, isCounted = isCounted, stride = stride or 1,
        cells = 0, disease = 0, pest = 0, threats = {}, rows = {}}
end

-- Counts one row. Returns true when the count is complete and the work done.
function FHFieldMap:runCount(count)
    local runs, at = count.runs, count.at
    local z = runs[at]
    if z == nil then
        return true, 0
    end
    local isCounted, stride = count.isCounted, count.stride
    local work = runs[at + 2] - runs[at + 1] + 1
    for x = runs[at + 1], runs[at + 2] do
        local value = self:readRaw(x, z)
        local severity, threatId, protection = split(value)
        if severity > 0 then
            local threat = count.threats[threatId] or {infected = 0, maxSeverity = 0}
            threat.infected, threat.maxSeverity = threat.infected + 1, math.max(threat.maxSeverity, severity)
            count.threats[threatId] = threat
            count.rows[z] = true
        end
        if stride == 1 or (x % stride == 0 and z % stride == 0) then
            if isCounted == nil or isCounted(self:toWorld(x, z)) then
                count.cells = count.cells + 1
                if protection % 2 == 1 then
                    count.pest = count.pest + 1
                end
                if protection >= 2 then
                    count.disease = count.disease + 1
                end
            end
            work = work + (isCounted ~= nil and 3 or 0)
        end
    end
    count.at = at + 3
    return runs[at + 3] == nil, work
end

-- Sprayed share (0..1) of the field against diseases and against pests.
-- Without a cell that counts (see newCount) all cells of the field do.
function FHFieldMap:getCoverage(field, isCounted, stride)
    local count = self:newCount(field, isCounted, stride)
    repeat
        local done = self:runCount(count)
    until done
    if count.cells == 0 then
        if isCounted ~= nil then
            return self:getCoverage(field)
        end
        return 0, 0
    end
    return count.disease / count.cells, count.pest / count.cells
end

-- Protection stays only where the crop grows (a crop taking over a split
-- field keeps the spraying of its own parts).
function FHFieldMap:removeProtectionOffCrop(field, isCrop)
    self:eachFieldCell(field, function(x, z)
        if self:getProtection(x, z) > 0 and not isCrop(self:toWorld(x, z)) then
            self:setProtection(x, z, 0)
        end
    end)
end

-- Threat cells where the crop no longer grows (harvested, plowed or sown
-- with something else on a split field) are healed.
function FHFieldMap:removeThreatOffCrop(field, threatId, isCrop)
    local removed = 0
    self:eachThreatCell(field, function(x, z)
        local severity, cellThreatId = self:getThreat(x, z)
        if severity > 0 and cellThreatId == threatId and not isCrop(self:toWorld(x, z)) then
            self:setThreat(x, z, 0, 0)
            removed = removed + 1
        end
    end)
    return removed
end

-- Raises the cells of a threat to a severity. With share < 1 only cells where
-- a smooth noise is below the share are raised, so a stronger stage first
-- shows up in patches; a growing share fills the rest.
function FHFieldMap:raiseSeverity(field, severity, threatId, share, seed)
    share = share or 1
    self:eachThreatCell(field, function(x, z)
        local current, cellThreatId = self:getThreat(x, z)
        if current > 0 and current < severity and cellThreatId == threatId
            and (share >= 1 or FHUtil.noise(x / 4, z / 4, seed or 0) < share) then
            self:setThreat(x, z, severity, threatId)
        end
    end)
end

-- Up to count random infected cells of a threat, in world coordinates.
function FHFieldMap:pickInfected(field, count, threatId, minSeverity)
    local picked, seen = {}, 0
    minSeverity = minSeverity or 1
    self:eachThreatCell(field, function(x, z)
        local severity, cellThreatId = self:getThreat(x, z)
        if severity >= minSeverity and cellThreatId == threatId then
            seen = seen + 1
            local slot = #picked < count and #picked + 1 or math.random(1, seen)
            if slot <= count then
                local wx, wz = self:toWorld(x, z)
                picked[slot] = {x = wx, z = wz}
            end
        end
    end)
    return picked
end

-- (x, z) if a new patch may start there: on the field, the crop of the
-- season and not protected against the category.
function FHFieldMap:usablePoint(field, x, z, category)
    if not FHUtil.contains(field, x, z) then
        return nil
    end
    local cx, cz = self:toCell(x, z)
    if (category ~= nil and self:isProtected(cx, cz, category)) or not self:hasCrop(x, z) then
        return nil
    end
    return x, z
end

-- Random point of the field at least `margin` from its bounding box edge
-- where a new patch may start.
function FHFieldMap:randomPoint(field, margin, category)
    local outline = FHUtil.getOutline(field)
    if outline == nil or outline.minX + margin >= outline.maxX - margin or outline.minZ + margin >= outline.maxZ - margin then
        return nil
    end
    for _ = 1, 24 do
        local x, z = self:usablePoint(field, MathUtil.randomFloat(outline.minX + margin, outline.maxX - margin),
            MathUtil.randomFloat(outline.minZ + margin, outline.maxZ - margin), category)
        if x ~= nil then
            return x, z
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Infection patches
---------------------------------------------------------------------------

-- Shape of a patch: a main ellipse with one to three smaller lobes around
-- it, all with random size, stretch and direction.
function FHFieldMap.newPatch(radius)
    local lobes = {}
    local function addLobe(offsetX, offsetZ, rx, rz)
        local angle = MathUtil.randomFloat(0, math.pi)
        lobes[#lobes + 1] = {x = offsetX, z = offsetZ, rx = rx, rz = rz, cos = math.cos(angle), sin = math.sin(angle)}
    end

    local main = radius * MathUtil.randomFloat(0.85, 1.15)
    addLobe(0, 0, main, main * MathUtil.randomFloat(0.55, 0.95))
    for _ = 1, math.random(1, 3) do
        local heading = MathUtil.randomFloat(0, math.pi * 2)
        local distance = radius * MathUtil.randomFloat(0.35, 0.85)
        local size = radius * MathUtil.randomFloat(0.35, 0.65)
        addLobe(math.cos(heading) * distance, math.sin(heading) * distance, size, size * MathUtil.randomFloat(0.6, 1.0))
    end

    local reach = 0
    for _, lobe in ipairs(lobes) do
        reach = math.max(reach, math.sqrt(lobe.x * lobe.x + lobe.z * lobe.z) + math.max(lobe.rx, lobe.rz))
    end
    return {lobes = lobes, radius = radius, reach = reach * (1 + FHFieldMap.EDGE_NOISE), seed = math.random(1, 100000)}
end

-- 1 = on the edge of the nearest lobe, below 1 = inside.
local function patchDistance(patch, dx, dz)
    local nearest = math.huge
    for _, lobe in ipairs(patch.lobes) do
        local ox, oz = dx - lobe.x, dz - lobe.z
        local along = (ox * lobe.cos + oz * lobe.sin) / lobe.rx
        local across = (oz * lobe.cos - ox * lobe.sin) / lobe.rz
        nearest = math.min(nearest, math.sqrt(along * along + across * across))
    end
    return nearest
end

-- Infects an irregular patch around a world position, limited to the field.
-- Noise frays the edge and leaves a few healthy gaps. Returns infected cells.
function FHFieldMap:paintPatch(field, worldX, worldZ, patch, severity, threatId)
    local outline = FHUtil.getOutline(field)
    if outline == nil or self.mapId == nil then
        return 0
    end

    local edgeScale = math.max(self:getCellSize() * 2, patch.radius * 0.5)
    local gapScale = self:getCellSize() * 1.5
    local x0, z0 = self:toCell(worldX - patch.reach, worldZ - patch.reach)
    local x1, z1 = self:toCell(worldX + patch.reach, worldZ + patch.reach)
    local infected = 0
    for z = z0, z1 do
        for x = x0, x1 do
            local cx, cz = self:toWorld(x, z)
            local distance = patchDistance(patch, cx - worldX, cz - worldZ)
            local edge = 1 + FHFieldMap.EDGE_NOISE * (FHUtil.layeredNoise(cx / edgeScale, cz / edgeScale, patch.seed) * 2 - 1)
            if distance <= edge and FHUtil.isInside(outline, cx, cz) then
                local gap = distance > 0.3 and FHUtil.noise(cx / gapScale, cz / gapScale, patch.seed + 31) < FHFieldMap.GAP_SHARE * distance / edge
                if not gap and self:canInfect(x, z, severity, threatId) and self:setThreat(x, z, severity, threatId) then
                    infected = infected + 1
                    markThreatRow(self, field, z)
                end
            end
        end
    end

    -- a patch smaller than a cell still infects the cell under its centre
    if infected == 0 and FHUtil.isInside(outline, worldX, worldZ) then
        local x, z = self:toCell(worldX, worldZ)
        if self:canInfect(x, z, severity, threatId) and self:setThreat(x, z, severity, threatId) then
            infected = 1
            markThreatRow(self, field, z)
        end
    end
    return infected
end

local STEPS = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}}

-- Lets an infection creep outward: healthy neighbours of infected cells get
-- infected with a chance shaped by noise, so it grows unevenly in fingers.
-- Returns the number of new cells (at most maxNew).
function FHFieldMap:creep(field, threatId, severity, chance, maxNew)
    local outline = FHUtil.getOutline(field)
    if outline == nil or self.mapId == nil or maxNew <= 0 then
        return 0
    end

    local size = self.size
    local infected, border, queued = {}, {}, {}
    self:eachThreatCell(field, function(x, z)
        local current, cellThreatId = self:getThreat(x, z)
        if current > 0 and cellThreatId == threatId then
            infected[z * size + x] = true
        end
    end)
    for cell in pairs(infected) do
        local x, z = cell % size, math.floor(cell / size)
        for _, step in ipairs(STEPS) do
            local nx, nz = x + step[1], z + step[2]
            local key = nz * size + nx
            if nx >= 0 and nz >= 0 and nx < size and nz < size and not infected[key] and not queued[key] then
                queued[key] = true
                border[#border + 1] = key
            end
        end
    end

    -- random order, so the limit does not favour one side
    for i = #border, 2, -1 do
        local j = math.random(1, i)
        border[i], border[j] = border[j], border[i]
    end

    local seed, grown = math.random(1, 100000), 0
    for _, key in ipairs(border) do
        local x, z = key % size, math.floor(key / size)
        if math.random() < chance * (0.2 + 1.6 * FHUtil.noise(x / 3, z / 3, seed))
            and FHUtil.isInside(outline, self:toWorld(x, z))
            and self:canInfect(x, z, severity, threatId) and self:setThreat(x, z, severity, threatId) then
            markThreatRow(self, field, z)
            grown = grown + 1
            if grown >= maxNew then
                break
            end
        end
    end
    return grown
end

---------------------------------------------------------------------------
-- Maintenance and network
---------------------------------------------------------------------------

-- Removes threat cells that no infected field claims (e.g. after a field
-- changed owner). Runs a few rows per call; returns true when done.
function FHFieldMap:sweep(job, rows, isInfectedField)
    local last = math.min(self.size - 1, job.row + rows - 1)
    for z = job.row, last do
        for x = 0, self.size - 1 do
            if read(self.mapId, x, z, FHFieldMap.SEVERITY) > 0 then
                local field = self:getFieldAtCell(x, z)
                if field == nil or not isInfectedField(field) then
                    self:setThreat(x, z, 0, 0)
                end
            end
        end
    end
    job.row = last + 1
    return job.row >= self.size
end

-- Cells travel as runs of equal cells along a row: {x, z, count, value}.
function FHFieldMap:dropPending()
    self.pending = {} -- single cells: {[key] = true}
    self.pendingRows = {} -- parts of rows: z, first x, last x, ...
end

-- Splits a part of a row into runs of equal cells; empty ones only on demand.
function FHFieldMap:addRuns(list, z, first, last, withEmpty)
    local start, value = first, self:readRaw(first, z)
    for x = first + 1, last + 1 do
        local nextValue = x <= last and self:readRaw(x, z) or -1
        if nextValue ~= value then
            if value ~= 0 or withEmpty then
                list[#list + 1] = {x = start, z = z, count = x - start, value = value}
            end
            start, value = x, nextValue
        end
    end
end

-- Cells changed since the last call as runs, about maxRuns of them.
function FHFieldMap:takePending(maxRuns)
    local list = {}
    local rows = self.pendingRows
    while #rows > 0 and #list < maxRuns do
        local n = #rows
        self:addRuns(list, rows[n - 2], rows[n - 1], rows[n], true)
        rows[n - 2], rows[n - 1], rows[n] = nil, nil, nil
    end
    local size, pending = self.size, self.pending
    for key in pairs(pending) do
        if #list >= maxRuns then
            break
        end
        -- neighbours in the row that changed as well go along
        local first, last = key, key
        while first % size > 0 and pending[first - 1] do
            first = first - 1
        end
        while last % size < size - 1 and pending[last + 1] do
            last = last + 1
        end
        for other = first, last do
            pending[other] = nil
        end
        self:addRuns(list, math.floor(key / size), first % size, last % size, true)
    end
    return list
end

-- Non-empty cells of some rows for a joining client; returns the next row.
function FHFieldMap:collectRows(firstRow, rows, list)
    local last = math.min(self.size - 1, firstRow + rows - 1)
    for z = firstRow, last do
        self:addRuns(list, z, 0, self.size - 1, false)
    end
    return last + 1
end

function FHFieldMap:applyRemote(list, clearFirst)
    if self.mapId == nil then
        return
    end
    if clearFirst then
        self:clearAll()
    end
    self.threatRows = {}
    for _, run in ipairs(list) do
        if run.count == 1 then
            self:writeRaw(run.x, run.z, run.value)
        elseif run.x + run.count <= self.size and run.z < self.size then
            FHFieldMap.fillCells(self.mapId, run.z, run.x, run.x + run.count - 1, FHFieldMap.BITS, run.value)
            self.revision = self.revision + 1
            FHDisplayMap:onRowChanged(run.z, run.x, run.x + run.count - 1)
        end
    end
end

---------------------------------------------------------------------------
-- Debug view (console: fhDebug)
---------------------------------------------------------------------------

function FHFieldMap:toggleDebug(radius)
    self.debugRadius = not self.debugRadius and FHUtil.clamp(tonumber(radius) or 50, 10, 200) or nil
    return self.debugRadius ~= nil and ("Field Health cell view on, radius " .. self.debugRadius .. " m") or "Field Health cell view off"
end

local function drawCellFrame(cx, y, cz, half, r, g, b)
    drawDebugLine(cx - half, y, cz - half, r, g, b, cx + half, y, cz - half, r, g, b)
    drawDebugLine(cx + half, y, cz - half, r, g, b, cx + half, y, cz + half, r, g, b)
    drawDebugLine(cx + half, y, cz + half, r, g, b, cx - half, y, cz + half, r, g, b)
    drawDebugLine(cx - half, y, cz + half, r, g, b, cx - half, y, cz - half, r, g, b)
end

function FHFieldMap:drawDebug()
    if self.debugRadius == nil or self.mapId == nil then
        return
    end
    local px, _, pz = FHUtil.getPlayerPosition()
    if px == nil then
        return
    end

    local half = self:getCellSize() * 0.45
    local x0, z0 = self:toCell(px - self.debugRadius, pz - self.debugRadius)
    local x1, z1 = self:toCell(px + self.debugRadius, pz + self.debugRadius)
    for z = z0, z1 do
        for x = x0, x1 do
            local severity, threatId = self:getThreat(x, z)
            local protection = self:getProtection(x, z)
            if severity > 0 or protection > 0 then
                local cx, cz = self:toWorld(x, z)
                local y = getTerrainHeightAtWorldPos(g_terrainNode, cx, 0, cz) + 0.1
                if protection > 0 then
                    drawCellFrame(cx, y, cz, half, protection == 3 and 1 or 0.2, protection == 2 and 0.3 or 0.9, 1)
                end
                if severity > 0 then
                    drawCellFrame(cx, y + 0.05 * severity, cz, half * 0.8, 1, 1 - severity * 0.3, 0.1)
                    if math.abs(cx - px) <= half * 3 and math.abs(cz - pz) <= half * 3 then
                        local threat = FHThreats.getById(threatId)
                        Utils.renderTextAtWorldPosition(cx, y + 0.3, cz, string.format("%s %d", threat ~= nil and threat.name or "?", severity), 0.012, 0, 1, 1, 1, 1)
                    end
                end
            end
        end
    end
end
