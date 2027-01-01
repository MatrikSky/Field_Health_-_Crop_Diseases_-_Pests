-- Field Health: works together with MiniMap Plus, when that mod is active.
-- The layers of FHMiniMap follow the last page of MiniMap Plus, in both
-- directions, and the title stands where MiniMap Plus names its pages. While
-- a layer is shown MiniMap Plus stays on its page with the plain fields; a
-- layer that came by key or by itself gives the page before back when it goes.
-- Everything happens on the player's computer, nothing goes over the network.
FHMiniMapPlus = {}

FHMiniMapPlus.MOD_NAME = "FS25_minimapPlus"

local function isOn()
    return FHSettings.isOn("enabled")
end

function FHMiniMapPlus.isLoaded()
    return g_modIsLoaded ~= nil and g_modIsLoaded[FHMiniMapPlus.MOD_NAME] == true
end

function FHMiniMapPlus:load()
    self.generator = nil
    self.failed = false
end

function FHMiniMapPlus:unload()
    local environment = self.environment
    if environment ~= nil and environment.getMMapOverlayLabel == self.label then
        environment.getMMapOverlayLabel = self.nativeLabel
    end
    if self.generator ~= nil then
        self.generator.cycleSelectedOverlayType = self.nativeCycle
    end
    self.environment, self.generator, self.previousPage = nil, nil, nil
end

function FHMiniMapPlus:isActive()
    return self.generator ~= nil
end

-- MiniMap Plus is ready once the map is loaded. It is recognised by the
-- functions used here, not by its version.
function FHMiniMapPlus:update()
    if not FHTips:isMiniMapPlusOn() then
        -- switched off by the player: our layer goes, its own page comes back
        if self.generator ~= nil then
            FHMiniMap:setLayer(0)
            self:unload()
        end
        return
    end
    if self.generator ~= nil or self.failed or not FHMiniMapPlus.isLoaded() then
        return
    end
    local generator = g_currentMission ~= nil and g_currentMission.mapOverlayGenerator or nil
    if generator == nil then
        return
    end
    local environment = _G[FHMiniMapPlus.MOD_NAME]
    local pages = type(environment) == "table" and environment.MMapPlusMapIDs or nil
    if type(pages) ~= "table" or pages.FIELDS == nil or generator.mMapPlusSelectedOverlayType == nil
        or type(generator.cycleSelectedOverlayType) ~= "function" or type(environment.getMMapOverlayLabel) ~= "function" then
        self.failed = true
        FHUtil.log("The pages of MiniMap Plus were not found; the minimap layers stay on their own key")
        return
    end
    self:connect(generator, environment, pages.FIELDS)
end

function FHMiniMapPlus:connect(generator, environment, fieldsPage)
    self.generator, self.environment, self.fieldsPage = generator, environment, fieldsPage
    self.previousPage = nil

    self.nativeCycle = generator.cycleSelectedOverlayType
    generator.cycleSelectedOverlayType = function(owner, direction)
        direction = direction or 1
        if FHUtil.protect("MiniMap Plus", self.turnPage, self, direction) then
            return
        end
        self.nativeCycle(owner, direction)
        FHUtil.protect("MiniMap Plus", self.onPageTurned, self, direction)
    end

    self.nativeLabel = environment.getMMapOverlayLabel
    self.label = function(page, ...)
        local layer = FHMiniMap:getLayer()
        -- its settings ask for the names of other pages as well
        if layer ~= nil and isOn() and page == generator.mMapPlusSelectedOverlayType then
            return layer:getTitle()
        end
        return self.nativeLabel(page, ...)
    end
    environment.getMMapOverlayLabel = self.label

    -- a layer that was switched on before
    self:onLayerChanged(0, FHMiniMap.layerIndex)
    FHUtil.log("MiniMap Plus found: the minimap layers are pages of its minimap")
end

---------------------------------------------------------------------------
-- Turning the pages: the plain fields, the other pages of MiniMap Plus, our
-- layers, and the fields again.
---------------------------------------------------------------------------

-- Before MiniMap Plus turns its page; true when ours was turned instead.
function FHMiniMapPlus:turnPage(direction)
    if direction == 0 or not isOn() then
        return false
    end
    FHMiniMap:keepChoice()
    local index, count = FHMiniMap.layerIndex, FHMapLayers.MINIMAP_COUNT
    if index == 0 then
        if direction < 0 and self.generator.mMapPlusSelectedOverlayType == self.fieldsPage then
            FHMiniMap:setLayer(count)
            return true
        end
        return false
    end

    self.previousPage = nil
    index = index + (direction > 0 and 1 or -1)
    if index >= 1 and index <= count then
        FHMiniMap:setLayer(index)
        return true
    end
    FHMiniMap:setLayer(0)
    self:showPage(self.fieldsPage)
    -- forward to the plain fields, which are there already, or backward to
    -- the last page of MiniMap Plus
    return direction > 0
end

function FHMiniMapPlus:onPageTurned(direction)
    if direction > 0 and isOn() and FHMiniMap.layerIndex == 0 and self.generator.mMapPlusSelectedOverlayType == self.fieldsPage then
        FHMiniMap:setLayer(1)
    end
end

-- A step of no pages draws the page again and clears the scale that Precision
-- Farming pages have, which cannot be reached in another way.
function FHMiniMapPlus:showPage(page)
    if self.generator.mMapPlusSelectedOverlayType ~= page then
        self.generator.mMapPlusSelectedOverlayType = page
        self.nativeCycle(self.generator, 0)
    end
end

-- MiniMap Plus remembers the shown page for the next game; the fields page
-- under a layer is not the choice of the player.
function FHMiniMapPlus:rememberPage(page)
    local settings, save = self.environment.MMapPlusLocalSettings, self.environment.saveMMapLocalSettings
    if type(settings) == "table" and type(save) == "function" then
        settings.selectedOverlay = page
        save()
    end
end

-- Called by FHMiniMap:setLayer.
function FHMiniMapPlus:onLayerChanged(old, new)
    if self.generator == nil then
        return
    end
    if old == 0 and new > 0 then
        local page = self.generator.mMapPlusSelectedOverlayType
        if page ~= self.fieldsPage then
            self.previousPage = page
            self:showPage(self.fieldsPage)
            self:rememberPage(page)
        end
    elseif new == 0 and self.previousPage ~= nil then
        local page = self.previousPage
        self.previousPage = nil
        self:showPage(page)
    end
end
