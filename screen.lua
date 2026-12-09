local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local function lrequire(name)
    local key = _dir .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. name .. ".lua"))()
    end
    return package.loaded[key]
end

local FrameContainer  = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local Size            = require("ui/size")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local _               = require("i18n")
local T               = require("ffi/util").template

local ScreenBase           = require("screen_base")
local MenuHelper           = require("menu_helper")
local LightsOutBoard       = lrequire("board")
local LightsOutBoardWidget = lrequire("board_widget")

local GAME_RULES_EN = _([[
Lights Out — Rules

Switch every light off.

Tapping a cell switches it and its four neighbours (above, below, left and right): lit cells go dark, dark cells light up. Lit cells are black.

Other boards (menu, Board): on hexagons a cell has six neighbours. With connected edges (dashed frame), the board wraps round: a cell on an edge also touches the cell facing it on the opposite edge. Cross, ring, diamond and hexagon boards leave some cells out; the hexagon's side is the size minus 2.

Three states (menu, Lights): each press moves a light one step along off → dim (grey) → lit (black) → off. Pressing a cell three times does nothing; a cell of the solution may need two presses (two rings).

Every puzzle can be solved. The status line shows the optimal number of presses for this board; with on and off lights, pressing a cell twice does nothing, and the order of presses never matters.

Hint shows a cell to press next on an optimal path. Show solution marks every cell of that path with a ring.
]])

local GAME_RULES_FR = [[
Lights Out — Règles

Éteignez toutes les lumières.

Toucher une case l'inverse, ainsi que ses quatre voisines (au-dessus, en dessous, à gauche et à droite) : les cases allumées s'éteignent, les cases éteintes s'allument. Les cases allumées sont noires.

Autres plateaux (menu, Plateau) : sur les hexagones, une case a six voisines. Avec les bords reliés (cadre en pointillés), le plateau fait le tour : une case du bord touche aussi celle qui lui fait face sur le bord opposé. Les plateaux en croix, anneau, losange et hexagone laissent des cases de côté ; le côté de l'hexagone vaut la taille moins 2.

Trois états (menu, Lumières) : chaque appui fait avancer une lumière d'un cran : éteinte → faible (grise) → allumée (noire) → éteinte. Appuyer trois fois sur une case ne change rien ; une case de la solution peut demander deux appuis (deux cercles).

Chaque puzzle a une solution. La ligne d'état indique le nombre optimal d'appuis pour cette grille ; avec des lumières allumées ou éteintes, appuyer deux fois sur une case ne change rien, et l'ordre des appuis n'a pas d'importance.

Astuce indique une case à toucher sur un chemin optimal. Voir la solution marque d'un cercle chaque case de ce chemin.
]]

local LightsOutScreen = ScreenBase:extend{}

-- Menu labels of the board variants (LightsOutBoard.VARIANTS ids).
local VARIANT_LABELS = {
    square      = _("Square"),
    square_wrap = _("Square, connected edges"),
    cross       = _("Cross"),
    ring        = _("Ring"),
    diamond     = _("Diamond"),
    hex         = _("Hexagons"),
    hex_wrap    = _("Hexagons, connected edges"),
    hexagon     = _("Hexagon"),
}

-- A hint here is a press, not a value to fill in.
function LightsOutScreen:describeHintStep(step, level)
    if level == 1 then
        return T(_("Press R%1C%2 next. Tap Hint again to press it."), step.r, step.c)
    end
    return T(_("Pressed R%1C%2."), step.r, step.c)
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------

function LightsOutScreen:init()
    local state = self.plugin:loadState()
    self.board  = self:newBoard()
    if not self.board:load(state) then
        self.board:generate(self.plugin:getSetting("difficulty", "easy"))
    end
    ScreenBase.init(self)
end

-- Every board the menu offers, for the Daily Challenge's board of the day.
local VARIANT_IDS = {}
for _, v in ipairs(LightsOutBoard.VARIANTS) do VARIANT_IDS[#VARIANT_IDS + 1] = v.id end

-- An empty board of the size and variant chosen in the menu; in the Daily
-- Challenge, the day's board (the same for everyone; see dailyPick).
function LightsOutScreen:newBoard()
    return LightsOutBoard:new{
        n       = self.plugin:getSetting("grid_n", LightsOutBoard.DEFAULT_N),
        variant = self:dailyPick(VARIANT_IDS) or self.plugin:getSetting("variant", "square"),
        states  = self.plugin:getSetting("states", 2),
    }
end

function LightsOutScreen:serializeState()
    return self.board:serialize()
end

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------

function LightsOutScreen:buildLayout()
    local is_landscape = self:isLandscape()

    local title_bar = self:buildTitleBar(_("Lights Out"), function()
        return {
            { text = _("New game"),              callback = function() self:onNewGame() end },
            self:makeDailyButtonConfig(),
            { text = self:getSizeButtonText(),   callback = function() self:openSizeMenu() end },
            { text = self:getVariantButtonText(), callback = function() self:openVariantMenu() end },
            { text = self:getStatesButtonText(), callback = function() self:openStatesMenu() end },
            { text = self:getDiffButtonText(),   callback = function() self:openDifficultyMenu() end },
            { text = self:getRevealButtonText(), callback = function() self:toggleSolution() end },
            { text = _("Restart"),               callback = function() self:onRestart() end },
            self:makeRulesButtonConfig(GAME_RULES_EN, GAME_RULES_FR),
        }
    end)

    self.status_text:setMaxWidth(self:getControlsWidth())
    local action_bar = self:buildActionBar({
        { text = _("Hint"), callback = function() self:onHint() end },
        { id = "undo_button", text = _("Undo"), callback = function() self:onUndo() end },
    })
    self.undo_button = action_bar:getButtonById("undo_button")
    self:updateUndoButton()
    local controls = VerticalGroup:new{
        align = "center",
        self.status_text,
        VerticalSpan:new{ width = Size.span.vertical_large },
        action_bar,
    }

    local frame_pad   = Size.padding.large
    local frame_extra = 2 * (frame_pad + Size.border.window)
    local budget_w, budget_h = self:getBoardBudget(title_bar, controls)
    self.board_widget = LightsOutBoardWidget.forBoard(self.board, {
        max_w        = budget_w - frame_extra,
        max_h        = budget_h - frame_extra,
        onCellAction = function(r, c) self:onCellAction(r, c) end,
    })
    local board_frame = FrameContainer:new{
        padding = frame_pad,
        margin  = 0,
        self.board_widget,
    }

    if is_landscape then
        self:buildLandscapeLayout(title_bar, HorizontalGroup:new{
            align = "center",
            board_frame,
            HorizontalSpan:new{ width = self:getGutter() },
            controls,
        })
    else
        self:buildPortraitLayout(title_bar, board_frame,
            VerticalGroup:new{ align = "center", controls, VerticalSpan:new{ width = self:getGutter() } })
    end
    self:updateStatus()
end

-- ---------------------------------------------------------------------------
-- Cell interaction
-- ---------------------------------------------------------------------------

function LightsOutScreen:onCellAction(r, c)
    if not self.board:press(r, c) then return end
    self.hint_cell = nil
    self.board_widget:refresh()
    self.plugin:saveState(self.board:serialize())
    self:updateUndoButton()
    if self.board:isSolved() then self:recordWin() end
    self:updateStatus()
end

-- Records (game-common's puzzle_stats.lua): nil until the player solves the
-- puzzle; the time comes from the board's timer, and a hint or the solution
-- shown keeps it out of the records. A board other than the classic one is
-- recorded under its name (an English msgid), not its size.
local VARIANT_MSGID = {
    square_wrap = "Square, connected edges", cross = "Cross", ring = "Ring",
    diamond = "Diamond", hex = "Hexagons", hex_wrap = "Hexagons, connected edges",
    hexagon = "Hexagon",
}

function LightsOutScreen:solveRecord()
    local board = self.board
    if not board:isSolved() then return nil end
    local size = VARIANT_MSGID[board:variantId()] or T("%1×%1", board.n)
    if board.states == 3 and size == T("%1×%1", board.n) then size = "Three states" end
    return { size = size, level = board.difficulty }
end

function LightsOutScreen:isRoundOver()
    return self.board:isSolved()
end

-- Fewest moves per size, only for rounds played without hints.
function LightsOutScreen:bestKey()
    local v = self.board:variantKey()
    return "best_moves_" .. self.board.n .. "_" .. self.board.difficulty .. (v ~= "" and "_" .. v or "")
end

function LightsOutScreen:recordWin()
    if self.board:getHintsUsed() > 0 then return end
    local best = self.plugin:getSetting(self:bestKey())
    if not best or self.board.moves < best then
        self.plugin:saveSetting(self:bestKey(), self.board.moves)
    end
end

-- ---------------------------------------------------------------------------
-- Game actions
-- ---------------------------------------------------------------------------

function LightsOutScreen:onNewGame()
    local diff = self.plugin:getSetting("difficulty", "easy")
    self.board = self:newBoard()
    self.board:generate(diff)
    self.hint_cell = nil
    self.plugin:saveState(self.board:serialize())
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function LightsOutScreen:onRestart()
    self.board:restart()
    self.hint_cell = nil
    self.plugin:saveState(self.board:serialize())
    self.board_widget:refresh()
    self:updateUndoButton()
    self:updateStatus()
end

function LightsOutScreen:onUndo()
    if not self.board:undo() then
        self:updateStatus(_("Nothing to undo."))
        return
    end
    self.hint_cell = nil
    self.plugin:saveState(self.board:serialize())
    self.board_widget:refresh()
    self:updateUndoButton()
    self:updateStatus(_("Last move undone."))
end

function LightsOutScreen:onHint()
    ScreenBase.onHint(self)
    self:updateUndoButton()
end

-- The rings follow the board as it changes, so play stays enabled while
-- they are shown.
function LightsOutScreen:toggleSolution()
    self.board:toggleSolution()
    self.hint_cell = nil
    self.board_widget:refresh()
    self:updateStatus()
end

-- ---------------------------------------------------------------------------
-- Menus
-- ---------------------------------------------------------------------------

function LightsOutScreen:openSizeMenu()
    local sizes = {}
    for _, n in ipairs(LightsOutBoard.SIZES) do
        sizes[#sizes + 1] = { id = n, text = n .. "\xC3\x97" .. n }
    end
    MenuHelper.openSizeMenu{
        title     = _("Select size"),
        sizes     = sizes,
        current   = self.board.n,
        parent    = self,
        on_select = function(n)
            self.plugin:saveSetting("grid_n", n)
            self:onNewGame()
        end,
    }
end

function LightsOutScreen:openVariantMenu()
    local items = {}
    for _, v in ipairs(LightsOutBoard.VARIANTS) do
        items[#items + 1] = { id = v.id, text = VARIANT_LABELS[v.id] }
    end
    MenuHelper.openPickerMenu{
        title      = _("Board"),
        items      = items,
        current_id = self.board:variantId(),
        parent     = self,
        on_select  = function(id)
            self.plugin:saveSetting("variant", id)
            self:onNewGame()
        end,
    }
end

function LightsOutScreen:openStatesMenu()
    MenuHelper.openPickerMenu{
        title      = _("Lights"),
        items      = {
            { id = 2, text = _("On and off") },
            { id = 3, text = _("Three states: off, dim, lit") },
        },
        current_id = self.board.states,
        parent     = self,
        on_select  = function(id)
            self.plugin:saveSetting("states", id)
            self:onNewGame()
        end,
    }
end

function LightsOutScreen:openDifficultyMenu()
    MenuHelper.openDifficultyMenu{
        current   = self.plugin:getSetting("difficulty", "easy"),
        parent    = self,
        on_select = function(id)
            self.plugin:saveSetting("difficulty", id)
            self:onNewGame()
        end,
    }
end

-- ---------------------------------------------------------------------------
-- Status / button text
-- ---------------------------------------------------------------------------

function LightsOutScreen:getSizeButtonText()
    return T(_("Size: %1"), T("%1×%1", self.board.n))
end

function LightsOutScreen:getVariantButtonText()
    return T(_("Board: %1"), VARIANT_LABELS[self.board:variantId()])
end

function LightsOutScreen:getStatesButtonText()
    return self.board.states == 3 and _("Lights: three states") or _("Lights: on and off")
end

-- Short name of a non-classic board for the status line, or nil.
function LightsOutScreen:getVariantStatus()
    local id = self.board:variantId()
    local name = id ~= "square" and VARIANT_LABELS[id] or nil
    if self.board.states == 3 then
        return name and T(_("%1, three states"), name) or _("Three states")
    end
    return name
end

function LightsOutScreen:getDiffLabel()
    local diff = self.board.difficulty
    return MenuHelper.DIFFICULTY_LABELS[diff] or diff
end

function LightsOutScreen:getDiffButtonText()
    return T(_("Difficulty: %1"), self:getDiffLabel())
end

function LightsOutScreen:getRevealButtonText()
    return self.board:isShowingSolution() and _("Hide solution") or _("Show solution")
end

function LightsOutScreen:updateStatus(msg)
    local status
    local board = self.board
    if msg then
        status = msg
    elseif board:isSolved() then
        local best = self.plugin:getSetting(self:bestKey())
        status = self:joinStatus(
            T(_("All lights out in %1 moves!"), board.moves),
            T(_("Optimal: %1"), board.par),
            best and T(_("Best: %1"), best))
    else
        -- While the rings are shown, how many are left says more than the
        -- difficulty does, and the line has to stay on one row.
        local _plan, left = board:getPlan()
        status = self:joinStatus(
            T("%1×%1", board.n),
            not board:isShowingSolution() and (self:getVariantStatus() or self:getDiffLabel()) or nil,
            T(_("Moves: %1"), board.moves),
            T(_("Optimal: %1"), board.par),
            board:isShowingSolution() and T(_("Presses left: %1"), left) or nil)
    end
    ScreenBase.updateStatus(self, status)
    self:refreshActionBar()
end

function LightsOutScreen:updateUndoButton()
    if not self.undo_button then return end
    self.undo_button:enableDisable(self.board:canUndo())
end

return LightsOutScreen
