-- Field Health: tips in a panel at the bottom of the screen. General tips
-- come one after another in a fixed order, at random intervals, each only in
-- its situation (in a running vehicle with a sprayer of our liquid, or while
-- spraying it); the welcome comes anywhere. Event tips
-- come when something happens: a sprayer with a liquid is ready, the player
-- sprays, a threat reaches the severe stage, a field the player made was
-- found. A threat tip describes a disease
-- or pest the first time it appears on one of the player's fields. Every tip
-- is shown once per player: the history is kept in the player's profile, for
-- all savegames, until the player resets it in the settings. Nothing of this
-- goes into the savegame. A tip stays on the screen until the player closes it
-- with the left mouse button. Alerts about threats on the
-- farm's fields use the same panel and come before tips, also when tips are
-- switched off.
FHTips = {}

FHTips.ACTION = "FH_TIP_CLOSE"
-- alerts shown together in the panel at most (the newest)
FHTips.MAX_ALERTS = 6

FHTips.FILE = "modSettings/FS25_FieldHealth/tips.xml"
FHTips.FILE_VERSION = 1

-- General tips in the order they are shown.
FHTips.GENERAL = {"welcome", "monitoring", "products", "whenToSpray", "protection", "farming", "weather", "aiHelper", "settings"}
-- Event tips in the order they are shown when several wait; threat tips
-- (id THREAT_PREFIX .. threat name) come before all of them.
FHTips.EVENTS = {"severe", "ownField", "sprayerReady", "spraying"}
-- Situation a general tip belongs to (missing = anywhere): "ready" in a
-- running vehicle with a sprayer of our liquid, "spraying" while spraying it.
FHTips.CONTEXTS = {
    monitoring = "ready", products = "ready", whenToSpray = "ready", farming = "ready",
    weather = "ready", aiHelper = "ready", settings = "ready", protection = "spraying"
}
-- the situation lasts this long before a general tip of it comes (ms)
FHTips.CONTEXT_DELAY = 10000
FHTips.THREAT_PREFIX = "threat_"

-- Minutes of play between two general tips (randomised below).
FHTips.FREQUENCIES = {
    {text = "fh_set_rarely", minutes = 20},
    {text = "fh_set_sometimes", minutes = 10},
    {text = "fh_set_often", minutes = 5}
}
FHTips.DEFAULT_FREQUENCY = 2
-- How the player wants alerts about threats: in the panel, as the small
-- notification of the game, or not at all (setting of the player).
FHTips.ALERT_STYLES = {
    {name = "panel", text = "fh_set_alertPanel"},
    {name = "small", text = "fh_set_alertSmall"},
    {name = "off", text = "fh_set_off"}
}
FHTips.DEFAULT_ALERT_STYLE = 1
-- Size of the box on the HUD (FHFieldInfo), a choice of each player as well.
FHTips.HUD_STYLES = {
    {name = "full", text = "fh_set_hudFull"},
    {name = "short", text = "fh_set_hudShort"},
    {name = "off", text = "fh_set_off"}
}
FHTips.DEFAULT_HUD_STYLE = 1
FHTips.FIRST_DELAY = {45000, 90000}
FHTips.SPREAD = {0.6, 1.4}
-- no tip right after another one (ms)
FHTips.DOWNTIME = 45000
-- an event tip that could not be shown at once waits this long at most; a
-- threat description waits longer, as several threats can appear on one day,
-- and so does the one about a field the player made
FHTips.EVENT_WAIT = 120000
FHTips.THREAT_WAIT = 900000
FHTips.CHECK_INTERVAL = 500

FHTips.FADE_IN = 250

FHTips.PANEL = {
    width = 0.38, bottom = 0.1, padding = 0.009, gap = 0.006,
    titleSize = 0.0165, textSize = 0.0145, lineSpacing = 1.25,
    background = {0, 0, 0, 0.72}, divider = {1, 1, 1, 0.18},
    title = {0.45, 0.78, 0.26, 1}, alertTitle = {0.96, 0.42, 0.18, 1}, severeTitle = {0.92, 0.2, 0.16, 1},
    label = {1, 1, 1, 0.55}, text = {1, 1, 1, 1}, footerSize = 0.0125
}

-- shown alerts so far (tests and the network test read them)
FHTips.alertCount = 0
FHTips.lastAlert = nil

function FHTips:load()
    self.enabled = true
    self.frequency = FHTips.DEFAULT_FREQUENCY
    self.alertStyle = FHTips.DEFAULT_ALERT_STYLE
    self.hudStyle = FHTips.DEFAULT_HUD_STYLE
    self.autoLayer = true
    self.miniMapPlus = true
    self.seen = {}
    self.queue = {}
    self.alerts = {}
    self.current = nil
    self.paused = nil
    self.downtime = 0
    self.mouseDown, self.padDown = true, true
    self.checkTimer = 0
    self.context, self.contextTime = nil, 0
    self.nextGeneral = FHTips.randomDelay(FHTips.FIRST_DELAY)
    self.lines = nil
    self:readFile()
end

function FHTips:unload()
    self.current, self.paused = nil, nil
    self.queue, self.alerts = {}, {}
    if self.glyph ~= nil and self.glyph.delete ~= nil then
        pcall(self.glyph.delete, self.glyph)
    end
    self.glyph = nil
end

function FHTips.randomDelay(range)
    return range[1] + math.random() * (range[2] - range[1])
end

function FHTips:getInterval()
    local frequency = FHTips.FREQUENCIES[self.frequency] or FHTips.FREQUENCIES[FHTips.DEFAULT_FREQUENCY]
    local minutes = frequency.minutes * 60000
    return FHTips.randomDelay({minutes * FHTips.SPREAD[1], minutes * FHTips.SPREAD[2]})
end

---------------------------------------------------------------------------
-- History in the player's profile
---------------------------------------------------------------------------

local function filePath()
    return getUserProfileAppPath ~= nil and getUserProfileAppPath() .. FHTips.FILE or nil
end

function FHTips:readFile()
    local path = filePath()
    if path == nil or fileExists == nil or not fileExists(path) then
        return
    end
    local xmlFile = loadXMLFile("fieldHealthTips", path)
    if xmlFile == nil or xmlFile == 0 then
        return
    end
    local enabled = getXMLBool(xmlFile, "fieldHealthTips#enabled")
    if enabled ~= nil then
        self.enabled = enabled
    end
    local frequency = getXMLInt(xmlFile, "fieldHealthTips#frequency")
    if frequency ~= nil and FHTips.FREQUENCIES[frequency] ~= nil then
        self.frequency = frequency
    end
    local alertStyle = getXMLInt(xmlFile, "fieldHealthTips#alertStyle")
    if alertStyle ~= nil and FHTips.ALERT_STYLES[alertStyle] ~= nil then
        self.alertStyle = alertStyle
    end
    local hudStyle = getXMLInt(xmlFile, "fieldHealthTips#hudStyle")
    if hudStyle ~= nil and FHTips.HUD_STYLES[hudStyle] ~= nil then
        self.hudStyle = hudStyle
    end
    local autoLayer = getXMLBool(xmlFile, "fieldHealthTips#autoLayer")
    if autoLayer ~= nil then
        self.autoLayer = autoLayer
    end
    local miniMapPlus = getXMLBool(xmlFile, "fieldHealthTips#miniMapPlus")
    if miniMapPlus ~= nil then
        self.miniMapPlus = miniMapPlus
    end
    for id in string.gmatch(getXMLString(xmlFile, "fieldHealthTips#seen") or "", "%S+") do
        self.seen[id] = true
    end
    delete(xmlFile)
end

function FHTips:writeFile()
    local path = filePath()
    if path == nil or g_dedicatedServer ~= nil then
        return
    end
    if createFolder ~= nil then
        createFolder(getUserProfileAppPath() .. "modSettings/")
        createFolder(getUserProfileAppPath() .. "modSettings/FS25_FieldHealth/")
    end
    local xmlFile = createXMLFile("fieldHealthTips", path, "fieldHealthTips")
    if xmlFile == nil or xmlFile == 0 then
        return
    end
    local seen = {}
    for id in pairs(self.seen) do
        seen[#seen + 1] = id
    end
    table.sort(seen)
    setXMLInt(xmlFile, "fieldHealthTips#version", FHTips.FILE_VERSION)
    setXMLBool(xmlFile, "fieldHealthTips#enabled", self.enabled)
    setXMLInt(xmlFile, "fieldHealthTips#frequency", self.frequency)
    setXMLInt(xmlFile, "fieldHealthTips#alertStyle", self.alertStyle or FHTips.DEFAULT_ALERT_STYLE)
    setXMLInt(xmlFile, "fieldHealthTips#hudStyle", self.hudStyle or FHTips.DEFAULT_HUD_STYLE)
    setXMLBool(xmlFile, "fieldHealthTips#autoLayer", self.autoLayer ~= false)
    setXMLBool(xmlFile, "fieldHealthTips#miniMapPlus", self.miniMapPlus ~= false)
    setXMLString(xmlFile, "fieldHealthTips#seen", table.concat(seen, " "))
    saveXMLFile(xmlFile)
    delete(xmlFile)
end

---------------------------------------------------------------------------
-- Settings of the player (section Tips of the settings tab)
---------------------------------------------------------------------------

function FHTips:setEnabled(enabled)
    self.enabled = enabled == true
    if not self.enabled then
        self.queue, self.paused = {}, nil
        if self.current ~= nil and not self.current.alert then
            self.current = nil
        end
    end
    self:writeFile()
end

function FHTips:setFrequency(index)
    if FHTips.FREQUENCIES[index] ~= nil then
        self.frequency = index
        self.nextGeneral = math.min(self.nextGeneral, self:getInterval())
        self:writeFile()
    end
end

function FHTips:setAlertStyle(index)
    if FHTips.ALERT_STYLES[index] ~= nil then
        self.alertStyle = index
        if FHTips.ALERT_STYLES[index].name ~= "panel" and self.current ~= nil and self.current.alert then
            self:close()
        end
        self:writeFile()
    end
end

-- "panel", "small" or "off"
function FHTips:getAlertStyle()
    local style = FHTips.ALERT_STYLES[self.alertStyle or FHTips.DEFAULT_ALERT_STYLE] or FHTips.ALERT_STYLES[FHTips.DEFAULT_ALERT_STYLE]
    return style.name
end

function FHTips:setHudStyle(index)
    if FHTips.HUD_STYLES[index] ~= nil then
        self.hudStyle = index
        self:writeFile()
    end
end

-- "full", "short" or "off"
function FHTips:getHudStyle()
    local style = FHTips.HUD_STYLES[self.hudStyle or FHTips.DEFAULT_HUD_STYLE] or FHTips.HUD_STYLES[FHTips.DEFAULT_HUD_STYLE]
    return style.name
end

-- Whether the protection layer of the minimap turns on by itself (FHMiniMap).
function FHTips:setAutoLayer(isOn)
    self.autoLayer = isOn == true
    self:writeFile()
end

function FHTips:isAutoLayerOn()
    return self.autoLayer ~= false
end

-- Whether our layers are pages of MiniMap Plus (FHMiniMapPlus).
function FHTips:setMiniMapPlus(isOn)
    self.miniMapPlus = isOn == true
    self:writeFile()
end

function FHTips:isMiniMapPlusOn()
    return self.miniMapPlus ~= false
end

-- Texts of a list of choices ({text = key}) for the menu.
function FHTips.getLabels(choices)
    local labels = {}
    for i, choice in ipairs(choices) do
        labels[i] = FHUtil.text(choice.text)
    end
    return labels
end

-- All tips again, starting with the first one shortly.
function FHTips:reset()
    self.seen = {}
    self.queue = {}
    self.paused = nil
    if self.current ~= nil and not self.current.alert then
        self.current = nil
    end
    self.downtime = 0
    self.nextGeneral = FHTips.FIRST_DELAY[1]
    self:writeFile()
end

---------------------------------------------------------------------------
-- Which tip comes next
---------------------------------------------------------------------------

function FHTips:getNextGeneral()
    local settled = (self.contextTime or 0) >= FHTips.CONTEXT_DELAY
    for _, id in ipairs(FHTips.GENERAL) do
        local context = FHTips.CONTEXTS[id]
        if not self.seen[id] and (context == nil or (settled and context == self.context)) then
            return id
        end
    end
    return nil
end

-- The local player's situation for general tips (FHTips.CONTEXTS).
function FHTips:getContext()
    local sprayer, turnedOn, vehicle = FHProducts:getLocalSprayer()
    if sprayer == nil or vehicle == nil then
        return nil
    end
    if turnedOn then
        return "spraying"
    end
    local rootVehicle = vehicle.getRootVehicle ~= nil and vehicle:getRootVehicle() or vehicle
    if rootVehicle.getIsMotorStarted == nil or rootVehicle:getIsMotorStarted() then
        return "ready"
    end
    return nil
end

function FHTips:updateContext()
    local context = self:getContext()
    if context ~= self.context then
        self.context, self.contextTime = context, 0
    end
end

-- The notification panel of Advanced Damage System sits where ours does:
-- ours waits while it is open. Its globals live in the mod's environment.
function FHTips.isOtherPanelOpen()
    local environment = _G["FS25_AdvancedDamageSystem"]
    local ads = _G.ADS_Main
    if ads == nil and type(environment) == "table" then
        ads = environment.ADS_Main
    end
    local hud = type(ads) == "table" and ads.hud or nil
    local panel = type(hud) == "table" and hud.notificationPanel or nil
    return type(panel) == "table" and panel.isVisible == true and panel.text ~= nil
        and (panel.endTime == nil or g_time == nil or g_time < panel.endTime)
end

-- The threat a threat tip describes, nil for other tips.
function FHTips.getThreat(id)
    if type(id) ~= "string" or string.sub(id, 1, #FHTips.THREAT_PREFIX) ~= FHTips.THREAT_PREFIX then
        return nil
    end
    local name = string.sub(id, #FHTips.THREAT_PREFIX + 1)
    for _, threat in ipairs(FHThreats.LIST) do
        if threat.name == name then
            return threat
        end
    end
    return nil
end

function FHTips.isEvent(id)
    if FHTips.getThreat(id) ~= nil then
        return true
    end
    for _, eventId in ipairs(FHTips.EVENTS) do
        if eventId == id then
            return true
        end
    end
    return false
end

-- Values filled into the texts: names as the game shows them and the
-- protection threshold of the settings, as a whole number of percent.
function FHTips.getArguments(id, extra)
    local threshold = tostring(math.floor(FHSettings.get("protectionThreshold") * 100 + 0.5))
    if id == "monitoring" or id == "sprayerReady" then
        return {FHUtil.text("fh_map_page")}
    elseif id == "ownField" then
        return {extra or "?"}
    elseif id == "protection" then
        return {threshold, FHUtil.text("fh_setting_oneSpray")}
    elseif id == "spraying" then
        return {threshold}
    elseif id == "settings" then
        return {FHUtil.text("fh_setting_farmLimit"), FHUtil.text("fh_setting_oneSpray"), FHUtil.text("fh_settings_section_crops")}
    end
    return {}
end

-- Title and text of a tip; extra is the category of the sprayer's liquid
-- (the insecticide has a text of its own) or the number of the field.
function FHTips.getText(id, extra)
    local threat = FHTips.getThreat(id)
    if threat ~= nil then
        return FHUtil.text(threat.key), FHUtil.text("fh_tipThreat_" .. threat.name)
    end
    local title = FHUtil.text("fh_tip_" .. id .. "_title")
    local text = FHUtil.text("fh_tip_" .. id .. ((id == "sprayerReady" and extra == "pest") and "_pest" or ""))
    local arguments = FHTips.getArguments(id, extra)
    if #arguments > 0 then
        local ok, formatted = pcall(string.format, text, unpack(arguments))
        if ok then
            text = formatted
        end
    end
    return title, text
end

-- The panel can be drawn now (alerts and tips).
function FHTips:canDisplay()
    if g_dedicatedServer ~= nil or g_currentMission == nil or not FHSettings.isOn("enabled") then
        return false
    end
    local farmId = FHUtil.getLocalFarmId()
    if farmId == nil or farmId == 0 then
        return false
    end
    if g_currentMission.paused or (g_gui ~= nil and g_gui:getIsGuiVisible() and not g_gui:getIsOverlayGuiVisible()) then
        return false
    end
    if FHTips.isOtherPanelOpen() then
        return false
    end
    local hud = g_currentMission.hud
    return hud == nil or hud.getIsVisible == nil or hud:getIsVisible()
end

-- Tips can come now.
function FHTips:canShow()
    return self.enabled and self:canDisplay()
end

function FHTips:show(id, extra)
    local title, text = FHTips.getText(id, extra)
    self.current = {id = id, title = title, text = text, time = 0}
    self.lines = nil
    self.seen[id] = true
    self:writeFile()
end

-- Something happened that has a tip of its own.
function FHTips:onEvent(id, extra)
    if not self.enabled or self.seen[id] or not FHTips.isEvent(id) then
        return
    end
    for _, waiting in ipairs(self.queue) do
        if waiting.id == id then
            return
        end
    end
    local isPatient = FHTips.getThreat(id) ~= nil or id == "ownField"
    table.insert(self.queue, {id = id, extra = extra, wait = isPatient and FHTips.THREAT_WAIT or FHTips.EVENT_WAIT})
end

-- A field made by a player was found (FHFieldAreas).
function FHTips:onOwnField(field)
    if g_dedicatedServer == nil and self.queue ~= nil and FHUtil.getOwnerFarmId(field) == FHUtil.getLocalFarmId() then
        self:onEvent("ownField", FHUtil.getFieldLabel(FHUtil.getFieldId(field)))
    end
end

-- Alerts of the simulation (FHSimulation:showAlert, on the clients of the
-- farm): a new threat or one from a neighbour field brings its description.
function FHTips:onAlert(kind, threatKey)
    if kind == "severe" then
        self:onEvent("severe")
        return
    end
    local threat = threatKey ~= nil and FHThreats.get(threatKey) or nil
    if threat ~= nil then
        self:onEvent(FHTips.THREAT_PREFIX .. threat.name)
    end
end

-- An alert of the simulation (text already in the player's language). It
-- takes the panel at once; a tip that was open comes back after it.
function FHTips:addAlert(kind, text)
    table.insert(self.alerts, {kind = kind, text = text})
    while #self.alerts > FHTips.MAX_ALERTS do
        -- a protection that ended matters less than a threat
        local drop = 1
        for i, alert in ipairs(self.alerts) do
            if FHSimulation.EXPIRED_KINDS[alert.kind] ~= nil then
                drop = i
                break
            end
        end
        table.remove(self.alerts, drop)
    end
    FHTips.alertCount = FHTips.alertCount + 1
    FHTips.lastAlert = text
    local current = self.current
    if current ~= nil and not current.alert then
        self.paused = current
    end
    self:showAlerts()
end

function FHTips:showAlerts()
    if #self.alerts == 0 then
        return
    end
    local severe, expired, texts = false, true, {}
    for i, alert in ipairs(self.alerts) do
        severe = severe or alert.kind == "severe"
        expired = expired and FHSimulation.EXPIRED_KINDS[alert.kind] ~= nil
        texts[i] = alert.text
    end
    local titleKey = #self.alerts > 1 and "fh_alert_title_many" or (severe and "fh_alert_title_severe" or "fh_alert_title_new")
    if expired then
        titleKey = "fh_alert_title_expired"
    end
    self.current = {alert = true, severe = severe, title = FHUtil.text(titleKey), text = table.concat(texts, "\n"), time = 0}
    self.lines = nil
end

-- The player closed the panel: alerts are done, a tip that waited behind
-- them comes back, otherwise the next tip comes after a while.
function FHTips:close()
    local current = self.current
    if current == nil then
        return
    end
    self.lines = nil
    if current.alert then
        self.alerts = {}
        self.current, self.paused = self.paused, nil
        if self.current ~= nil then
            self.current.time = 0
        else
            self.downtime = math.max(self.downtime, FHTips.DOWNTIME)
        end
        return
    end
    self.current = nil
    self.downtime = FHTips.DOWNTIME
end

---------------------------------------------------------------------------
-- Input: the panel closes with the left mouse button or the first gamepad
-- button, read straight from the input like the notifications of Advanced
-- Damage System. An action event depended on the input context and on other
-- mods using the same keys; the action FH_TIP_CLOSE only draws the glyph.
---------------------------------------------------------------------------

FHTips.GAMEPAD_BUTTON = 1

function FHTips.isGamepadDown()
    if getNumOfGamepads == nil or getInputButton == nil then
        return false
    end
    for gamepadId = 0, getNumOfGamepads() - 1 do
        if getInputButton(FHTips.GAMEPAD_BUTTON, gamepadId) > 0 then
            return true
        end
    end
    return false
end

-- Closes on a new press only: a button held when the panel came up, or the
-- click that closed a menu, does not close it.
function FHTips:updateInput()
    local mouseDown = Input ~= nil and Input.isMouseButtonPressed ~= nil and Input.isMouseButtonPressed(Input.MOUSE_BUTTON_LEFT) or false
    local padDown = FHTips.isGamepadDown()
    local pressed = (mouseDown and not self.mouseDown) or (padDown and not self.padDown)
    self.mouseDown, self.padDown = mouseDown, padDown
    if pressed and self.current ~= nil and self:canDisplay() and not (g_gui ~= nil and g_gui:getIsGuiVisible()) then
        self:close()
    end
end

-- The local player's sprayer: ready in a running vehicle, or spraying on a field.
function FHTips:checkSprayer()
    local sprayer, turnedOn, vehicle = FHProducts:getLocalSprayer()
    if sprayer == nil or vehicle == nil then
        return
    end
    if turnedOn then
        local x, _, z = FHUtil.getPlayerPosition()
        if x ~= nil and FHUtil.getFieldAt(x, z) ~= nil then
            self:onEvent("spraying")
        end
        return
    end
    local rootVehicle = vehicle.getRootVehicle ~= nil and vehicle:getRootVehicle() or vehicle
    -- also when the sprayer was attached by hand (e.g. a manual attach mod):
    -- the tip comes once the player sits in the tractor and starts it
    if rootVehicle.getIsMotorStarted == nil or rootVehicle:getIsMotorStarted() then
        self:onEvent("sprayerReady", FHProducts:getVehicleCategory(sprayer))
    end
end

function FHTips:update(dt)
    if g_dedicatedServer ~= nil then
        return
    end
    self:updateInput()
    for i = #self.queue, 1, -1 do
        local waiting = self.queue[i]
        waiting.wait = waiting.wait - dt
        if waiting.wait <= 0 then
            table.remove(self.queue, i)
        end
    end
    if not self:canDisplay() then
        return
    end
    -- open until the player closes it
    if self.current ~= nil then
        self.current.time = self.current.time + dt
    end
    if not self.enabled then
        return
    end

    self.checkTimer = self.checkTimer - dt
    if self.checkTimer <= 0 then
        self.checkTimer = FHTips.CHECK_INTERVAL
        FHUtil.protect("tips", self.checkSprayer, self)
        FHUtil.protect("tips", self.updateContext, self)
    end
    self.contextTime = (self.contextTime or 0) + dt
    if self.current ~= nil then
        return
    end
    self.downtime = math.max(0, self.downtime - dt)
    self.nextGeneral = self.nextGeneral - dt
    if self.downtime > 0 then
        return
    end
    -- events first, as they belong to what happens now; threat descriptions
    -- before the other events
    local nextIndex = nil
    for i, waiting in ipairs(self.queue) do
        if nextIndex == nil and FHTips.getThreat(waiting.id) ~= nil then
            nextIndex = i
        end
    end
    for _, eventId in ipairs(FHTips.EVENTS) do
        for i, waiting in ipairs(self.queue) do
            if nextIndex == nil and waiting.id == eventId then
                nextIndex = i
            end
        end
    end
    if nextIndex ~= nil then
        local waiting = table.remove(self.queue, nextIndex)
        if waiting ~= nil and not self.seen[waiting.id] then
            self:show(waiting.id, waiting.extra)
            return
        end
    end
    -- a general tip that is due waits for its situation
    if self.nextGeneral <= 0 then
        local id = self:getNextGeneral()
        if id ~= nil then
            self:show(id)
            self.nextGeneral = self:getInterval()
        end
    end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function textSize(size)
    return getCorrectTextSize ~= nil and getCorrectTextSize(size) or size
end

-- Lines of a text that fit the width.
function FHTips.wrap(text, size, width)
    local lines = {}
    for paragraph in string.gmatch(text .. "\n", "([^\n]*)\n") do
        local line = ""
        for word in string.gmatch(paragraph, "%S+") do
            local candidate = line == "" and word or line .. " " .. word
            if line ~= "" and getTextWidth(size, candidate) > width then
                lines[#lines + 1] = line
                line = word
            else
                line = candidate
            end
        end
        lines[#lines + 1] = line
    end
    while #lines > 0 and lines[#lines] == "" do
        table.remove(lines)
    end
    return lines
end

-- Key and action under the text, drawn with the game's key glyphs; without
-- them only the action is written.
function FHTips:drawFooter(y, size, alpha)
    local label = FHUtil.text("fh_tip_close")
    if self.glyph == nil and InputGlyphElement ~= nil and g_inputDisplayManager ~= nil then
        local ok, glyph = pcall(InputGlyphElement.new, g_inputDisplayManager, size, size)
        self.glyph = ok and glyph or false
        if self.glyph then
            self.glyph.isLeftAligned = true
            if not pcall(self.glyph.setAction, self.glyph, FHTips.ACTION, label, size, true) then
                self.glyph = false
            end
        end
    end
    if self.glyph then
        local glyphWidth = self.glyph:getGlyphWidth()
        local total = glyphWidth + size * 0.4 + getTextWidth(size, label)
        self.glyph:setPosition(0.5 - total * 0.5, y)
        if pcall(self.glyph.draw, self.glyph) then
            return
        end
        self.glyph = false
    end
    setTextBold(false)
    setTextAlignment(RenderText.ALIGN_CENTER)
    setTextColor(1, 1, 1, 0.7 * alpha)
    renderText(0.5, y + size * 0.15, size, label)
end

function FHTips:draw()
    local current = self.current
    if current == nil or not self:canDisplay() then
        return
    end
    local ok, message = pcall(self.drawPanel, self, current)
    -- also after an error: the game draws its own texts the way these are set
    setTextBold(false)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextColor(1, 1, 1, 1)
    if not ok then
        error(message, 0)
    end
end

function FHTips:drawPanel(current)
    local panel = FHTips.PANEL
    local alpha = math.min(1, current.time / FHTips.FADE_IN)
    if alpha <= 0 then
        alpha = 0.01
    end
    local titleSize, bodySize = textSize(panel.titleSize), textSize(panel.textSize)
    local footerSize = textSize(panel.footerSize)
    local width = panel.width
    local inner = width - 2 * panel.padding
    if self.lines == nil then
        self.lines = FHTips.wrap(current.text, bodySize, inner)
    end
    local lineHeight = bodySize * panel.lineSpacing
    local height = panel.padding * 2 + titleSize + panel.gap * 4 + #self.lines * lineHeight + footerSize * 1.4
    local left = 0.5 - width / 2
    local bottom = panel.bottom
    local top = bottom + height

    local function colour(c, a)
        return c[1], c[2], c[3], c[4] * (a or alpha)
    end
    drawFilledRect(left, bottom, width, height, colour(panel.background))

    setTextBold(true)
    setTextAlignment(RenderText.ALIGN_CENTER)
    setTextColor(colour(current.alert and (current.severe and panel.severeTitle or panel.alertTitle) or panel.title))
    local y = top - panel.padding - titleSize
    renderText(0.5, y, titleSize, utf8ToUpper ~= nil and utf8ToUpper(current.title) or current.title)
    y = y - panel.gap
    drawFilledRect(left + panel.padding, y, inner, g_pixelSizeY or (1 / 1080), colour(panel.divider))
    y = y - panel.gap

    setTextBold(false)
    setTextColor(colour(panel.text))
    for _, line in ipairs(self.lines) do
        y = y - lineHeight
        renderText(0.5, y + (lineHeight - bodySize) * 0.5, bodySize, line)
    end
    y = y - panel.gap * 2 - footerSize * 1.2
    self:drawFooter(y, footerSize, alpha)
end
