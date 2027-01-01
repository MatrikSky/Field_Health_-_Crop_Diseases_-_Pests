-- Field Health: map layers. Each layer colours one part of FHDisplayMap and
-- has a legend; the in-game map shows all of them, the minimap the first
-- three. The last one is an overview: a colour per field, and below the legend
-- a row for every growing field of the farm.
FHMapLayers = {}

FHMapLayers.RESOLUTION = 1024
FHMapLayers.ALPHA = 0.85
FHMapLayers.MINIMAP_COUNT = 3

FHMapLayers.COLORS = {
    notSprayed = {0.86, 0.17, 0.13, 1},
    oneProduct = {1.00, 0.68, 0.30, 1},
    bothProducts = {0.20, 0.68, 0.27, 1},
    healthy = {0.55, 0.76, 0.47, 1},
    low = {0.99, 0.86, 0.30, 1},
    medium = {0.97, 0.55, 0.16, 1},
    high = {0.84, 0.13, 0.11, 1}
}

local Layer = {}
Layer.__index = Layer

-- legend: list of {value, text, color}; value is the layer value in FHDisplayMap
local function newLayer(title, channel, legend)
    local layer = setmetatable({title = title, channel = FHDisplayMap.LAYERS[channel], legend = legend, filter = {}}, Layer)
    for i = 1, #legend do
        layer.filter[i] = true
    end
    return layer
end

function Layer:getTitle()
    return FHUtil.text(self.title)
end

-- Rows of the legend list in the map menu.
function Layer:getLegendRows()
    if self.rows == nil then
        local rows, colors = {}, {}
        local function add(color, text)
            rows[#rows + 1] = {colors = {[false] = {color}, [true] = {color}}, description = text}
        end
        for _, item in ipairs(self.legend) do
            add(item.color, FHUtil.text(item.text))
            colors[item.value] = item.color
        end
        for i = #self.filter, #self.legend + 1, -1 do
            self.filter[i] = nil
        end
        for _, item in ipairs(self.fields or {}) do
            add(colors[item.status], item.text)
            self.filter[#rows] = true
        end
        self.rows = rows
    end
    return self.rows
end

-- "12: Septoria (medium)", or the crop of a field without threats.
local function describeField(fieldId, entry)
    local threats = {}
    for _, category in ipairs(FHThreats.CATEGORIES) do
        if FHSettings.isCategoryOn(category) then
            threats[#threats + 1] = FHFieldInfo.threatText(entry, category)
        end
    end
    return FHUtil.getFieldLabel(fieldId) .. ": " .. (threats[1] ~= nil and table.concat(threats, ", ") or FHUtil.getCropTitle(entry.cropFruitName))
end

-- The fields of the overview, those with threats first. Returns true when its
-- rows changed.
function Layer:updateFields()
    if self.fields == nil then
        return false
    end
    local items, texts = {}, {}
    for _, field in ipairs(FHUtil.getFields()) do
        if FHDisplayMap:getShownCrop(field) ~= nil then
            local fieldId = FHUtil.getFieldId(field)
            local entry = FHSimulation:getEntry(fieldId)
            items[#items + 1] = {field = field, fieldId = fieldId, number = field.farmland ~= nil and field.farmland.id or fieldId,
                status = FHSimulation:getFieldStatus(entry), text = describeField(fieldId, entry)}
        end
    end
    table.sort(items, function(a, b)
        if a.status ~= b.status then
            return a.status > b.status
        elseif a.number ~= b.number then
            return a.number < b.number
        end
        return a.fieldId < b.fieldId
    end)
    for i, item in ipairs(items) do
        texts[i] = item.status .. item.text
    end
    local key = table.concat(texts, "|")
    -- equal rows may belong to a field that was found again
    self.fields = items
    if key == self.fieldsKey then
        return false
    end
    self.fieldsKey, self.rows = key, nil
    return true
end

-- A click on a row switches its entry off. The row of a field has nothing to
-- switch: it is switched on again. Returns whether there was such a row and
-- its field, which the map then shows (nil when all rows were switched off).
function Layer:takeClickedField()
    local clicked, count = nil, 0
    for i, item in ipairs(self.fields or {}) do
        local row = #self.legend + i
        if not self.filter[row] then
            self.filter[row] = true
            clicked, count = item.field, count + 1
        end
    end
    return count > 0, count == 1 and self:countVisible() > 0 and clicked or nil
end

function Layer:countVisible()
    local count = 0
    for i = 1, #self.legend do
        if self.filter[i] then
            count = count + 1
        end
    end
    return count
end

-- Sets the colours of a density map visualization overlay for this layer.
-- The minimap shows all of them: the legend belongs to the map page.
function Layer:paint(overlayId, allColours)
    if overlayId == nil or overlayId == 0 then
        return false
    end
    resetDensityMapVisualizationOverlay(overlayId)
    setOverlayColor(overlayId, 1, 1, 1, 1)
    local mapId = self.channel.typeMap and FHDisplayMap.typeMapId or FHDisplayMap.valueMapId
    if mapId == nil then
        return false
    end
    for i, item in ipairs(self.legend) do
        if allColours or self.filter[i] then
            setDensityMapVisualizationOverlayStateColor(overlayId, mapId, 0, 0, self.channel.first, self.channel.bits,
                item.value, item.color[1], item.color[2], item.color[3])
        end
    end
    return true
end

local function severityLegend()
    local c = FHMapLayers.COLORS
    return {
        {value = 1, text = "fh_map_healthy", color = c.healthy},
        {value = 2, text = "fh_map_low", color = c.low},
        {value = 3, text = "fh_map_medium", color = c.medium},
        {value = 4, text = "fh_map_high", color = c.high}
    }
end

local function typeLegend(category)
    local legend = {}
    for _, threat in ipairs(FHThreats.ofCategory(category)) do
        legend[#legend + 1] = {value = threat.id, text = threat.key .. "_short", color = threat.color}
    end
    return legend
end

-- The minimap cycles through the first MINIMAP_COUNT layers.
FHMapLayers.LIST = {
    newLayer("fh_map_layerProtection", "protection", {
        {value = 1, text = "fh_map_notSprayed", color = FHMapLayers.COLORS.notSprayed},
        {value = 2, text = "fh_map_oneProduct", color = FHMapLayers.COLORS.oneProduct},
        {value = 3, text = "fh_map_bothProducts", color = FHMapLayers.COLORS.bothProducts}
    }),
    newLayer("fh_map_layerDiseases", "disease", severityLegend()),
    newLayer("fh_map_layerPests", "pest", severityLegend()),
    newLayer("fh_map_layerDiseaseTypes", "threatType", typeLegend("disease")),
    newLayer("fh_map_layerPestTypes", "threatType", typeLegend("pest")),
    newLayer("fh_map_layerFields", "field", {
        {value = FHSimulation.STATUS.threat, text = "fh_map_fieldThreat", color = FHMapLayers.COLORS.high},
        {value = FHSimulation.STATUS.unprotected, text = "fh_map_fieldUnprotected", color = FHMapLayers.COLORS.low},
        {value = FHSimulation.STATUS.fine, text = "fh_map_fieldFine", color = FHMapLayers.COLORS.bothProducts}
    })
}
FHMapLayers.LIST[#FHMapLayers.LIST].fields = {}

-- An overlay drawn from the display map, generated again when the map changes.
-- The game makes the picture over several frames; until it is finished the
-- last one is shown, like the overlays of the game itself.
local Overlay = {}
Overlay.__index = Overlay

function FHMapLayers.newOverlay(name, allColours)
    return setmetatable({name = name, allColours = allColours, id = nil, layer = nil, ready = false, revision = -1}, Overlay)
end

function Overlay:show(layer)
    if self.id == nil then
        self.id = createDensityMapVisualizationOverlay(self.name, FHMapLayers.RESOLUTION, FHMapLayers.RESOLUTION)
    end
    if layer ~= self.layer then
        -- the last picture belongs to another layer
        self.ready = false
    end
    self.layer = layer
    if layer ~= nil and layer:paint(self.id, self.allColours) then
        self:regenerate()
    end
end

function Overlay:regenerate()
    if self.id ~= nil and self.layer ~= nil then
        generateDensityMapVisualizationOverlay(self.id)
        self.revision = FHDisplayMap.revision
    end
end

function Overlay:isGenerated()
    return self.id ~= nil and (getIsDensityMapVisualizationOverlayReady == nil or getIsDensityMapVisualizationOverlayReady(self.id))
end

-- Regenerates when the display map changed since the last time and that
-- picture is finished (one started again and again would never be).
function Overlay:refresh()
    if self.layer ~= nil and FHDisplayMap.revision ~= self.revision and self:isGenerated() then
        self:regenerate()
    end
end

function Overlay:isReady()
    if not self.ready and self:isGenerated() then
        self.ready = getIsOverlayReady == nil or getIsOverlayReady(self.id)
    end
    return self.ready
end

function Overlay:delete()
    if self.id ~= nil then
        delete(self.id)
    end
    self.id, self.layer, self.ready = nil, nil, false
end
