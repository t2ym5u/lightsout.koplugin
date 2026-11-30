local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

package.preload["gettext"] = function()
    return setmetatable({}, { __call = function(_, s) return s end })
end
package.path = DIR .. "common/?.lua;" .. DIR .. "?.lua;" .. package.path

-- Three-state lights (off -> dim -> lit -> off), on every board variant:
-- the mod-3 plan really switches everything off and is the shortest,
-- undo takes a press back, levels are ordered, saves keep the mode, and
-- two-state boards are dealt exactly as before.
describe("Lights Out, three states", function()
    local Board, GF2

    setup(function()
        Board = dofile(DIR .. "board.lua")
        GF2 = dofile(DIR .. "gf2.lua")
    end)

    local function newBoard(n, variant, diff, seed, states)
        math.randomseed(seed or 42)
        local b = Board:new{ n = n, variant = variant, states = states or 3 }
        b:generate(diff or "easy")
        return b
    end

    local function pressPlan(b)
        local plan = b:getPlan()
        for r = 1, b.rows do
            for c = 1, b.cols do
                for _ = 1, plan[r][c] or 0 do b:_toggle(r, c) end
            end
        end
    end

    it("a press steps the cell and its neighbours along off, dim, lit", function()
        local b = Board:new{ n = 5, states = 3 }
        b:_toggle(3, 3)
        assert.are.equal(1, b.lights[3][3])
        assert.are.equal(1, b.lights[2][3])
        b:_toggle(3, 3)
        assert.are.equal(2, b.lights[3][3])
        b:_toggle(3, 3)
        assert.is_false(b.lights[3][3])
        assert.is_true(b:isSolved())
    end)

    it("the plan switches every variant off, at every size and level", function()
        for _, v in ipairs(Board.VARIANTS) do
            for _, n in ipairs(Board.SIZES) do
                for _, d in ipairs({ "easy", "hard" }) do
                    local b = newBoard(n, v.id, d, n * 7)
                    assert.is_true(b.par >= 2, v.id .. " " .. n)
                    local _, w = b:getPlan()
                    assert.are.equal(b.par, w)
                    pressPlan(b)
                    assert.is_true(b:isSolved(), v.id .. " " .. n .. " " .. d)
                end
            end
        end
    end)

    it("the plan is the shortest (checked by brute force on a small board)", function()
        -- A 1x5 strip, small enough to try all 3^5 press counts.
        local G = { key = "strip5", N = 5, adj = { { 2 }, { 1, 3 }, { 2, 4 }, { 3, 5 }, { 4 } } }
        for seed = 1, 20 do
            math.randomseed(seed)
            local b = {}
            for i = 1, 5 do b[i] = math.random(3) - 1 end
            local best
            for code = 0, 3 ^ 5 - 1 do
                local x, m, w = {}, code, 0
                for i = 1, 5 do x[i] = m % 3; m = math.floor(m / 3); w = w + x[i] end
                local ok = true
                for i = 1, 5 do
                    local s = b[i] + x[i]
                    for _, j in ipairs(G.adj[i]) do s = s + x[j] end
                    if s % 3 ~= 0 then ok = false end
                end
                if ok and (not best or w < best) then best = w end
            end
            local _, w = GF2.solveGraph3(G, b)
            assert.are.equal(best, w, "seed " .. seed)
        end
    end)

    it("undo takes a press back", function()
        local b = newBoard(6, "hex", "medium", 3)
        local before = b:_flat()
        b:press(2, 2)
        assert.are_not.same(before, b:_flat())
        assert.is_true(b:undo())
        assert.are.same(before, b:_flat())
    end)

    it("orders its levels by optimal presses", function()
        for _, v in ipairs({ "square", "hex", "ring" }) do
            local avg = {}
            for _, d in ipairs({ "easy", "medium", "hard" }) do
                local s = 0
                for seed = 1, 8 do s = s + newBoard(7, v, d, seed).par end
                avg[d] = s / 8
            end
            assert.is_true(avg.easy < avg.medium and avg.medium < avg.hard,
                ("%s: %.1f / %.1f / %.1f"):format(v, avg.easy, avg.medium, avg.hard))
        end
    end)

    it("saves the mode; best scores are kept apart; old saves are two-state", function()
        local b = newBoard(5, "square", "easy", 4)
        b:press(1, 1)
        local b2 = Board:new()
        assert.is_true(b2:load(b:serialize()))
        assert.are.equal(3, b2.states)
        assert.are.same(b.lights, b2.lights)
        assert.are.equal("square_3", b2:variantKey())
        local old = newBoard(5, "square", "easy", 4, 2):serialize()
        assert.is_nil(old.states)
        local b3 = Board:new{ states = 3 }
        assert.is_true(b3:load(old))
        assert.are.equal(2, b3.states)
        assert.are.equal("", b3:variantKey())
    end)
end)
