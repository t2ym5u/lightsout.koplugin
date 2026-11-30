-- ---------------------------------------------------------------------------
-- GF(2) linear algebra for Lights Out.
--
-- Pressing a cell toggles it and its orthogonal neighbours, and pressing
-- twice undoes itself, so a sequence of presses is just the set of cells
-- pressed an odd number of times, in any order. Over GF(2) (arithmetic mod
-- 2) the board is the vector b of lit cells, each press a column of the
-- n²×n² "press matrix" A, and a solution any x with A·x = b.
--
-- Gaussian elimination gives one solution plus a basis of the null space of
-- A (press sets that change nothing: 2 of them on 5×5, 8 on 9×9, none on
-- 6×6..8×8). Every solution is the particular one plus a combination of the
-- basis, so trying all 2^k combinations finds the one with fewest presses:
-- the optimal number of moves.
--
-- Vectors are plain Lua arrays of 0/1, indexed by cell (r-1)*n + c.
-- ---------------------------------------------------------------------------

local GF2 = {}

-- A "graph" says which cells a press toggles: { key = string, N = cells,
-- adj = { [i] = { j, ... } } } (neighbours of i, not i itself). Cell i of a
-- graph whose adj[i] is nil is a hole in the board: pressing it toggles only
-- itself and it is never lit, so the solver leaves it alone. The classic
-- n×n board is GF2.squareGraph(n).
--
-- Reduced row-echelon form of A, computed once per graph key: the
-- elimination steps only depend on A, so they are recorded and replayed on
-- each right-hand side.
local cache = {}

local square_graphs = {}
function GF2.squareGraph(n)
    if square_graphs[n] then return square_graphs[n] end
    local adj = {}
    for r = 1, n do
        for c = 1, n do
            local i, a = (r - 1) * n + c, {}
            if r > 1 then a[#a + 1] = i - n end
            if r < n then a[#a + 1] = i + n end
            if c > 1 then a[#a + 1] = i - 1 end
            if c < n then a[#a + 1] = i + 1 end
            adj[i] = a
        end
    end
    square_graphs[n] = { key = "square:" .. n, N = n * n, adj = adj }
    return square_graphs[n]
end

local function pressMatrix(G)
    local N, A = G.N, {}
    for i = 1, N do
        local row = {}
        for j = 1, N do row[j] = 0 end
        -- Row i: which presses toggle cell i -- itself and its neighbours
        -- (the matrix is symmetric when the neighbourhood is).
        row[i] = 1
        for _, j in ipairs(G.adj[i] or {}) do row[j] = 1 end
        A[i] = row
    end
    return A
end

local function prepare(G)
    if cache[G.key] then return cache[G.key] end
    local N = G.N
    local A = pressMatrix(G)
    -- T tracks the row operations (starts as the identity), so that
    -- T·b is the right-hand side after elimination.
    local T = {}
    for i = 1, N do
        T[i] = {}
        for j = 1, N do T[i][j] = (i == j) and 1 or 0 end
    end
    local pivots, row = {}, 1
    for col = 1, N do
        local p
        for k = row, N do
            if A[k][col] == 1 then p = k; break end
        end
        if p then
            A[row], A[p] = A[p], A[row]
            T[row], T[p] = T[p], T[row]
            for k = 1, N do
                if k ~= row and A[k][col] == 1 then
                    local ak, ar, tk, tr = A[k], A[row], T[k], T[row]
                    for j = 1, N do
                        if ar[j] == 1 then ak[j] = 1 - ak[j] end
                        if tr[j] == 1 then tk[j] = 1 - tk[j] end
                    end
                end
            end
            pivots[#pivots + 1] = col
            row = row + 1
        end
    end
    local rank = #pivots
    local is_pivot = {}
    for _, col in ipairs(pivots) do is_pivot[col] = true end
    -- Null space basis: one vector per free column f, with x_f = 1 and each
    -- pivot variable set to cancel it.
    local basis = {}
    for f = 1, N do
        if not is_pivot[f] then
            local v = {}
            for j = 1, N do v[j] = 0 end
            v[f] = 1
            for k = 1, rank do
                if A[k][f] == 1 then v[pivots[k]] = 1 end
            end
            basis[#basis + 1] = v
        end
    end
    local prep = { N = N, A = A, T = T, pivots = pivots, rank = rank, basis = basis }
    cache[G.key] = prep
    return prep
end

-- Dimension of the null space: how many independent "do nothing" press sets.
function GF2.nullityGraph(G)
    return #prepare(G).basis
end

function GF2.nullity(n)
    return GF2.nullityGraph(GF2.squareGraph(n))
end

-- Press vector that toggles exactly the cells in b (flat 0/1), with the
-- fewest presses. Returns x (flat 0/1) and its weight, or nil when b is not
-- reachable (impossible for boards built by pressing from all-off).
function GF2.solveGraph(G, b)
    local P = prepare(G)
    local N = P.N
    -- Apply the recorded row operations: c = T·b.
    local c = {}
    for i = 1, N do
        local s, ti = 0, P.T[i]
        for j = 1, N do
            if ti[j] == 1 and b[j] == 1 then s = s + 1 end
        end
        c[i] = s % 2
    end
    -- Rows past the rank read 0 = c[i]; a 1 there means no solution.
    for i = P.rank + 1, N do
        if c[i] == 1 then return nil end
    end
    local x = {}
    for j = 1, N do x[j] = 0 end
    for k = 1, P.rank do x[P.pivots[k]] = c[k] end

    -- Fewest presses: try every combination of null-space vectors. Ties go
    -- to the first combination found, so the answer is deterministic.
    local basis = P.basis
    local best, best_w = x, nil
    for mask = 0, 2 ^ #basis - 1 do
        local y, m = {}, mask
        for j = 1, N do y[j] = x[j] end
        for k = 1, #basis do
            if m % 2 == 1 then
                local v = basis[k]
                for j = 1, N do
                    if v[j] == 1 then y[j] = 1 - y[j] end
                end
            end
            m = math.floor(m / 2)
        end
        local w = 0
        for j = 1, N do w = w + y[j] end
        if not best_w or w < best_w then best, best_w = y, w end
    end
    return best, best_w
end

-- ---------------------------------------------------------------------------
-- Three-state lights (mod 3). A light goes off -> dim -> lit -> off, so a
-- press adds 1 (mod 3) to the cell and its neighbours, three presses of one
-- cell do nothing, and a solution is a count 0, 1 or 2 per cell with
-- A·x = -b (mod 3). Same method as above over GF(3): elimination recorded
-- once per graph, then the fewest presses (sum of the counts) over the
-- particular solution plus every combination of the null-space basis --
-- 3^k of them. The shipped boards have k <= 8 (5x5 with connected edges,
-- square or hexagons, measured 2026-11-30: 6561 combinations); beyond
-- MAX_BASIS3 only the first MAX_BASIS3 vectors would be tried, which still
-- gives a solution, just not always the shortest.
-- ---------------------------------------------------------------------------

local MAX_BASIS3 = 8
local cache3 = {}

local function prepare3(G)
    if cache3[G.key] then return cache3[G.key] end
    local N = G.N
    local A = pressMatrix(G)
    local T = {}
    for i = 1, N do
        T[i] = {}
        for j = 1, N do T[i][j] = (i == j) and 1 or 0 end
    end
    local pivots, row = {}, 1
    for col = 1, N do
        local p
        for k = row, N do
            if A[k][col] ~= 0 then p = k; break end
        end
        if p then
            A[row], A[p] = A[p], A[row]
            T[row], T[p] = T[p], T[row]
            -- Scale the pivot to 1 (2 is its own inverse mod 3).
            if A[row][col] == 2 then
                local ar, tr = A[row], T[row]
                for j = 1, N do ar[j] = (2 * ar[j]) % 3; tr[j] = (2 * tr[j]) % 3 end
            end
            for k = 1, N do
                local f = A[k][col]
                if k ~= row and f ~= 0 then
                    local ak, ar, tk, tr = A[k], A[row], T[k], T[row]
                    for j = 1, N do
                        if ar[j] ~= 0 then ak[j] = (ak[j] - f * ar[j]) % 3 end
                        if tr[j] ~= 0 then tk[j] = (tk[j] - f * tr[j]) % 3 end
                    end
                end
            end
            pivots[#pivots + 1] = col
            row = row + 1
        end
    end
    local rank = #pivots
    local is_pivot = {}
    for _, col in ipairs(pivots) do is_pivot[col] = true end
    local basis = {}
    for f = 1, N do
        if not is_pivot[f] then
            local v = {}
            for j = 1, N do v[j] = 0 end
            v[f] = 1
            for k = 1, rank do
                if A[k][f] ~= 0 then v[pivots[k]] = (-A[k][f]) % 3 end
            end
            basis[#basis + 1] = v
        end
    end
    local prep = { N = N, T = T, pivots = pivots, rank = rank, basis = basis }
    cache3[G.key] = prep
    return prep
end

function GF2.nullityGraph3(G)
    return #prepare3(G).basis
end

-- Fewest presses that take the board b (flat 0/1/2) to all off on a
-- three-state board: x (flat counts 0..2) and the total count, or nil when
-- b cannot be reached.
function GF2.solveGraph3(G, b)
    local P = prepare3(G)
    local N = P.N
    local c = {}
    for i = 1, N do
        local s, ti = 0, P.T[i]
        for j = 1, N do
            if ti[j] ~= 0 and b[j] ~= 0 then s = s - ti[j] * b[j] end
        end
        c[i] = s % 3
    end
    for i = P.rank + 1, N do
        if c[i] ~= 0 then return nil end
    end
    local x = {}
    for j = 1, N do x[j] = 0 end
    for k = 1, P.rank do x[P.pivots[k]] = c[k] end
    local basis = P.basis
    local k = math.min(#basis, MAX_BASIS3)
    local best, best_w = x, nil
    for mask = 0, 3 ^ k - 1 do
        local y, m = {}, mask
        for j = 1, N do y[j] = x[j] end
        for t = 1, k do
            local f = m % 3
            if f ~= 0 then
                local v = basis[t]
                for j = 1, N do
                    if v[j] ~= 0 then y[j] = (y[j] + f * v[j]) % 3 end
                end
            end
            m = math.floor(m / 3)
        end
        local w = 0
        for j = 1, N do w = w + y[j] end
        if not best_w or w < best_w then best, best_w = y, w end
    end
    return best, best_w
end

-- The board's solver for `states` (2 or 3).
function GF2.solveFor(G, b, states)
    if states == 3 then return GF2.solveGraph3(G, b) end
    return GF2.solveGraph(G, b)
end

function GF2.solve(n, b)
    return GF2.solveGraph(GF2.squareGraph(n), b)
end

-- Is the flat 0/1 board b solvable at all?
function GF2.solvable(n, b)
    return GF2.solve(n, b) ~= nil
end

return GF2
