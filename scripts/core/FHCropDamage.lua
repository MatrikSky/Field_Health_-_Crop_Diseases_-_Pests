-- Field Health: crop losses of severe threats. The crop of a small, irregular
-- patch is removed from the fruit density map and yields nothing at harvest.
FHCropDamage = {}

-- Area of changed pixels of the fruit density map in square metres.
function FHCropDamage.toSquareMetres(pixels)
    local mission = g_currentMission
    if pixels == nil or pixels <= 0 or mission == nil or mission.getFruitPixelsToSqm == nil then
        return 0
    end
    return pixels * mission:getFruitPixelsToSqm()
end

-- Destroys growing or ripe crop around (x, z); returns changed density pixels.
function FHCropDamage.destroyAt(field, x, z, radius)
    if g_server == nil or field == nil or g_fruitTypeManager == nil or g_terrainNode == nil then
        return 0
    end
    -- the crop of the season, not whatever grows at the field's own point
    local entry = FHSimulation:getEntry(FHUtil.getFieldId(field))
    local desc = entry ~= nil and entry.cropActive and FHUtil.getFruitDesc(entry.cropFruitName) or nil
    if desc == nil or desc.terrainDataPlaneId == nil then
        return 0
    end

    local modifier = DensityMapModifier.new(desc.terrainDataPlaneId, desc.startStateChannel, desc.numStateChannels, g_terrainNode)
    local filter = DensityMapFilter.new(desc.terrainDataPlaneId, desc.startStateChannel, desc.numStateChannels)
    -- growing and harvestable states only; cut or withered crop stays
    filter:setValueCompareParams(DensityValueCompareType.BETWEEN, 1, math.max(1, desc.maxHarvestingGrowthState or 1))
    modifier:setNewTypeIndexMode(DensityIndexCompareMode.ZERO)

    -- two or three small squares, shifted and turned at random
    local changed = 0
    for piece = 1, math.random(2, 3) do
        local size = radius * MathUtil.randomFloat(0.45, 0.75)
        local shift = piece == 1 and 0 or radius * MathUtil.randomFloat(0.3, 0.7)
        local heading = MathUtil.randomFloat(0, math.pi * 2)
        local cx, cz = x + math.cos(heading) * shift, z + math.sin(heading) * shift
        -- on a split field no piece lands on another crop
        if FHFieldMap.cropFilter == nil or FHFieldMap.cropFilter(cx, cz) then
            local turn = MathUtil.randomFloat(0, math.pi * 0.5)
            local ux, uz = math.cos(turn) * size, math.sin(turn) * size
            local sx, sz = cx - ux + uz, cz - uz - ux
            local wx, wz, hx, hz = sx + 2 * ux, sz + 2 * uz, sx - 2 * uz, sz + 2 * ux
            modifier:setParallelogramWorldCoords(sx, sz, wx, wz, hx, hz, DensityCoordType.POINT_POINT_POINT)
            local _, pieceChanged = modifier:executeSetWithStats(0, filter)
            pieceChanged = pieceChanged or 0
            changed = changed + pieceChanged
            if pieceChanged > 0 then
                FHWaterSoil.onCropRemoved(sx, sz, wx, wz, hx, hz)
            end
        end
    end
    return changed
end
