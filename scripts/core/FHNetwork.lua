-- Field Health: multiplayer. The server sends field states and changed map
-- cells twice a second and the whole state to joining players in small
-- parts. Map cells travel as runs of equal cells along a row. Clients never
-- change the simulation themselves.
FHNetwork = {}

FHNetwork.INTERVAL = 500
FHNetwork.MAX_RUNS_PER_UPDATE = 4096
FHNetwork.SNAPSHOT_ROWS_PER_FRAME = 8
-- limits per event, so no single event gets large
FHNetwork.RUNS_PER_EVENT = 1024
FHNetwork.FIELDS_PER_EVENT = 50
-- a client asks again if the join state did not arrive (ms)
FHNetwork.CLIENT_RETRY = 15000
-- the server answers such a request once in this time per client (ms)
FHNetwork.JOIN_COOLDOWN = 10000

function FHNetwork:load()
    self.timer = 0
    self.sent = {} -- what the clients know of each field entry
    self.joins = {}
    self.lastJoin = setmetatable({}, {__mode = "k"})
    self.waitingForFields = g_server == nil
    self.waitingForMap = g_server == nil
    self.retryTimer = FHNetwork.CLIENT_RETRY
end

function FHNetwork:unload()
    self.joins = {}
    self.sent = {}
    self.lastJoin = setmetatable({}, {__mode = "k"})
end

-- A list cut into parts of at most `size` items.
function FHNetwork.split(list, size)
    local parts = {}
    for first = 1, #list, size do
        local part = {}
        for i = first, math.min(#list, first + size - 1) do
            part[#part + 1] = list[i]
        end
        parts[#parts + 1] = part
    end
    return parts
end

---------------------------------------------------------------------------
-- Field entries on the wire
---------------------------------------------------------------------------

function FHNetwork.writeEntry(streamId, entry)
    for _, def in ipairs(FHSimulation.ENTRY) do
        if def.net then
            local value = entry[def.name]
            if def.type == "bool" then
                streamWriteBool(streamId, value == true)
            elseif def.type == "int" then
                streamWriteInt32(streamId, value or 0)
            elseif def.type == "float" then
                streamWriteFloat32(streamId, value or 0)
            elseif streamWriteBool(streamId, value ~= nil) then
                streamWriteString(streamId, value)
            end
        end
    end
end

function FHNetwork.readEntry(streamId)
    local entry = FHSimulation.newEntry()
    for _, def in ipairs(FHSimulation.ENTRY) do
        if def.net then
            if def.type == "bool" then
                entry[def.name] = streamReadBool(streamId)
            elseif def.type == "int" then
                entry[def.name] = streamReadInt32(streamId)
            elseif def.type == "float" then
                entry[def.name] = streamReadFloat32(streamId)
            elseif streamReadBool(streamId) then
                entry[def.name] = streamReadString(streamId)
            end
        end
    end
    return entry
end

-- Compares an entry with what the clients know of it and notes the new
-- values. Floats count in hundredths, so tiny changes are not sent.
local function hasChanged(sent, entry)
    local changed = false
    for _, def in ipairs(FHSimulation.ENTRY) do
        if def.net then
            local value = entry[def.name]
            if def.type == "float" then
                value = math.floor((value or 0) * 100 + 0.5)
            end
            if sent[def.name] ~= value then
                sent[def.name] = value
                changed = true
            end
        end
    end
    return changed
end

local function allEntries()
    local list = {}
    for fieldId, entry in pairs(FHSimulation.fields or {}) do
        list[#list + 1] = {fieldId = fieldId, entry = entry}
    end
    return list
end

---------------------------------------------------------------------------
-- Server
---------------------------------------------------------------------------

function FHNetwork:update(dt)
    if g_server == nil then
        self:updateClient(dt)
        return
    end

    self:runJoins()
    self.timer = self.timer - dt
    if self.timer > 0 then
        return
    end
    self.timer = FHNetwork.INTERVAL
    if not FHUtil.isMultiplayer() or FHSimulation.fields == nil then
        return
    end

    for _, part in ipairs(FHNetwork.split(FHFieldMap:takePending(FHNetwork.MAX_RUNS_PER_UPDATE), FHNetwork.RUNS_PER_EVENT)) do
        FHSyncEvent.broadcastCells(part)
    end

    local changed = {}
    for fieldId, entry in pairs(FHSimulation.fields) do
        local sent = self.sent[fieldId]
        if sent == nil then
            sent = {}
            self.sent[fieldId] = sent
        end
        if hasChanged(sent, entry) then
            changed[#changed + 1] = {fieldId = fieldId, entry = entry}
        end
    end
    for _, part in ipairs(FHNetwork.split(changed, FHNetwork.FIELDS_PER_EVENT)) do
        FHSyncEvent.broadcastFields(part, false)
    end
end

-- Number, place and cells of a field made by a player (FHFieldAreas), to all
-- clients or to one that joins.
function FHNetwork:sendOwnField(field, isRemoved, connection)
    if g_server == nil or not FHUtil.isMultiplayer() then
        return
    end
    if connection == nil and self.sent ~= nil then
        -- the clients forget the entry of a removed field
        self.sent[field.fieldId] = nil
    end
    local runs = not isRemoved and FHFieldMap:getFieldRuns(field) or nil
    if runs == nil then
        if isRemoved then
            FHSyncEvent.sendOwnField(connection, {fieldId = field.fieldId, isRemoved = true})
        end
        return
    end
    local x, z = FHFieldMap:toCell(field.posX, field.posZ)
    local parts = FHNetwork.split(runs, FHNetwork.RUNS_PER_EVENT * 3)
    for i, part in ipairs(parts) do
        FHSyncEvent.sendOwnField(connection, {fieldId = field.fieldId, farmlandId = field.farmland.id, x = x, z = z,
            isFirst = i == 1, isLast = i == #parts, runs = part})
    end
end

-- Settings and fields at once, the field map over the next frames. The
-- client clears its map first, so cell changes sent from now on stay.
function FHNetwork:sendJoinState(connection)
    if g_server == nil or connection == nil or FHSimulation.fields == nil then
        return
    end
    self.lastJoin[connection] = g_time or 0
    FHSyncEvent.sendSettings(connection)
    for _, field in ipairs(FHFieldAreas:getOwnFields()) do
        self:sendOwnField(field, false, connection)
    end
    local parts = FHNetwork.split(allEntries(), FHNetwork.FIELDS_PER_EVENT)
    for i, part in ipairs(parts[1] ~= nil and parts or {{}}) do
        FHSyncEvent.sendFields(connection, part, i == 1)
    end

    for i = #self.joins, 1, -1 do
        if self.joins[i].connection == connection then
            table.remove(self.joins, i)
        end
    end
    FHSyncEvent.sendMapPart(connection, {}, true, false)
    table.insert(self.joins, {connection = connection, row = 0, runs = {}})
end

-- A client asked for the join state again (it did not arrive in time).
function FHNetwork:onJoinStateRequest(connection)
    local last = self.lastJoin[connection]
    if last ~= nil and (g_time or 0) - last < FHNetwork.JOIN_COOLDOWN then
        return
    end
    self:sendJoinState(connection)
end

function FHNetwork:runJoins()
    local join = self.joins[1]
    if join == nil then
        return
    end

    join.row = FHFieldMap:collectRows(join.row, FHNetwork.SNAPSHOT_ROWS_PER_FRAME, join.runs)
    local done = join.row >= FHFieldMap.size
    local limit = FHNetwork.RUNS_PER_EVENT
    while done or #join.runs >= limit do
        local part, rest = {}, {}
        for i, run in ipairs(join.runs) do
            if i <= limit then
                -- the cells of now: they may have changed since the row was read
                FHFieldMap:addRuns(part, run.z, run.x, run.x + run.count - 1, true)
            else
                rest[#rest + 1] = run
            end
        end
        local last = done and #rest == 0
        local sent = pcall(FHSyncEvent.sendMapPart, join.connection, part, false, last)
        join.runs = rest
        if not sent or last then
            table.remove(self.joins, 1)
            return
        end
    end
end

---------------------------------------------------------------------------
-- Client
---------------------------------------------------------------------------

function FHNetwork:updateClient(dt)
    if not self.waitingForFields and not self.waitingForMap then
        return
    end
    -- fallback when the join state did not arrive
    self.retryTimer = self.retryTimer - dt
    if self.retryTimer <= 0 then
        self.retryTimer = FHNetwork.CLIENT_RETRY
        FHRequestEvent.sendJoinStateRequest()
    end
end

function FHNetwork:receiveFields(entries, replaceAll)
    if FHSimulation.fields == nil then
        return
    end
    self.retryTimer = FHNetwork.CLIENT_RETRY
    if replaceAll then
        FHSimulation.fields = {}
        self.waitingForFields = false
    end
    for _, item in ipairs(entries) do
        FHSimulation.fields[item.fieldId] = item.entry
    end
end

function FHNetwork:receiveMapPart(runs, first, last)
    -- the state is arriving: asking again would start it from the beginning
    self.retryTimer = FHNetwork.CLIENT_RETRY
    FHFieldMap:applyRemote(runs, first)
    if last then
        self.waitingForMap = false
    end
end
