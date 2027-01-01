-- Field Health: a tab of its own in ESC > Settings, next to the tabs of the
-- game. Every player sees the settings; only the admin can change them (the
-- "Game" tab of the game is hidden from players without admin rights, which
-- hid the settings on dedicated servers before 1.3).
FHSettingsPage = {}

FHSettingsPage.GUI_FILE = "xml/settingsPage.xml"
FHSettingsPage.GUI_NAME = "FieldHealthSettings"
FHSettingsPage.SUB_CATEGORY = "FIELD_HEALTH"
FHSettingsPage.HEADER_ICON = "gui.icon_options_generalSettings2"
-- the header of the menu is looked up by the game, so the title is also
-- registered as a text of the game; without that the game's own title is used
FHSettingsPage.HEADER_TEXT = "fieldHealth_settingsTitle"

-- Receives the clicks of the loaded tab.
local Controller = {}
local Controller_mt = Class(Controller, FrameElement)

function Controller.new()
    return FrameElement.new(nil, Controller_mt)
end

function Controller:onClickTab()
    FHSettingsPage:select()
end

local function find(element, test)
    if element == nil then
        return nil
    end
    if test(element) then
        return element
    end
    for _, child in ipairs(element.elements or {}) do
        local found = find(child, test)
        if found ~= nil then
            return found
        end
    end
    return nil
end

local function isOption(element)
    return MultiTextOptionElement ~= nil and element.isa ~= nil and element:isa(MultiTextOptionElement)
end

-- Copies keep the ids and focus data of their template; both are cleared so
-- the game treats them as new elements.
local function clearCopy(element)
    element.id = nil
    element.focusId = nil
    element.focusChangeData = {}
    element.focusActive = false
    element.isAlwaysFocusedOnOpen = false
    for _, child in ipairs(element.elements or {}) do
        clearCopy(child)
    end
end

-- The description below an option is a text element inside the option.
local function setDescription(option, text)
    option.toolTipText = text
    for _, child in ipairs(option.elements or {}) do
        if child.typeName == "Text" and child ~= option.labelElement and child ~= option.textElement and child.setText ~= nil then
            child:setText(text)
            return
        end
    end
end

local function bind(option, name)
    option.onClickCallback = function(_, state)
        if type(state) ~= "number" then
            state = option:getState()
        end
        FHUtil.protect("settings page", FHSettings.select, name, state)
    end
end

-- A row whose value is handled here, not by FHSettings.
local function onChange(option, callback)
    option.onClickCallback = function(_, state)
        if type(state) ~= "number" then
            state = option:getState()
        end
        FHUtil.protect("settings page", callback, state)
    end
end

local function moveTo(element, parent)
    if element.parent ~= nil and element.parent.removeElement ~= nil then
        element.parent:removeElement(element)
    end
    table.insert(parent.elements, element)
    element.parent = parent
end

local function removeTemplate(element)
    if element ~= nil and element.parent ~= nil and element.parent.removeElement ~= nil then
        element.parent:removeElement(element)
    end
end

local function deleteElement(element)
    removeTemplate(element)
    if element ~= nil and element.delete ~= nil then
        element:delete()
    end
end

-- Active mods Field Health works with, in this order; each can be switched off.
-- The first two are settings of the game, MiniMap Plus is the choice of each
-- player (FHTips).
local function listMods()
    local names = {}
    for _, mod in ipairs({{"precisionFarming", FHPrecisionFarming.isActive}, {"waterSoil", FHWaterSoil.isLoaded}, {"miniMapPlus", FHMiniMapPlus.isLoaded}}) do
        if mod[2]() then
            names[#names + 1] = mod[1]
        end
    end
    return names
end

-- Names of the crops of the map and of the active mods, to see whether the
-- sections that depend on them fit.
local function dynamicKey(crops)
    local names = {}
    for _, crop in ipairs(crops) do
        names[#names + 1] = crop.name
    end
    return table.concat(names, " ") .. "|" .. table.concat(listMods(), " ")
end

-- Registers a text in the game's own text table (the menu header reads it
-- there). Mods see a copy of the global table; the game's one is behind it.
local function setGameText(key, text)
    local meta = getmetatable(_G)
    local game = meta ~= nil and type(meta.__index) == "table" and meta.__index or nil
    local i18n = game ~= nil and game.g_i18n or nil
    if i18n == nil or i18n.setText == nil then
        return false
    end
    i18n:setText(key, text)
    return true
end

-- Puts the tab and its page into the settings menu, once per menu.
function FHSettingsPage:install()
    local frame = g_inGameMenu ~= nil and g_inGameMenu.pageSettings or nil
    if frame == nil or frame.subCategoryPages == nil or frame.subCategoryTabs == nil or frame.subCategoryBox == nil
        or frame.subCategoryPages[1] == nil or frame.subCategoryPages[1].parent == nil then
        return false
    end
    -- the menu can outlive a game session: a tab added before is used again
    -- (and a tab that failed half way is never added twice)
    local saved = frame.fieldHealthSettings
    if saved ~= nil then
        if saved.options == nil then
            return false
        end
        self.frame, self.options, self.adminNote, self.layout = frame, saved.options, saved.adminNote, saved.layout
        for name, option in pairs(self.options) do
            bind(option, name)
        end
        self.difficulty = saved.difficulty
        self:bindDifficulty()
        -- another map may have other crops and another game other mods: these
        -- sections are built again for it
        self.templates, self.dynamic = saved.templates, saved.dynamic
        if self.templates ~= nil and saved.cropKey ~= dynamicKey(FHThreats.listMapCrops()) then
            for _, element in ipairs(self.dynamic or {}) do
                deleteElement(element)
            end
            self:fillDynamic(self.layout)
            saved.dynamic, saved.cropKey = self.dynamic, self.cropKey
            saved.cropOptions, saved.tipOptions, saved.modOptions = self.cropOptions, self.tipOptions, self.modOptions
            self.layout:invalidateLayout()
            self:registerFocus(frame, saved.page, saved.tab)
        else
            self.cropOptions, self.tipOptions, self.cropKey = saved.cropOptions or {}, saved.tipOptions or {}, saved.cropKey
            self.modOptions = saved.modOptions or {}
            self:bindDynamic()
        end
        return true
    end
    -- a GUI file that could not be loaded is not tried again on every opening
    if self.loadFailed then
        return false
    end

    local controller = Controller.new()
    g_gui:loadGui(Utils.getFilename(FHSettingsPage.GUI_FILE, FHUtil.MOD_DIRECTORY), FHSettingsPage.GUI_NAME, controller)
    local loaded = g_gui.guis ~= nil and g_gui.guis[FHSettingsPage.GUI_NAME] or nil
    if loaded ~= nil and loaded.target ~= nil then
        controller = loaded.target
    end
    local tab, page, layout = controller.fieldHealthTab, controller.fieldHealthPage, controller.fieldHealthLayout
    if tab == nil or page == nil or layout == nil or controller.fieldHealthHeaderTemplate == nil or controller.fieldHealthRowTemplate == nil then
        self.loadFailed = true
        return false
    end
    frame.fieldHealthSettings = {}

    -- the new tab comes last, so the tabs of the game and other mods keep their numbers
    local position = #frame.subCategoryTabs + 1
    moveTo(page, frame.subCategoryPages[1].parent)
    moveTo(tab, frame.subCategoryBox)
    frame.subCategoryPages[position] = page
    frame.subCategoryTabs[position] = tab
    tab:setTarget(frame, controller)
    page:setTarget(frame, controller)

    InGameMenuSettingsFrame.SUB_CATEGORY[FHSettingsPage.SUB_CATEGORY] = position
    if InGameMenuSettingsFrame.HEADER_SLICES ~= nil then
        InGameMenuSettingsFrame.HEADER_SLICES[position] = FHSettingsPage.HEADER_ICON
    end
    if InGameMenuSettingsFrame.HEADER_TITLES ~= nil then
        -- without an own text the title of the game's first tab, a key that exists
        local own = setGameText(FHSettingsPage.HEADER_TEXT, FHUtil.text("fh_settings_tab"))
        InGameMenuSettingsFrame.HEADER_TITLES[position] = own and FHSettingsPage.HEADER_TEXT or InGameMenuSettingsFrame.HEADER_TITLES[1]
    end
    self:updatePaging(frame, position)

    self:fill(controller, layout)
    -- kept for the crops section of another map
    self.templates = {header = controller.fieldHealthHeaderTemplate, row = controller.fieldHealthRowTemplate}
    self:fillDynamic(layout)
    removeTemplate(controller.fieldHealthRowTemplate)
    removeTemplate(controller.fieldHealthHeaderTemplate)
    layout:invalidateLayout()
    frame.subCategoryBox:invalidateLayout()
    if frame.updateAbsolutePosition ~= nil then
        frame:updateAbsolutePosition()
    end
    self:registerFocus(frame, page, tab)

    self.frame, self.layout = frame, layout
    frame.fieldHealthSettings.options, frame.fieldHealthSettings.adminNote, frame.fieldHealthSettings.layout = self.options, self.adminNote, layout
    local saved = frame.fieldHealthSettings
    saved.difficulty = self.difficulty
    saved.templates, saved.dynamic, saved.cropKey, saved.page, saved.tab = self.templates, self.dynamic, self.cropKey, page, tab
    saved.cropOptions, saved.tipOptions, saved.modOptions = self.cropOptions, self.tipOptions, self.modOptions
    self:fitTabs(frame)
    return true
end

-- The row of tabs is centred and does not wrap: with the tabs of several mods
-- it grows past the menu. Then the texts of all tabs get smaller by the same
-- factor until the row fits; with room enough they keep their own size. Each
-- tab's background is made as wide as the tab again (its width is set once
-- when the tab is loaded).
FHSettingsPage.MIN_TAB_TEXT = 0.6

function FHSettingsPage:fitTabs(frame)
    local box = frame.subCategoryBox
    if box == nil or box.absSize == nil or box.invalidateLayout == nil then
        return
    end
    local tabs = {}
    for _, tab in ipairs(frame.subCategoryTabs) do
        if tab.setTextSize ~= nil and tab.textSize ~= nil then
            tab.fieldHealthTextSize = tab.fieldHealthTextSize or tab.textSize
            tabs[#tabs + 1] = tab
        end
    end
    -- the margins of the tabs do not shrink, so a few steps with a little room to spare
    local scale = 1
    for _ = 1, 8 do
        for _, tab in ipairs(tabs) do
            if tab.textSize ~= tab.fieldHealthTextSize * scale then
                tab:setTextSize(tab.fieldHealthTextSize * scale)
            end
        end
        box:invalidateLayout()
        local width, available = box.maxFlowSize or 0, box.absSize[1]
        if width <= available or scale <= FHSettingsPage.MIN_TAB_TEXT then
            break
        end
        scale = math.max(FHSettingsPage.MIN_TAB_TEXT, scale * available / width * 0.98)
    end
    for _, tab in ipairs(frame.subCategoryTabs) do
        local background = find(tab, function(element) return element ~= tab and element.name == "background" end)
        if background ~= nil and background.setSize ~= nil and tab.absSize ~= nil then
            background:setSize(tab.absSize[1])
        end
    end
    box:invalidateLayout()
    self.fittedTabs = #frame.subCategoryTabs
end

-- The page selector of the menu lists the numbers of the visible tabs; its
-- state is the place in that list, not the number of the tab (hidden tabs,
-- or tabs of other mods added in between, make them differ).
function FHSettingsPage.getPagingState(frame, position)
    local paging = frame ~= nil and frame.subCategoryPaging or nil
    for state, text in ipairs(paging ~= nil and paging.texts or {}) do
        if tonumber(text) == position then
            return state
        end
    end
    return nil
end

function FHSettingsPage:updatePaging(frame, position)
    if frame.updateSubCategoryPages ~= nil then
        frame:updateSubCategoryPages()
    end
    local paging = frame.subCategoryPaging
    if paging == nil or paging.texts == nil or FHSettingsPage.getPagingState(frame, position) ~= nil then
        return
    end
    local texts = paging.texts
    table.insert(texts, tostring(position))
    paging:setTexts(texts)
end

function FHSettingsPage:registerFocus(frame, page, tab)
    if FocusManager == nil or FocusManager.setGui == nil then
        return
    end
    local current = FocusManager.currentGui
    FocusManager:setGui(frame.name)
    for _, element in ipairs({page, tab}) do
        FocusManager:removeElement(element)
        FocusManager:loadElementFromCustomValues(element)
    end
    FocusManager:setGui(current)
end

local function addHeader(template, layout, textKey, list)
    local header = template:clone(layout)
    clearCopy(header)
    header:setText(FHUtil.text(textKey))
    list[#list + 1] = header
end

local function addRow(template, layout, title, description, id, list)
    local row = template:clone(layout)
    clearCopy(row)
    list[#list + 1] = row
    local option = find(row, isOption)
    local titleElement = find(row, function(element) return element.name == "title" end)
    if option == nil or titleElement == nil then
        return nil
    end
    titleElement:setText(title)
    option.id = id
    setDescription(option, description)
    return option
end

-- One header per section and one row per setting; the level of difficulty,
-- which sets several of them, comes first.
function FHSettingsPage:fill(controller, layout)
    local headerTemplate, rowTemplate = controller.fieldHealthHeaderTemplate, controller.fieldHealthRowTemplate

    -- shown on top when the player may not change the settings
    self.adminNote = headerTemplate:clone(layout)
    clearCopy(self.adminNote)
    self.adminNote:setText(FHUtil.text("fh_settings_adminOnly"))

    self.options = {}
    for i, section in ipairs(FHSettings.SECTIONS) do
        local header = headerTemplate:clone(layout)
        clearCopy(header)
        header:setText(FHUtil.text("fh_settings_section_" .. section))
        if i == 1 then
            self.difficulty = addRow(rowTemplate, layout, FHUtil.text("fh_setting_difficulty"), FHUtil.text("fh_setting_difficulty_desc"),
                "fieldHealth_difficulty", {})
            self:bindDifficulty()
        end
        for _, setting in ipairs(FHSettings.OPTIONS) do
            if setting.section == section then
                local row = rowTemplate:clone(layout)
                clearCopy(row)
                local option = find(row, isOption)
                local title = find(row, function(element) return element.name == "title" end)
                if option ~= nil and title ~= nil then
                    title:setText(FHUtil.text("fh_setting_" .. setting.name))
                    option.id = "fieldHealth_" .. setting.name
                    setDescription(option, FHUtil.text("fh_setting_" .. setting.name .. "_desc"))
                    bind(option, setting.name)
                    self.options[setting.name] = option
                end
            end
        end
    end
end

-- The level of difficulty. "Custom" is the first of the texts while the
-- settings match no level. One click would replace the player's own mix, so it
-- is remembered until the game is left and "Custom" brings it back.
function FHSettingsPage:bindDifficulty()
    self.customMix = nil
    if self.difficulty ~= nil then
        onChange(self.difficulty, function(state)
            local index = state - (FHSettingsPage.isCustom and 1 or 0)
            local isMix = FHSettings.getPreset() == nil
            if FHSettings.PRESETS[index] ~= nil then
                if isMix then
                    FHSettingsPage.customMix = {}
                    -- the last level sets every option a level can change
                    for name in pairs(FHSettings.PRESETS[#FHSettings.PRESETS].values) do
                        FHSettingsPage.customMix[name] = FHSettings.getIndex(name)
                    end
                end
                FHSettings.select(FHSettings.PRESET_NAME, index)
            elseif not isMix then
                for name, selected in pairs(FHSettingsPage.customMix or {}) do
                    FHSettings.select(name, selected)
                end
            end
        end)
    end
end

function FHSettingsPage:refreshDifficulty(editable)
    local option = self.difficulty
    if option == nil then
        return
    end
    local preset, texts = FHSettings.getPreset(), FHTips.getLabels(FHSettings.PRESETS)
    FHSettingsPage.isCustom = preset == nil or self.customMix ~= nil
    if FHSettingsPage.isCustom then
        table.insert(texts, 1, FHUtil.text("fh_set_diffCustom"))
    end
    option:setTexts(texts)
    option:setState(preset == nil and 1 or preset + (FHSettingsPage.isCustom and 1 or 0))
    if option.setDisabled ~= nil then
        option:setDisabled(not editable)
    end
end

-- Choices of each player, in this order: kept in the player's profile
-- (FHTips), not in the savegame.
FHSettingsPage.PLAYER_ROWS = {"tips", "tipsFrequency", "alertStyle", "hudStyle", "autoLayer", "tipsReset"}

-- Sections after the game settings: cooperation with the active mods, crops of
-- the map (admin) and the choices of the player (every player for himself, never locked).
function FHSettingsPage:fillDynamic(layout)
    local templates = self.templates
    self.dynamic, self.cropOptions, self.tipOptions, self.modOptions = {}, {}, {}, {}
    local crops = FHThreats.listMapCrops()
    self.cropKey = dynamicKey(crops)
    local mods = listMods()
    if #mods > 0 then
        addHeader(templates.header, layout, "fh_settings_section_mods", self.dynamic)
        for _, name in ipairs(mods) do
            self.modOptions[name] = addRow(templates.row, layout, FHUtil.text("fh_setting_" .. name), FHUtil.text("fh_setting_" .. name .. "_desc"),
                "fieldHealth_" .. name, self.dynamic)
        end
    end
    if #crops > 0 then
        addHeader(templates.header, layout, "fh_settings_section_crops", self.dynamic)
        for _, crop in ipairs(crops) do
            local option = addRow(templates.row, layout, crop.title, FHUtil.text("fh_setting_crop_desc"), "fieldHealth_crop_" .. crop.name, self.dynamic)
            if option ~= nil then
                self.cropOptions[crop.name] = option
            end
        end
    end
    addHeader(templates.header, layout, "fh_settings_section_tips", self.dynamic)
    for _, name in ipairs(FHSettingsPage.PLAYER_ROWS) do
        local option = addRow(templates.row, layout, FHUtil.text("fh_setting_" .. name), FHUtil.text("fh_setting_" .. name .. "_desc"),
            "fieldHealth_" .. name, self.dynamic)
        if option ~= nil then
            self.tipOptions[name] = option
        end
    end
    self:bindDynamic()
end

function FHSettingsPage:bindDynamic()
    for name, option in pairs(self.cropOptions or {}) do
        bind(option, FHSettings.CROP_PREFIX .. name)
    end
    for name, option in pairs(self.modOptions or {}) do
        if name == "miniMapPlus" then
            onChange(option, function(state) FHTips:setMiniMapPlus(state == 1) end)
        else
            bind(option, name)
        end
    end
    local tips = self.tipOptions or {}
    if tips.tips ~= nil then
        onChange(tips.tips, function(state) FHTips:setEnabled(state == 1) end)
    end
    if tips.tipsFrequency ~= nil then
        onChange(tips.tipsFrequency, function(state) FHTips:setFrequency(state) end)
    end
    if tips.alertStyle ~= nil then
        onChange(tips.alertStyle, function(state) FHTips:setAlertStyle(state) end)
    end
    if tips.hudStyle ~= nil then
        onChange(tips.hudStyle, function(state) FHTips:setHudStyle(state) end)
    end
    if tips.autoLayer ~= nil then
        onChange(tips.autoLayer, function(state) FHTips:setAutoLayer(state == 1) end)
    end
    if tips.tipsReset ~= nil then
        onChange(tips.tipsReset, function()
            local option = tips.tipsReset
            -- the dialog takes the mouse release, so the game would keep the
            -- arrow held and click the row again and again (endless dialogs)
            option.isLeftButtonPressed, option.isRightButtonPressed = false, false
            option.wasContinuousTrigger = false
            option.delayTime = math.huge
            for _, button in ipairs({option.leftButtonElement, option.rightButtonElement}) do
                if button ~= nil and button.setPressed ~= nil then
                    button:setPressed(false)
                end
            end
            option:setState(1)
            FHSettingsPage.askTipsReset()
        end)
    end
end

function FHSettingsPage.askTipsReset()
    if YesNoDialog == nil or YesNoDialog.show == nil then
        FHTips:reset()
        return
    end
    if FHSettingsPage.resetAsked then
        return
    end
    FHSettingsPage.resetAsked = true
    YesNoDialog.show(function(yes)
        FHSettingsPage.resetAsked = false
        if yes then
            FHTips:reset()
        end
    end, nil, FHUtil.text("fh_tips_resetQuestion"), FHUtil.text("fh_tips_resetTitle"))
end

-- Shows the tab of the mod (click on it).
function FHSettingsPage:select()
    local frame = self.frame
    local position = InGameMenuSettingsFrame.SUB_CATEGORY[FHSettingsPage.SUB_CATEGORY]
    if frame == nil or position == nil or frame.subCategoryPaging == nil then
        return
    end
    -- the page list may have been rebuilt since: the entry of the tab is
    -- added again if it went missing
    local state = FHSettingsPage.getPagingState(frame, position)
    if state == nil then
        self:updatePaging(frame, position)
        state = FHSettingsPage.getPagingState(frame, position)
    end
    frame.subCategoryPaging:setState(state or position, true)
end

-- Texts, states, the admin lock and the row colours.
function FHSettingsPage:refresh()
    if self.options == nil then
        return
    end
    local editable = FHSettings.canEdit()
    self.editable = editable
    self:refreshDifficulty(editable)
    for _, setting in ipairs(FHSettings.OPTIONS) do
        local option = self.options[setting.name] or (self.modOptions or {})[setting.name]
        if option ~= nil then
            option:setTexts(FHSettings.getLabels(setting))
            option:setState(FHSettings.getIndex(setting.name))
            if option.setDisabled ~= nil then
                option:setDisabled(not editable)
            end
        end
    end
    local onOff = {FHUtil.text("fh_set_on"), FHUtil.text("fh_set_off")}
    for name, option in pairs(self.cropOptions or {}) do
        option:setTexts(onOff)
        option:setState(FHSettings.isCropOn(name) and 1 or 2)
        if option.setDisabled ~= nil then
            option:setDisabled(not editable)
        end
    end
    local miniMapPlus = (self.modOptions or {}).miniMapPlus
    if miniMapPlus ~= nil then
        miniMapPlus:setTexts(onOff)
        miniMapPlus:setState(FHTips:isMiniMapPlusOn() and 1 or 2)
    end
    local tips = self.tipOptions or {}
    if tips.tips ~= nil then
        tips.tips:setTexts(onOff)
        tips.tips:setState(FHTips.enabled == false and 2 or 1)
    end
    if tips.tipsFrequency ~= nil then
        tips.tipsFrequency:setTexts(FHTips.getLabels(FHTips.FREQUENCIES))
        tips.tipsFrequency:setState(FHTips.frequency or FHTips.DEFAULT_FREQUENCY)
    end
    if tips.alertStyle ~= nil then
        tips.alertStyle:setTexts(FHTips.getLabels(FHTips.ALERT_STYLES))
        tips.alertStyle:setState(FHTips.alertStyle or FHTips.DEFAULT_ALERT_STYLE)
    end
    if tips.hudStyle ~= nil then
        tips.hudStyle:setTexts(FHTips.getLabels(FHTips.HUD_STYLES))
        tips.hudStyle:setState(FHTips.hudStyle or FHTips.DEFAULT_HUD_STYLE)
    end
    if tips.autoLayer ~= nil then
        tips.autoLayer:setTexts(onOff)
        tips.autoLayer:setState(FHTips:isAutoLayerOn() and 1 or 2)
    end
    if tips.tipsReset ~= nil then
        -- two equal texts: either arrow is a click on the button
        local reset = FHUtil.text("fh_tips_resetButton")
        tips.tipsReset:setTexts({reset, reset})
        tips.tipsReset:setState(1)
    end
    if self.adminNote ~= nil and self.adminNote.setVisible ~= nil then
        self.adminNote:setVisible(not editable)
    end
    self:colourRows()
end

-- Every second row darker, starting again after each header (as in the game).
function FHSettingsPage:colourRows()
    local colours = InGameMenuSettingsFrame.COLOR_ALTERNATING
    if self.layout == nil or colours == nil then
        return
    end
    local alternate = true
    for _, element in ipairs(self.layout.elements or {}) do
        if element.name == "sectionHeader" then
            alternate = true
        elseif element.setImageColor ~= nil and colours[alternate] ~= nil then
            element:setImageColor(nil, unpack(colours[alternate]))
            alternate = not alternate
        end
    end
    self.layout:invalidateLayout()
end

InGameMenuSettingsFrame.onFrameOpen = Utils.appendedFunction(InGameMenuSettingsFrame.onFrameOpen, function()
    FHUtil.protect("settings page", function()
        if FHSettingsPage.options ~= nil or FHSettingsPage:install() then
            FHSettingsPage:refresh()
            FHSettingsPage:fitTabs(FHSettingsPage.frame)
        end
    end)
end)

-- while the menu is open: other mods may add their tab later, and a player
-- may log in as admin (the rows are unlocked at once)
InGameMenuSettingsFrame.update = Utils.appendedFunction(InGameMenuSettingsFrame.update, function(frame)
    local own = FHSettingsPage.frame
    if own == nil or frame ~= own then
        return
    end
    if own.subCategoryTabs ~= nil and #own.subCategoryTabs ~= FHSettingsPage.fittedTabs then
        FHUtil.protect("settings page", FHSettingsPage.fitTabs, FHSettingsPage, own)
    end
    if FHSettingsPage.options ~= nil and FHSettings.canEdit() ~= FHSettingsPage.editable then
        FHUtil.protect("settings page", FHSettingsPage.refresh, FHSettingsPage)
    end
end)
