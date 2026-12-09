-- ---------------------------------------------------------------------------
-- LightsOutBoard — game state and logic for Lights Out.
--
-- Pressing a cell toggles it and its neighbours; the goal is to switch
-- every light off. The neighbours come from game-common's grid_topology:
-- the four orthogonal ones on the classic square grid, six on the hexagonal
-- grid, and with "connected edges" a cell on one edge also touches the cell
-- facing it on the opposite edge. Shaped boards (cross, ring...) leave some
-- cells of the n×n square out: they are never lit and cannot be pressed. Puzzles are made by pressing random cells
-- of a dark board, so every one can be solved. Win detection is simply
-- "no light on": any sequence of presses that gets there wins.
--
-- The optimal number of presses, the hint and "Show solution" all come from
-- gf2.lua, which finds the smallest set of cells to press from any position.
--
-- Three-state lights (states = 3, a menu option): a press moves the cell and
-- its neighbours one step along off -> dim -> lit -> off. lights[r][c] is
-- then false (off), 1 (dim) or 2 (lit) instead of false / true, so "is it
-- lit at all" stays a plain truth test; gf2.lua solves it mod 3, and a cell
-- of the plan may need 2 presses.
-- ---------------------------------------------------------------------------

local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local function lrequire(name)
    local key = _dir .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. name .. ".lua"))()
    end
    return package.loaded[key]
end

local UndoStack = require("undo_stack")

local Timer     = require("timer")
local Hint      = require("hint")
local Topology  = require("grid_topology")
local GF2       = lrequire("gf2")

local SIZES     = { 5, 6, 7, 8, 9 }
local DEFAULT_N = 5

-- Board variants. Shapes depend on the grid: a hexagon only makes sense on
-- hexagons, a cross or a ring only on squares. Connected edges need the
-- full rectangle, and a hexagonal grid with connected edges an even number
-- of rows (one more row than n when n is odd).
local GRIDS  = { "square", "hex" }
local SHAPES = {
    square = { "rectangle", "cross", "ring", "diamond" },
    hex    = { "rectangle", "hexagon" },
}

-- The undo stack is saved with the game, so it is bounded like the rest of
-- the fleet's. Saves from before the bound may hold more moves: keep the
-- most recent UNDO_MAX.
local UNDO_MAX = 200
local function recentUndo(list)
    if type(list) ~= "table" or #list <= UNDO_MAX then return list end
    local out = {}
    for i = #list - UNDO_MAX + 1, #list do out[#out + 1] = list[i] end
    return out
end

-- The boards offered in the menu, in menu order: id -> grid, shape, wrap.
local VARIANTS = {
    { id = "square",      grid = "square", shape = "rectangle", wrap = false },
    { id = "square_wrap", grid = "square", shape = "rectangle", wrap = true },
    { id = "cross",       grid = "square", shape = "cross",     wrap = false },
    { id = "ring",        grid = "square", shape = "ring",      wrap = false },
    { id = "diamond",     grid = "square", shape = "diamond",   wrap = false },
    { id = "hex",         grid = "hex",    shape = "rectangle", wrap = false },
    { id = "hex_wrap",    grid = "hex",    shape = "rectangle", wrap = true },
    { id = "hexagon",     grid = "hex",    shape = "hexagon",   wrap = false },
}
local VARIANT_BY_ID = {}
for _, v in ipairs(VARIANTS) do VARIANT_BY_ID[v.id] = v end

local function validShape(grid, shape)
    for _, s in ipairs(SHAPES[grid] or {}) do
        if s == shape then return true end
    end
    return false
end

-- How many random cells are pressed to build the puzzle, by difficulty.
-- "hard" presses each cell with probability 1/2, which gives a uniformly
-- random solvable board -- typically half the grid or so to press.
--
-- 5x5 is the exception: two independent sets of presses do nothing there,
-- so the fewest presses that undo 2n = 10 random ones is about 10 anyway --
-- as many as a fully random board. Its Medium presses 7 cells and keeps a
-- board that needs at least 6, and its Hard keeps only boards that need at
-- least 12 presses (15 is the most any 5x5 board needs). Larger boards
-- already spread out (Easy n-1, Medium 2n, Hard about n*n/3 and up).
-- Called with (n of the classic board or 0 for a variant, side n).
local PRESSES = {
    easy   = function(_, n) return math.max(3, n - 1) end,
    medium = function(k, n) return k == 5 and 7 or 2 * n end,
}

-- Fewest presses a kept puzzle must need (a dark board or a one-press
-- puzzle is never worth playing).
local MIN_PAR = {
    easy   = function()  return 2 end,
    medium = function(n) return n == 5 and 6 or 2 end,
    hard   = function(n) return n == 5 and 12 or 2 end,
}

local LightsOutBoard = {}
LightsOutBoard.__index = LightsOutBoard

function LightsOutBoard:new(opts)
    opts = opts or {}
    local n = opts.n or DEFAULT_N
    local v = opts.variant and VARIANT_BY_ID[opts.variant]
    if v then
        opts = { n = n, difficulty = opts.difficulty, grid = v.grid, shape = v.shape, wrap = v.wrap,
                 states = opts.states }
    end
    local grid  = (opts.grid == "hex") and "hex" or "square"
    local shape = opts.shape or "rectangle"
    if not validShape(grid, shape) then shape = "rectangle" end
    local wrap  = opts.wrap and shape == "rectangle" or false
    local rows  = (grid == "hex" and wrap and n % 2 == 1) and n + 1 or n
    local cols  = n
    if shape == "hexagon" then
        -- Size n is a hexagon of side n - 2 (19 to 127 cells), which fills
        -- a square of 2n - 5 cells a side.
        rows, cols = 2 * n - 5, 2 * n - 5
    end
    local b = setmetatable({
        n             = n,
        rows          = rows,
        cols          = cols,
        grid          = grid,
        shape         = shape,
        wrap          = wrap,
        difficulty    = opts.difficulty or "easy",
        states        = opts.states == 3 and 3 or 2,
        lights        = {},    -- lights[r][c] = true when lit
        start         = {},    -- flat 0/1 copy of the starting board
        par           = 0,     -- fewest presses that solve the start
        moves         = 0,
        hints_used    = 0,
        show_solution = false,
        selected      = nil,
        undo_stack    = UndoStack:new({ max_size = UNDO_MAX }),
        timer         = Timer:new(),
        _plan_key     = nil,   -- cache for getPlan()
        _plan         = nil,
        _plan_w       = nil,
    }, self)
    b:_buildTopology()
    for r = 1, rows do
        b.lights[r] = {}
        for c = 1, cols do b.lights[r][c] = false end
    end
    return b
end

-- The topology, each cell's neighbour list, and the press graph gf2 solves.
function LightsOutBoard:_buildTopology()
    local topo = Topology.new{
        kind = self.grid, rows = self.rows, cols = self.cols, wrap = self.wrap,
        mask = Topology.shapeMask(self.shape, self.rows, self.cols),
    }
    self.topo = topo
    self.nbrs = {}
    local adj = {}
    for _, p in ipairs(topo:cells()) do
        local i = topo:index(p.r, p.c)
        local list, a = {}, {}
        for _, nb in ipairs(topo:neighbours(p.r, p.c)) do
            list[#list + 1] = { nb.r, nb.c }
            a[#a + 1] = topo:index(nb.r, nb.c)
        end
        self.nbrs[i] = list
        adj[i] = a
    end
    if self.grid == "square" and self.shape == "rectangle" and not self.wrap then
        self.graph = GF2.squareGraph(self.cols)
    else
        self.graph = {
            key = table.concat({ self.grid, self.shape, tostring(self.wrap), self.rows, self.cols }, ":"),
            N = self.rows * self.cols, adj = adj,
        }
    end
end

-- Whether (r, c) is a cell of this board (false for the holes of a shape).
function LightsOutBoard:hasCell(r, c)
    return self.topo:has(r, c)
end

-- Id of the board's variant (see VARIANTS): "square" for the classic one.
function LightsOutBoard:variantId()
    for _, v in ipairs(VARIANTS) do
        if v.grid == self.grid and v.shape == self.shape and v.wrap == self.wrap then return v.id end
    end
    return "square"
end

-- Suffix for per-variant best scores: "" for the classic board, so the
-- best scores saved before the variants keep counting.
function LightsOutBoard:variantKey()
    local id = self:variantId()
    if self.states == 3 then return id .. "_3" end
    return id == "square" and "" or id
end

-- ---------------------------------------------------------------------------
-- Rules
-- ---------------------------------------------------------------------------

-- One step of a light: off/on, or off -> dim -> lit -> off.
local function step2(v) return not v end
local function step3(v)
    if not v then return 1 end
    if v == 1 then return 2 end
    return false
end

-- Toggle (r, c) and its neighbours, with no bookkeeping.
function LightsOutBoard:_toggle(r, c)
    local L = self.lights
    local step = self.states == 3 and step3 or step2
    L[r][c] = step(L[r][c])
    for _, nb in ipairs(self.nbrs[(r - 1) * self.cols + c]) do
        L[nb[1]][nb[2]] = step(L[nb[1]][nb[2]])
    end
end

-- A player's press: counted, undoable. Refused once the board is dark.
function LightsOutBoard:press(r, c)
    if self:isSolved() or not self:hasCell(r, c) then return false end
    self:_toggle(r, c)
    self.undo_stack:push({ r = r, c = c })
    self.moves = self.moves + 1
    self.selected = nil
    if not self.timer:isRunning() then self.timer:start() end
    if self:isSolved() then self.timer:stop() end
    return true
end

function LightsOutBoard:canUndo()
    return self.undo_stack:canUndo() and not self:isSolved()
end

-- A press is its own inverse, so undoing is pressing again (twice more
-- with three states: three presses do nothing).
function LightsOutBoard:undo()
    if not self:canUndo() then return false end
    local e = self.undo_stack:pop()
    for _ = 1, self.states - 1 do self:_toggle(e.r, e.c) end
    self.moves = math.max(0, self.moves - 1)
    self.selected = nil
    return true
end

function LightsOutBoard:countLit()
    local k = 0
    for r = 1, self.rows do
        for c = 1, self.cols do
            if self.lights[r][c] then k = k + 1 end
        end
    end
    return k
end

function LightsOutBoard:isSolved()
    return self.lights[1] ~= nil and self:countLit() == 0
end

function LightsOutBoard:_flat()
    local out, cols = {}, self.cols
    for r = 1, self.rows do
        for c = 1, cols do
            local v = self.lights[r][c]
            out[(r - 1) * cols + c] = (v == true and 1) or (v or 0)
        end
    end
    return out
end

function LightsOutBoard:_setFlat(flat)
    local cols = self.cols
    for r = 1, self.rows do
        self.lights[r] = self.lights[r] or {}
        for c = 1, cols do
            local v = flat[(r - 1) * cols + c]
            if self.states == 3 then
                self.lights[r][c] = (v == 1 or v == 2) and self:hasCell(r, c) and v or false
            else
                self.lights[r][c] = v == 1 and self:hasCell(r, c)
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Generation
-- ---------------------------------------------------------------------------

function LightsOutBoard:generate(difficulty)
    self.difficulty = difficulty or self.difficulty
    local n = self.n
    local count = PRESSES[self.difficulty]
    local classic = self:variantKey() == ""
    -- The 5x5 thresholds are about the classic board's null space; any
    -- other board uses the general ones.
    local min_par = (MIN_PAR[self.difficulty] or MIN_PAR.easy)(classic and n or 0)
    local all = self.topo:cells()
    local N = #all
    repeat
        for r = 1, self.rows do
            for c = 1, self.cols do self.lights[r][c] = false end
        end
        if count then
            -- k distinct random cells (partial Fisher-Yates).
            local cells = {}
            for i = 1, N do cells[i] = i end
            for i = 1, math.min(count(classic and n or 0, n), N) do
                local j = math.random(i, N)
                cells[i], cells[j] = cells[j], cells[i]
                local p = all[cells[i]]
                -- Three states: once or twice, both draws kept identical
                -- to before on two-state boards.
                for _ = 1, self.states == 3 and math.random(2) or 1 do self:_toggle(p.r, p.c) end
            end
        else
            for _, p in ipairs(all) do
                if self.states == 3 then
                    for _ = 1, math.random(3) - 1 do self:_toggle(p.r, p.c) end
                elseif math.random(2) == 1 then
                    self:_toggle(p.r, p.c)
                end
            end
        end
        -- Presses can cancel out (on 5x5 and 9x9 some sets do nothing), so
        -- the optimum may be below the count pressed: draw again until the
        -- puzzle needs enough presses for its level.
        local _, w = GF2.solveFor(self.graph, self:_flat(), self.states)
        self.par = w or 0
    until self.par >= min_par

    self.start         = self:_flat()
    self.moves         = 0
    self.hints_used    = 0
    self.show_solution = false
    self.selected      = nil
    self._plan_key     = nil
    self.undo_stack:clear()
    self.timer:reset()
    self.timer:start()
end

-- Back to the starting board.
function LightsOutBoard:restart()
    self:_setFlat(self.start)
    self.moves    = 0
    self.selected = nil
    self.undo_stack:clear()
    self.timer:start()
end

-- ---------------------------------------------------------------------------
-- Solution
-- ---------------------------------------------------------------------------

-- Fewest presses from the current board: plan[r][c] = how many times to
-- press the cell (1, or 2 with three states; false for none), plus the
-- total. Cached on the board's contents, since the hint
-- module asks once per cell.
function LightsOutBoard:getPlan()
    local flat = self:_flat()
    local key = table.concat(flat)
    if self._plan_key ~= key then
        local x, w = GF2.solveFor(self.graph, flat, self.states)
        local plan, cols = {}, self.cols
        for r = 1, self.rows do
            plan[r] = {}
            for c = 1, cols do
                local k = x and x[(r - 1) * cols + c] or 0
                plan[r][c] = k > 0 and k
            end
        end
        self._plan_key, self._plan, self._plan_w = key, plan, w or 0
    end
    return self._plan, self._plan_w
end

function LightsOutBoard:isShowingSolution()
    return self.show_solution
end

function LightsOutBoard:toggleSolution()
    self.show_solution = not self.show_solution
    self.selected = nil
end

function LightsOutBoard:setSelection(r, c)
    self.selected = { r = r, c = c }
end

-- ---------------------------------------------------------------------------
-- Hints: point at a cell of the optimal plan, then press it. No cell is ever
-- "wrong" here (any press can be undone by pressing again), so the player's
-- side is always empty and every hint is a fill.
-- ---------------------------------------------------------------------------

Hint.install(LightsOutBoard, {
    getUser     = function() return nil end,
    getSolution = function(b, r, c) return b:getPlan()[r][c] or nil end,
    setCell     = function(b, r, c) return b:press(r, c) end,
})

-- ---------------------------------------------------------------------------
-- Persistence
-- ---------------------------------------------------------------------------

function LightsOutBoard:serialize()
    -- Timer:serialize stops the clock to bank the elapsed time; keep it
    -- running, since saving happens after every press.
    local timer = self.timer:serialize()
    if timer.was_running then self.timer:start() end
    return {
        n          = self.n,
        grid       = self.grid,
        shape      = self.shape,
        wrap       = self.wrap,
        difficulty = self.difficulty,
        states     = self.states ~= 2 and self.states or nil,
        lights     = self:_flat(),
        start      = self.start,
        par        = self.par,
        moves      = self.moves,
        hints_used = self.hints_used,
        timer      = timer,
        undo       = self.undo_stack:serialize(),
    }
end

function LightsOutBoard:load(data)
    if type(data) ~= "table" or not data.n or type(data.lights) ~= "table" then
        return false
    end
    -- Saves from before the variants have no grid/shape/wrap: classic.
    local shape = LightsOutBoard:new{ n = data.n, grid = data.grid, shape = data.shape, wrap = data.wrap,
                                      states = data.states }
    local cells = shape.rows * shape.cols
    if #data.lights ~= cells then return false end
    self.n, self.rows, self.cols = shape.n, shape.rows, shape.cols
    self.grid, self.shape, self.wrap = shape.grid, shape.shape, shape.wrap
    self.states = shape.states
    self.topo, self.nbrs, self.graph = shape.topo, shape.nbrs, shape.graph
    self.lights = {}
    self:_setFlat(data.lights)
    self.difficulty    = data.difficulty or self.difficulty
    self.start         = (type(data.start) == "table" and #data.start == cells)
                         and data.start or self:_flat()
    self.par           = data.par or select(2, GF2.solveFor(self.graph, self.start, self.states)) or 0
    self.moves         = data.moves or 0
    self.hints_used    = data.hints_used or 0
    self.show_solution = false
    self.selected      = nil
    self._plan_key     = nil
    self.timer         = Timer:new()
    if data.timer then self.timer:load(data.timer) end
    self.undo_stack:load(recentUndo(data.undo))
    return true
end

LightsOutBoard.SIZES     = SIZES
LightsOutBoard.GRIDS     = GRIDS
LightsOutBoard.VARIANTS  = VARIANTS
LightsOutBoard.SHAPES    = SHAPES
LightsOutBoard.DEFAULT_N = DEFAULT_N

return LightsOutBoard
