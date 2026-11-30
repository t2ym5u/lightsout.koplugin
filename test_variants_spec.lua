local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

package.preload["gettext"] = function()
    return setmetatable({}, { __call = function(_, s) return s end })
end
package.path = DIR .. "common/?.lua;" .. DIR .. "?.lua;" .. package.path

-- Board variants: hexagons, connected edges, shaped boards. Each one must
-- build solvable boards whose optimal plan really switches everything off,
-- keep its holes dark and untouchable, save and load, and order its levels.
describe("Lights Out variants", function()
    local Board

    setup(function()
        Board = dofile(DIR .. "board.lua")
    end)

    local function newBoard(n, variant, diff, seed)
        math.randomseed(seed or 42)
        local b = Board:new{ n = n, variant = variant }
        b:generate(diff or "easy")
        return b
    end

    local function pressPlan(b)
        local plan = b:getPlan()
        for r = 1, b.rows do
            for c = 1, b.cols do
                if plan[r][c] then b:_toggle(r, c) end
            end
        end
    end

    it("every variant builds the board it names", function()
        for _, v in ipairs(Board.VARIANTS) do
            local b = Board:new{ n = 7, variant = v.id }
            assert.are.equal(v.id, b:variantId())
            assert.are.equal(v.grid, b.grid)
            assert.are.equal(v.wrap, b.wrap)
        end
        assert.are.equal("", Board:new{ n = 5 }:variantKey())
    end)

    it("a hex press toggles the cell and its six neighbours", function()
        local b = Board:new{ n = 7, variant = "hex" }
        b:_toggle(4, 4)
        assert.are.equal(7, b:countLit())
        local w = Board:new{ n = 6, variant = "square_wrap" }
        w:_toggle(1, 1)
        assert.are.equal(5, w:countLit())
        assert.is_true(w.lights[6][1] and w.lights[1][6])
    end)

    it("size n is a hexagon of side n - 2", function()
        for _, n in ipairs(Board.SIZES) do
            local b = Board:new{ n = n, variant = "hexagon" }
            local R = n - 3
            assert.are.equal(2 * R + 1, b.rows)
            assert.are.equal(3 * R * (R + 1) + 1, b.topo:count())
        end
    end)

    it("a hex board with connected edges gets an even number of rows", function()
        local b = Board:new{ n = 5, variant = "hex_wrap" }
        assert.are.equal(6, b.rows)
        assert.are.equal(5, b.cols)
        b:generate("hard")
        pressPlan(b)
        assert.is_true(b:isSolved())
    end)

    it("the optimal plan switches every light off, on every variant and size", function()
        for _, v in ipairs(Board.VARIANTS) do
            for _, n in ipairs(Board.SIZES) do
                for _, d in ipairs({ "easy", "medium", "hard" }) do
                    local b = newBoard(n, v.id, d, n)
                    assert.is_false(b:isSolved(), v.id .. " " .. n .. " " .. d)
                    local _, w = b:getPlan()
                    assert.are.equal(b.par, w)
                    assert.is_true(b.par >= 2)
                    pressPlan(b)
                    assert.is_true(b:isSolved(), v.id .. " " .. n .. " " .. d .. " not solved by its plan")
                end
            end
        end
    end)

    it("holes stay dark and cannot be pressed", function()
        for _, id in ipairs({ "cross", "ring", "diamond", "hexagon" }) do
            local b = newBoard(7, id, "hard", 3)
            local holes = 0
            for r = 1, b.rows do
                for c = 1, b.cols do
                    if not b:hasCell(r, c) then
                        holes = holes + 1
                        assert.is_false(b.lights[r][c])
                        assert.is_false(b:press(r, c))
                    end
                end
            end
            assert.is_true(holes > 0, id)
        end
    end)

    it("hints solve a variant board in the optimal count", function()
        for _, id in ipairs({ "hex", "square_wrap", "ring" }) do
            local b = newBoard(6, id, "hard", 11)
            local guard = 0
            while not b:isSolved() and guard < 100 do
                assert.is_true(b:applyHint(b:findHint()))
                guard = guard + 1
            end
            assert.is_true(b:isSolved())
            assert.are.equal(b.par, b.moves)
        end
    end)

    it("levels are ordered on average for every variant", function()
        for _, v in ipairs(Board.VARIANTS) do
            local avg = {}
            for _, d in ipairs({ "easy", "medium", "hard" }) do
                local sum = 0
                for seed = 1, 8 do sum = sum + newBoard(7, v.id, d, seed).par end
                avg[d] = sum / 8
            end
            assert.is_true(avg.easy < avg.medium and avg.medium < avg.hard,
                ("%s: %.1f / %.1f / %.1f"):format(v.id, avg.easy, avg.medium, avg.hard))
        end
    end)

    it("saves and loads the variant; a save from before the variants is classic", function()
        local b = newBoard(7, "hexagon", "medium", 2)
        b:press(4, 4)
        local b2 = Board:new()
        assert.is_true(b2:load(b:serialize()))
        assert.are.equal("hexagon", b2:variantId())
        assert.are.same(b.lights, b2.lights)
        assert.are.equal(b.par, b2.par)
        assert.is_true(b2:undo())

        local old = newBoard(5, nil, "easy", 1):serialize()
        old.grid, old.shape, old.wrap = nil, nil, nil
        local b3 = Board:new{ n = 9, variant = "hex" }
        assert.is_true(b3:load(old))
        assert.are.equal("square", b3:variantId())
        assert.are.equal(5, b3.n)
    end)

    it("the same seed builds the same variant board", function()
        local a = newBoard(8, "hex_wrap", "hard", 77)
        local b = newBoard(8, "hex_wrap", "hard", 77)
        assert.are.same(a:_flat(), b:_flat())
    end)
end)
