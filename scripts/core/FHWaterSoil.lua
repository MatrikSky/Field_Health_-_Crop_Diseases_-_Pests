-- Field Health: works together with Realistic Water & Soil Management, when
-- that mod is active. The water in the soil of a field joins the wetness of
-- the weather, waterlogged, compacted or dry soil and weak roots raise the risk
-- (FHRisk), and crop destroyed by a threat is reported, because that mod
-- notices removed crop only behind a harvester. Its weather needs nothing
-- here: it chooses the weather of the game itself, which FHWeather reads.
FHWaterSoil = {}

FHWaterSoil.MOD_NAME = "FS25_RealisticWaterSoilManagement"
-- grid of points read per field
FHWaterSoil.SAMPLES = 5

FHWaterSoil.TUNING = {
    -- plant available water in the topsoil: 0 = dry, 1 = all the soil can hold;
    -- at this level the soil changes nothing
    normalWater = 0.6,
    -- change of the wetness of the weather per unit of water, and its limit
    effect = 0.25,
    maxShift = 0.15,
    -- {nothing yet, full effect}: water, water, percent, percent
    waterlogged = {1.0, 1.3},
    drought = {0.35, 0.1},
    compaction = {25, 75},
    weakRoots = {85, 40},
    -- share of the compaction of the other layers that counts like the root zone
    topsoilWeight = 0.6,
    subsoilWeight = 0.7
}

local reported = false

function FHWaterSoil.isLoaded()
    return g_modIsLoaded ~= nil and g_modIsLoaded[FHWaterSoil.MOD_NAME] == true
end

local function getEnvironment()
    if not FHWaterSoil.isLoaded() or not FHSettings.isOn("waterSoil") then
        return nil
    end
    local environment = _G[FHWaterSoil.MOD_NAME]
    return type(environment) == "table" and environment or nil
end

-- One line per game session; the mod goes on as if the other one was missing.
local function reportFailure(message)
    if not reported then
        reported = true
        FHUtil.log("Realistic Water & Soil Management could not be used: %s", tostring(message))
    end
end

function FHWaterSoil.reset()
    reported = false
end

-- 0 up to "from", 1 from "to" on; also for falling scales (from > to).
local function scale(value, from, to)
    return FHUtil.clamp((value - from) / (to - from), 0, 1)
end

-- Mean state of the soil at the points: water = mean water in the topsoil, the
-- others are 0..1. Roots are only followed by the other mod where machines or
-- irrigation worked; elsewhere they come back healthy and lower the mean.
local function readPoints(api, points)
    if type(api.isReady) == "function" and not api.isReady() then
        return nil
    end
    local tuning = FHWaterSoil.TUNING
    local sums, count = {water = 0, waterlogged = 0, compaction = 0, drought = 0, weakRoots = 0}, 0
    for _, point in ipairs(points) do
        local state = api.getDetailedSoilStateAtWorldPosition(point.x, point.z)
        local water = type(state) == "table" and type(state.water) == "table" and tonumber(state.water.available01) or nil
        -- a point that could not be read comes back dry, with an unknown soil
        local known = water ~= nil and type(state.soil) == "table" and state.soil.id ~= "unknown"
        if known then
            local layers = type(state.compaction) == "table" and state.compaction or {}
            local crop = type(state.crop) == "table" and state.crop or {}
            -- the root zone matters most for the crop
            local percent = math.max(tonumber(layers.rootZonePercent) or 0, (tonumber(layers.topsoilPercent) or 0) * tuning.topsoilWeight,
                (tonumber(layers.subsoilPercent) or 0) * tuning.subsoilWeight)
            count = count + 1
            sums.water = sums.water + water
            sums.waterlogged = sums.waterlogged + scale(water, tuning.waterlogged[1], tuning.waterlogged[2])
            sums.compaction = sums.compaction + scale(percent, tuning.compaction[1], tuning.compaction[2])
            sums.drought = sums.drought + scale(water, tuning.drought[1], tuning.drought[2])
            sums.weakRoots = sums.weakRoots + scale(tonumber(crop.rootHealthPercent) or 100, tuning.weakRoots[1], tuning.weakRoots[2])
        end
    end
    if count == 0 then
        return nil
    end
    for name, sum in pairs(sums) do
        sums[name] = sum / count
    end
    return sums
end

local function readState(points)
    local environment = getEnvironment()
    local api = environment ~= nil and environment.WaterSoilAPI or nil
    if environment == nil then
        return nil
    end
    if type(api) ~= "table" or type(api.getDetailedSoilStateAtWorldPosition) ~= "function" then
        reportFailure("its soil moisture was not found")
        return nil
    end
    local ok, state = pcall(readPoints, api, points)
    if not ok then
        reportFailure(state)
        return nil
    end
    return state
end

-- {water, waterlogged, compaction, drought, weakRoots} of the field, nil
-- without the other mod.
function FHWaterSoil.getFieldState(field)
    if field == nil or getEnvironment() == nil then
        return nil
    end
    return readState(FHUtil.getSamplePoints(field, FHWaterSoil.SAMPLES))
end

-- The same at one point.
function FHWaterSoil.getPointState(x, z)
    return readState({{x = x, z = z}})
end

-- The state of the field, read once per snapshot.
function FHWaterSoil.getSnapshotState(snapshot)
    if snapshot.soilState == nil then
        snapshot.soilState = FHWaterSoil.getFieldState(snapshot.field) or false
    end
    return snapshot.soilState or nil
end

-- Added to the wetness of the last days (FHWeather:getFactor); 0 without the
-- other mod. state: of FHWaterSoil.getFieldState.
function FHWaterSoil.getWetnessShift(state)
    if state == nil then
        return 0
    end
    local tuning = FHWaterSoil.TUNING
    return FHUtil.clamp((state.water - tuning.normalWater) * tuning.effect, -tuning.maxShift, tuning.maxShift)
end

-- Crop was removed in the parallelogram (corner, end of its width, end of its
-- height). The crop cycle is not reported as ended: most of the crop still
-- stands there, and a new cycle would reset its yield.
function FHWaterSoil.onCropRemoved(xs, zs, xw, zw, xh, zh)
    local environment = getEnvironment()
    if environment == nil then
        return
    end
    local agronomy = environment.RWSM85Agronomy
    if type(agronomy) ~= "table" or type(agronomy.invalidateNativeCropArea) ~= "function" then
        reportFailure("its crop state was not found")
        return
    end
    local ok, message = pcall(agronomy.invalidateNativeCropArea, xs, zs, xw, zw, xh, zh, false)
    if not ok then
        reportFailure(message)
    end
end
