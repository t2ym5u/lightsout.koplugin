local Blitbuffer    = require("ffi/blitbuffer")
local common        = require("grid_widget_base")
local HexGrid       = require("hex_grid")
local HexWidgetBase = require("hex_widget_base")

local GridWidgetBase = common.GridWidgetBase
local drawLine       = common.drawLine

local C_BG     = Blitbuffer.COLOR_WHITE
local C_ON     = Blitbuffer.COLOR_BLACK
local C_OFF    = Blitbuffer.COLOR_GRAY_E
local C_EDGE   = Blitbuffer.COLOR_GRAY_9
local C_INK    = Blitbuffer.COLOR_BLACK
-- Three-state boards: a dim light (lights[r][c] == 1) is mid grey.
local C_DIM    = Blitbuffer.COLOR_GRAY_6

-- Fill of a lit cell: black, or grey when dim.
local function litColor(lit)
    return lit == 1 and C_DIM or C_ON
end

-- ---------------------------------------------------------------------------
-- LightsOutBoardWidget — one square button per cell.
--
-- A lit cell is solid black, a dark one pale grey with a grey edge: the
-- strongest contrast e-ink has, so the board reads at a glance. "Show
-- solution" puts a ring on each cell of the optimal plan (white on a lit
-- cell, black on a dark one); the hint target gets a heavy frame. The holes
-- of a shaped board stay blank. With connected edges, a dashed frame round
-- the board says that its edges join.
--
-- LightsOutBoardWidget.forBoard(board, opts) returns this widget or the
-- hexagonal one below, whichever the board's grid needs.
-- ---------------------------------------------------------------------------

local LightsOutBoardWidget = GridWidgetBase:extend{
    board = nil,
}

function LightsOutBoardWidget:init()
    self.cols = self.board and self.board.cols or 5
    self.rows = self.board and self.board.rows or self.cols
    GridWidgetBase.init(self)
end

function LightsOutBoardWidget:onCellTap(row, col)
    if self.onCellAction then self.onCellAction(row, col) end
end

local function frame(bb, x, y, w, h, t, color)
    drawLine(bb, x, y, w, t, color)
    drawLine(bb, x, y + h - t, w, t, color)
    drawLine(bb, x, y, t, h, color)
    drawLine(bb, x + w - t, y, t, h, color)
end

-- Dashes along the four sides of a rectangle, `t` thick.
local function dashedFrame(bb, x, y, w, h, t, dash, color)
    for k = 0, w - 1, 2 * dash do
        local len = math.min(dash, w - k)
        drawLine(bb, x + k, y, len, t, color)
        drawLine(bb, x + k, y + h - t, len, t, color)
    end
    for k = 0, h - 1, 2 * dash do
        local len = math.min(dash, h - k)
        drawLine(bb, x, y + k, t, len, color)
        drawLine(bb, x + w - t, y + k, t, len, color)
    end
end

function LightsOutBoardWidget:paintTo(bb, x, y)
    local rect = self.paint_rect
    rect.x, rect.y = x, y
    local board = self.board
    local cell  = self.cell_w
    local gap   = math.max(3, math.floor(cell * 0.07))
    local plan  = board:isShowingSolution() and board:getPlan() or nil
    -- Outline of the unlit cells and of a wrapped board (Display setting:
    -- thick grid lines).
    local edge  = self:lineWidth(math.max(1, math.floor(gap / 2)))

    bb:paintRect(x, y, rect.w, rect.h, C_BG)
    if board.wrap then
        dashedFrame(bb, x, y, rect.w, rect.h, edge,
            math.max(4, math.floor(cell / 6)), C_INK)
    end

    for r = 1, board.rows do
        for c = 1, board.cols do
            if board:hasCell(r, c) then
                local x0 = x + math.floor((c - 1) * cell) + gap
                local y0 = y + math.floor((r - 1) * cell) + gap
                local s  = math.floor(c * cell) - math.floor((c - 1) * cell) - 2 * gap
                local lit = board.lights[r][c]
                if lit then
                    bb:paintRect(x0, y0, s, s, litColor(lit))
                else
                    bb:paintRect(x0, y0, s, s, C_OFF)
                    frame(bb, x0, y0, s, s, edge, C_EDGE)
                end
                if plan and plan[r][c] then
                    local rad = math.floor(s * 0.22)
                    local cx, cy = x0 + math.floor(s / 2), y0 + math.floor(s / 2)
                    local ring = lit and C_BG or C_INK
                    local t = math.max(3, math.floor(rad / 3))
                    bb:paintCircle(cx, cy, rad, ring, t)
                    -- Pressed twice (three states): a second ring inside.
                    if plan[r][c] == 2 then
                        bb:paintCircle(cx, cy, math.max(2, rad - 2 * t), ring, t)
                    end
                end
            end
        end
    end

    local sel = board.selected
    if sel then
        local x0 = x + math.floor((sel.c - 1) * cell)
        local y0 = y + math.floor((sel.r - 1) * cell)
        local s  = math.floor(sel.c * cell) - math.floor((sel.c - 1) * cell)
        -- Black frame in the gap around the cell, plus a second frame inside
        -- it in the contrasting colour: on a lit (black) cell the outer one
        -- alone would just look like a bigger black square.
        frame(bb, x0, y0, s, s, gap, C_INK)
        local inset = 2 * gap
        local inner = board.lights[sel.r][sel.c] and C_BG or C_INK
        frame(bb, x0 + inset, y0 + inset, s - 2 * inset, s - 2 * inset, gap, inner)
    end
end

-- ---------------------------------------------------------------------------
-- LightsOutHexWidget — the same look on a board of hexagons: each light is
-- a hexagon a little smaller than its cell, so the gaps between them show.
-- With connected edges, the outline of the board's bounding box is dashed.
-- ---------------------------------------------------------------------------

local LightsOutHexWidget = HexWidgetBase:extend{
    board = nil,
}

function LightsOutHexWidget:init()
    local board = self.board
    self.rows, self.cols = board.rows, board.cols
    self.has = function(r, c) return board:hasCell(r, c) end
    HexWidgetBase.init(self)
end

function LightsOutHexWidget:paintTo(bb, x, y)
    self:beginPaint(bb, x, y, C_BG)
    local board, L = self.board, self.layout
    local s   = L.s
    local gap = math.max(2, math.floor(s * 0.09))
    local inner = s - gap
    local edge  = self:lineWidth(math.max(1, math.floor(gap / 2)))  -- Display setting
    local plan  = board:isShowingSolution() and board:getPlan() or nil

    if board.wrap then
        dashedFrame(bb, x, y, self.dimen.w, self.dimen.h, edge, math.max(4, math.floor(s / 3)), C_INK)
    end

    for r = 1, board.rows do
        for c = 1, board.cols do
            if board:hasCell(r, c) then
                local cx, cy = self:cellCenter(r, c)
                cx, cy = x + cx, y + cy
                local lit = board.lights[r][c]
                if lit then
                    HexGrid.fillPolygon(bb, HexGrid.points(cx, cy, inner), litColor(lit))
                else
                    HexGrid.fillPolygon(bb, HexGrid.points(cx, cy, inner), C_EDGE)
                    HexGrid.fillPolygon(bb, HexGrid.points(cx, cy, inner - edge / 0.866), C_OFF)
                end
                if plan and plan[r][c] then
                    local rad = math.floor(inner * 0.36)
                    local t = math.max(3, math.floor(rad / 3))
                    local px, py = math.floor(cx + 0.5), math.floor(cy + 0.5)
                    bb:paintCircle(px, py, rad, lit and C_BG or C_INK, t)
                    if plan[r][c] == 2 then
                        bb:paintCircle(px, py, math.max(2, rad - 2 * t), lit and C_BG or C_INK, t)
                    end
                end
            end
        end
    end

    local sel = board.selected
    if sel then
        local cx, cy = self:cellCenter(sel.r, sel.c)
        cx, cy = x + cx, y + cy
        -- A black ring in the gap round the cell, and a contrasting one
        -- inside it.
        local outer = HexGrid.points(cx, cy, s + gap * 0.4)
        local ring_in = HexGrid.points(cx, cy, s - gap * 1.2)
        local pts = {}
        for k = 1, #outer do pts[k] = outer[k] end
        pts[#pts + 1] = outer[1]; pts[#pts + 1] = outer[2]
        for k = #ring_in - 1, 1, -2 do
            pts[#pts + 1] = ring_in[k]; pts[#pts + 1] = ring_in[k + 1]
        end
        pts[#pts + 1] = ring_in[#ring_in - 1]; pts[#pts + 1] = ring_in[#ring_in]
        HexGrid.fillPolygon(bb, pts, C_INK)
        local in_color = board.lights[sel.r][sel.c] and C_BG or C_INK
        local a = HexGrid.points(cx, cy, s - gap * 2.2)
        local b = HexGrid.points(cx, cy, s - gap * 3.2)
        local p2 = {}
        for k = 1, #a do p2[k] = a[k] end
        p2[#p2 + 1] = a[1]; p2[#p2 + 1] = a[2]
        for k = #b - 1, 1, -2 do
            p2[#p2 + 1] = b[k]; p2[#p2 + 1] = b[k + 1]
        end
        p2[#p2 + 1] = b[#b - 1]; p2[#p2 + 1] = b[#b]
        HexGrid.fillPolygon(bb, p2, in_color)
    end
end

function LightsOutBoardWidget.forBoard(board, opts)
    opts.board = board
    if board.grid == "hex" then
        opts.max_width, opts.max_height = opts.max_w, opts.max_h
        return LightsOutHexWidget:new(opts)
    end
    opts.max_size = math.min(opts.max_w, opts.max_h)
    return LightsOutBoardWidget:new(opts)
end

return LightsOutBoardWidget
