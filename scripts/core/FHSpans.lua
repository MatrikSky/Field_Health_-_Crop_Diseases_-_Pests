-- Field Health: areas of the field map as spans of cells per row:
-- {[z] = {first x, last x, first x, last x, ...}}, in order and with a gap
-- between two spans. A field of ten hectares is a few hundred numbers instead
-- of 25 000 cells, and whole rows are compared and joined at once.
-- Lists of spans are never changed after they were put into an area, so areas
-- may share them.
FHSpans = {}

local NONE = {}

local function push(spans, first, last)
    local n = #spans
    spans[n + 1], spans[n + 2] = first, last
end

---------------------------------------------------------------------------
-- Lists of spans of one row
---------------------------------------------------------------------------

function FHSpans.unite(a, b)
    a, b = a or NONE, b or NONE
    if a[1] == nil then
        return b
    elseif b[1] == nil then
        return a
    end
    local result, i, j = {}, 1, 1
    local first, last = nil, nil
    while a[i] ~= nil or b[j] ~= nil do
        local nextFirst, nextLast
        if b[j] == nil or (a[i] ~= nil and a[i] <= b[j]) then
            nextFirst, nextLast, i = a[i], a[i + 1], i + 2
        else
            nextFirst, nextLast, j = b[j], b[j + 1], j + 2
        end
        if first == nil then
            first, last = nextFirst, nextLast
        elseif nextFirst <= last + 1 then
            last = math.max(last, nextLast)
        else
            push(result, first, last)
            first, last = nextFirst, nextLast
        end
    end
    push(result, first, last)
    return result
end

function FHSpans.intersect(a, b)
    a, b = a or NONE, b or NONE
    local result, i, j = {}, 1, 1
    while a[i] ~= nil and b[j] ~= nil do
        local first, last = math.max(a[i], b[j]), math.min(a[i + 1], b[j + 1])
        if first <= last then
            push(result, first, last)
        end
        if a[i + 1] < b[j + 1] then
            i = i + 2
        else
            j = j + 2
        end
    end
    return result
end

-- The parts of a that are not in b.
function FHSpans.subtract(a, b)
    a, b = a or NONE, b or NONE
    if a[1] == nil or b[1] == nil then
        return a
    end
    local result, j = {}, 1
    for i = 1, #a, 2 do
        local first, last = a[i], a[i + 1]
        while b[j] ~= nil and b[j + 1] < first do
            j = j + 2
        end
        local k = j
        while b[k] ~= nil and b[k] <= last do
            if b[k] > first then
                push(result, first, b[k] - 1)
            end
            first = b[k + 1] + 1
            k = k + 2
        end
        if first <= last then
            push(result, first, last)
        end
    end
    return result
end

-- Every span one cell longer at both ends, within the row of the map.
local function widen(spans, size)
    local result = {}
    for i = 1, #(spans or NONE), 2 do
        local first, last = math.max(spans[i] - 1, 0), math.min(spans[i + 1] + 1, size - 1)
        local n = #result
        if n > 0 and first <= result[n] + 1 then
            result[n] = last
        else
            push(result, first, last)
        end
    end
    return result
end

-- Every span one cell shorter at both ends.
local function narrow(spans)
    local result = {}
    for i = 1, #(spans or NONE), 2 do
        if spans[i + 1] - spans[i] >= 2 then
            push(result, spans[i] + 1, spans[i + 1] - 1)
        end
    end
    return result
end

---------------------------------------------------------------------------
-- Areas
---------------------------------------------------------------------------

-- Last cell of the span that holds the cell, nil when none does.
local function endOfSpan(spans, x)
    if spans ~= nil then
        for i = 1, #spans, 2 do
            if x < spans[i] then
                return nil
            elseif x <= spans[i + 1] then
                return spans[i + 1]
            end
        end
    end
    return nil
end

function FHSpans.contains(rows, x, z)
    return endOfSpan(rows[z], x) ~= nil
end

-- Adds a span; spans it touches become one with it.
function FHSpans.add(rows, z, first, last)
    local spans = rows[z]
    if spans == nil then
        rows[z] = {first, last}
    elseif first > spans[#spans] + 1 then
        push(spans, first, last)
    else
        rows[z] = FHSpans.unite(spans, {first, last})
    end
end

-- Number of cells and the first and last row and column: count, x0, z0, x1, z1.
function FHSpans.measure(rows)
    local count, x0, z0, x1, z1 = 0, math.huge, math.huge, -math.huge, -math.huge
    for z, spans in pairs(rows) do
        for i = 1, #spans, 2 do
            count = count + spans[i + 1] - spans[i] + 1
        end
        x0, x1 = math.min(x0, spans[1]), math.max(x1, spans[#spans])
        z0, z1 = math.min(z0, z), math.max(z1, z)
    end
    return count, x0, z0, x1, z1
end

function FHSpans.equal(a, b)
    for z, spans in pairs(a) do
        local other = b[z]
        if other == nil or #other ~= #spans then
            return false
        end
        for i = 1, #spans do
            if spans[i] ~= other[i] then
                return false
            end
        end
    end
    for z in pairs(b) do
        if a[z] == nil then
            return false
        end
    end
    return true
end

-- All rows of two areas together.
function FHSpans.join(a, b)
    local rows = {}
    for z, spans in pairs(a) do
        rows[z] = FHSpans.unite(spans, b[z])
    end
    for z, spans in pairs(b) do
        rows[z] = rows[z] or spans
    end
    return rows
end

-- The cells next to an area, as an area.
function FHSpans.border(rows, size)
    local border = {}
    local function addRow(z)
        if z < 0 or z >= size or border[z] ~= nil then
            return
        end
        local near = FHSpans.unite(FHSpans.unite(widen(rows[z], size), rows[z - 1]), rows[z + 1])
        border[z] = FHSpans.subtract(near, rows[z])
    end
    for z in pairs(rows) do
        addRow(z - 1)
        addRow(z)
        addRow(z + 1)
    end
    for z, spans in pairs(border) do
        if spans[1] == nil then
            border[z] = nil
        end
    end
    return border
end

-- Parts narrower than twice the radius disappear, all others keep their
-- shape. Cells of "around" (the field an area belongs to) count as filled.
function FHSpans.open(rows, radius, size, around)
    around = around or NONE
    local kept = rows
    for _ = 1, radius do
        local filled, eroded = {}, {}
        local function fill(z)
            if filled[z] == nil then
                filled[z] = FHSpans.unite(kept[z], around[z])
            end
            return filled[z]
        end
        for z, spans in pairs(kept) do
            local rest = FHSpans.intersect(spans, narrow(fill(z)))
            rest = FHSpans.intersect(FHSpans.intersect(rest, fill(z - 1)), fill(z + 1))
            if rest[1] ~= nil then
                eroded[z] = rest
            end
        end
        kept = eroded
    end
    for _ = 1, radius do
        local grown = {}
        for row in pairs(kept) do
            for z = row - 1, row + 1 do
                if grown[z] == nil and rows[z] ~= nil then
                    local near = FHSpans.unite(FHSpans.unite(widen(kept[z], size), kept[z - 1]), kept[z + 1])
                    grown[z] = FHSpans.intersect(near, rows[z])
                end
            end
        end
        for z, spans in pairs(grown) do
            if spans[1] == nil then
                grown[z] = nil
            end
        end
        kept = grown
    end
    return kept
end

-- A cell well inside the area: the middle of a long span near the middle row.
function FHSpans.findCentre(rows)
    local _, _, z0, _, z1 = FHSpans.measure(rows)
    local middle = (z0 + z1) * 0.5
    local best, bestX, bestZ = -math.huge, nil, nil
    for z, spans in pairs(rows) do
        for i = 1, #spans, 2 do
            local score = spans[i + 1] - spans[i] - math.abs(z - middle) * 0.5
            if score > best or (score == best and z < bestZ) then
                best, bestX, bestZ = score, math.floor((spans[i] + spans[i + 1]) * 0.5), z
            end
        end
    end
    return bestX, bestZ
end

-- All cells of an area in one list: x, z, x, z, ...
function FHSpans.listCells(rows)
    local cells, n = {}, 0
    for z, spans in pairs(rows) do
        for i = 1, #spans, 2 do
            for x = spans[i], spans[i + 1] do
                cells[n + 1], cells[n + 2] = x, z
                n = n + 2
            end
        end
    end
    return cells
end

-- An area as one list along the rows: z, first x, last x, ...; count: cells.
function FHSpans.toRuns(rows)
    local order = {}
    for z in pairs(rows) do
        order[#order + 1] = z
    end
    table.sort(order)
    local runs, n, count = {}, 0, 0
    for _, z in ipairs(order) do
        local spans = rows[z]
        for i = 1, #spans, 2 do
            runs[n + 1], runs[n + 2], runs[n + 3] = z, spans[i], spans[i + 1]
            n = n + 3
            count = count + spans[i + 1] - spans[i] + 1
        end
    end
    runs.count = count
    return runs
end

---------------------------------------------------------------------------
-- Connected cells
---------------------------------------------------------------------------

-- Search for the cells connected with a start for which accepts(x, z) is
-- true. It is done in steps, so a large area does not stop the game; with
-- more cells than the limit it ends with tooLarge.
function FHSpans.newSearch(size, accepts, limit)
    return {size = size, accepts = accepts, limit = limit, rows = {}, count = 0, stack = {}, top = 0}
end

function FHSpans.addStart(search, z, first, last)
    local stack, top = search.stack, search.top
    stack[top + 1], stack[top + 2], stack[top + 3] = z, first, last
    search.top = top + 3
end

-- Looks at about that many cells. Returns true when the search is finished
-- and the number of cells looked at.
function FHSpans.runSearch(search, cells)
    local stack, rows, accepts, size = search.stack, search.rows, search.accepts, search.size
    local looked = 0
    while search.top > 0 and looked < cells do
        local top = search.top
        local z, x, last = stack[top - 2], stack[top - 1], stack[top]
        search.top = top - 3
        while x <= last do
            local spanEnd = endOfSpan(rows[z], x)
            if spanEnd ~= nil then
                -- the cell behind a span was looked at when the span was found
                x = spanEnd + 2
            else
                looked = looked + 1
                if accepts(x, z) then
                    local from, to = x, x
                    while from > 0 and accepts(from - 1, z) do
                        from = from - 1
                    end
                    while to < size - 1 and accepts(to + 1, z) do
                        to = to + 1
                    end
                    looked = looked + to - from + 2
                    FHSpans.add(rows, z, from, to)
                    search.count = search.count + to - from + 1
                    if search.count > search.limit then
                        search.tooLarge = true
                        search.top = 0
                        return true, looked
                    end
                    if z > 0 then
                        FHSpans.addStart(search, z - 1, from, to)
                    end
                    if z < size - 1 then
                        FHSpans.addStart(search, z + 1, from, to)
                    end
                    x = to + 2
                else
                    x = x + 1
                end
            end
        end
    end
    return search.top == 0, looked
end
