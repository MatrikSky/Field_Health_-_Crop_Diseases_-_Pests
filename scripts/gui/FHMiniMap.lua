-- Field Health: layer on the HUD minimap. The key (default Left Alt + \)
-- switches between off, protection, diseases and pests and names the layer in
-- a notification. While the player sits in a running tractor with a sprayer of
-- one of the liquids (or sprays) and the minimap layer is off, the protection
-- layer turns on by itself and off again afterwards; pressing the key then
-- leaves the choice to the player, and the settings of the player can switch
-- this off.
FHMiniMap = {}

FHMiniMap.ACTION = "FH_MINIMAP_LAYER"
FHMiniMap.REFRESH_INTERVAL = 1000
FHMiniMap.SPRAY_CHECK_INTERVAL = 500
-- the automatic layer stays this long after the player left the sprayer (ms)
FHMiniMap.AUTO_HOLD = 8000

FHMiniMap.overlay = FHMapLayers.newOverlay("fieldHealthMiniMap", true)
FHMiniMap.layerIndex = 0
FHMiniMap.eventIds = {}
FHMiniMap.needsInput = true

function FHMiniMap:load()
    self.layerIndex = 0
    self.refreshTimer = 0
    self.lastContext = nil
    self.needsInput = true
    self.hudHooked = false
    self.drawnAt = -1
    self.autoShown = false
    self.manual = false
    self.sprayHold = 0
    self.sprayTimer = 0
end

function FHMiniMap:unload()
    self:removeInput()
    self.overlay:delete()
end

function FHMiniMap:getLayer()
    return FHMapLayers.LIST[self.layerIndex]
end

function FHMiniMap:setLayer(index)
    local old = self.layerIndex
    self.layerIndex = index
    local layer = self:getLayer()
    if layer ~= nil then
        self.overlay:show(layer)
    end
    FHUtil.protect("MiniMap Plus", FHMiniMapPlus.onLayerChanged, FHMiniMapPlus, old, index)
end

-- The player chooses a layer, so the automatic one stays away until the
-- sprayer is left.
function FHMiniMap:keepChoice()
    if self.sprayHold > 0 then
        self.manual = true
        self.autoShown = false
    end
end

function FHMiniMap:switchLayer()
    self:keepChoice()
    self:setLayer((self.layerIndex + 1) % (FHMapLayers.MINIMAP_COUNT + 1))
    self:notifyLayer()
end

function FHMiniMap:onKey()
    FHUtil.protect("minimap", self.switchLayer, self)
end

-- The key does nothing visible while no field of the farm is in view, so the
-- chosen layer is named on the screen.
function FHMiniMap:notifyLayer()
    local mission = g_currentMission
    if mission == nil or mission.addIngameNotification == nil or FSBaseMission == nil then
        return
    end
    local layer = self:getLayer()
    local name = layer ~= nil and layer:getTitle() or FHUtil.text("fh_set_off")
    local kind = FSBaseMission.INGAME_NOTIFICATION_INFO or FSBaseMission.INGAME_NOTIFICATION_OK or FSBaseMission.INGAME_NOTIFICATION_CRITICAL
    mission:addIngameNotification(kind, "Field Health: " .. name)
end

local function isMotorRunning(vehicle)
    local rootVehicle = vehicle ~= nil and vehicle.getRootVehicle ~= nil and vehicle:getRootVehicle() or vehicle
    return rootVehicle ~= nil and (rootVehicle.getIsMotorStarted == nil or rootVehicle:getIsMotorStarted())
end

-- Protection layer while the local player sprays one of the liquids or sits
-- in a running tractor with such a sprayer, ready to go.
function FHMiniMap:updateAutoLayer(dt)
    self.sprayTimer = self.sprayTimer - dt
    if self.sprayTimer > 0 then
        return
    end
    local elapsed = FHMiniMap.SPRAY_CHECK_INTERVAL - self.sprayTimer
    self.sprayTimer = FHMiniMap.SPRAY_CHECK_INTERVAL
    local sprayer, spraying, vehicle = FHProducts:getLocalSprayer()
    local active = spraying or (sprayer ~= nil and isMotorRunning(vehicle))
    if active and FHSettings.isOn("enabled") and FHTips:isAutoLayerOn() then
        self.sprayHold = FHMiniMap.AUTO_HOLD
        if not self.manual and not self.autoShown and self.layerIndex == 0 then
            self.autoShown = true
            self:setLayer(1)
        end
    elseif self.sprayHold > 0 then
        self.sprayHold = self.sprayHold - elapsed
        if self.sprayHold <= 0 then
            if self.autoShown and self.layerIndex == 1 then
                self:setLayer(0)
            end
            self.autoShown, self.manual = false, false
        end
    end
end

---------------------------------------------------------------------------
-- Input: the action is registered for walking and driving; it is lost when
-- the input context changes, so it is registered again then.
---------------------------------------------------------------------------

function FHMiniMap:removeInput()
    if g_inputBinding ~= nil then
        for _, eventId in ipairs(self.eventIds) do
            g_inputBinding:removeActionEvent(eventId)
        end
    end
    self.eventIds = {}
    self.needsInput = true
end

function FHMiniMap:addInput()
    self:removeInput()
    local label = FHUtil.text("input_" .. FHMiniMap.ACTION)
    for _, context in ipairs({PlayerInputComponent.INPUT_CONTEXT_NAME or "PLAYER", Vehicle.INPUT_CONTEXT_NAME or "VEHICLE"}) do
        g_inputBinding:beginActionEventsModification(context)
        local _, eventId = g_inputBinding:registerActionEvent(FHMiniMap.ACTION, self, self.onKey, false, true, false, true)
        g_inputBinding:endActionEventsModification(true)
        if eventId ~= nil then
            g_inputBinding:setActionEventTextVisibility(eventId, true)
            g_inputBinding:setActionEventTextPriority(eventId, GS_PRIO_VERY_LOW)
            g_inputBinding:setActionEventText(eventId, label)
            self.eventIds[#self.eventIds + 1] = eventId
        end
    end
    self.needsInput = #self.eventIds == 0
end

function FHMiniMap:update(dt)
    if g_dedicatedServer ~= nil or g_inputBinding == nil then
        return
    end
    self:hookHudMap()

    local context = g_inputBinding:getContextName()
    if context ~= self.lastContext then
        self.lastContext = context
        self.needsInput = true
    end
    if self.needsInput then
        self:addInput()
    end
    self:updateAutoLayer(dt)

    if self.layerIndex > 0 then
        self.refreshTimer = self.refreshTimer - dt
        if self.refreshTimer <= 0 then
            self.refreshTimer = FHMiniMap.REFRESH_INTERVAL
            self.overlay:refresh()
        end
    end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function hudMap()
    local hud = g_currentMission ~= nil and g_currentMission.hud or nil
    return hud ~= nil and hud.ingameMap or nil
end

-- Only the small HUD map, not the full screen map or menus.
local function isMinimap(map)
    if map == nil or map ~= hudMap() or map.isFullscreen == true or map.layout == nil then
        return false
    end
    return not (g_gui:getIsGuiVisible() and not g_gui:getIsOverlayGuiVisible())
end

function FHMiniMap:drawOn(map)
    if self.layerIndex == 0 or not FHSettings.isOn("enabled") or not isMinimap(map) or not self.overlay:isReady() then
        return
    end
    -- several hooks may call this in one frame
    if self.drawnAt == g_time then
        return
    end
    self.drawnAt = g_time

    local layout = map.layout
    local id = self.overlay.id
    local width, height = layout:getMapSize()
    local x, y = layout:getMapPosition()
    local pivotX, pivotY = layout:getMapPivot()
    local left = x + width * map.mapExtensionOffsetX
    local bottom = y + height * map.mapExtensionOffsetZ
    local sizeX = width * map.mapExtensionScaleFactor
    local sizeY = height * map.mapExtensionScaleFactor
    local pivotOffsetX, pivotOffsetY = pivotX + x - left, pivotY + y - bottom

    local clipped = map.clipX1 ~= nil
    if clipped then
        local u1, v1, u2, v2, u3, v3, u4, v4
        left, bottom, sizeX, sizeY, u1, v1, u2, v2, u3, v3, u4, v4 = Overlay.getClippingUVs(Overlay.DEFAULT_UVS,
            left, bottom, sizeX, sizeY, map.clipX1, map.clipY1, map.clipX2, map.clipY2)
        if u1 == nil then
            return
        end
        setOverlayUVs(id, u1, v1, u2, v2, u3, v3, u4, v4)
    end

    setOverlayRotation(id, layout:getMapRotation(), pivotOffsetX, pivotOffsetY)
    setOverlayColor(id, 1, 1, 1, math.sqrt(layout:getMapAlpha() or 1) * FHMapLayers.ALPHA)
    renderOverlay(id, left, bottom, sizeX, sizeY)
    if clipped then
        setOverlayUVs(id, unpack(Overlay.DEFAULT_UVS))
    end
end

-- Name of the shown layer under the coordinates of the minimap.
function FHMiniMap:drawLabel(map)
    local layer = self:getLayer()
    local layout = map.layout
    if layer == nil or not FHSettings.isOn("enabled") or not isMinimap(map) or layout.drawCoordinates == nil
        or FHMiniMapPlus:isActive() then
        return
    end
    local offset = layout.coordOffsetY or 0
    layout.coordOffsetY = offset - (layout.coordinateFontSize or 0.012) * 2.5
    local ok, message = pcall(layout.drawCoordinates, layout, layer:getTitle())
    layout.coordOffsetY = offset
    if not ok then
        error(message, 0)
    end
end

local function drawLayer(map)
    if FHMiniMap.layerIndex > 0 then
        FHUtil.protect("minimap", FHMiniMap.drawOn, FHMiniMap, map)
    end
end

-- Another mod may replace the drawing on the HUD map itself, which exists
-- only during a game, so that one is hooked as well, late.
function FHMiniMap:hookHudMap()
    local map = hudMap()
    if not self.hudHooked and map ~= nil and map.drawFields ~= nil then
        map.drawFields = Utils.appendedFunction(map.drawFields, drawLayer)
        self.hudHooked = true
    end
end

if IngameMap ~= nil then
    if IngameMap.drawFields ~= nil then
        IngameMap.drawFields = Utils.appendedFunction(IngameMap.drawFields, drawLayer)
    end
    if IngameMap.drawPlayersCoordinates ~= nil then
        IngameMap.drawPlayersCoordinates = Utils.appendedFunction(IngameMap.drawPlayersCoordinates, function(map)
            if FHMiniMap.layerIndex > 0 then
                FHUtil.protect("minimap", FHMiniMap.drawLabel, FHMiniMap, map)
            end
        end)
    end
end

-- action events are cleared when the player enters or leaves a vehicle
for _, class in ipairs({PlayerInputComponent, Vehicle}) do
    if class ~= nil and class.registerActionEvents ~= nil then
        class.registerActionEvents = Utils.appendedFunction(class.registerActionEvents, function()
            FHMiniMap.needsInput = true
        end)
    end
end
