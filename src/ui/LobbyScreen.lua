import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import "CoreLibs/keyboard"

import 'ui/ChoiceDialog'

-- LobbyScreen: the online lobby, drawn over the whole screen.
--
--   My Games    games you're playing (yours to move first), waiting or just finished
--   Open Games  games other people started that anyone can join
--
-- Both lists start with "New game" and "Join with a code". Left and right
-- switch lists, up/down (or the crank) pick a row, A opens it, B leaves the
-- lobby. The first visit asks for a name other players will see.

local gfx <const> = playdate.graphics
local keyboard <const> = playdate.keyboard

local LOBBY_Z <const> = 900
local HEADER_H <const> = 28
local TABS_Y <const> = 32
local LIST_Y <const> = 58
local ROW_H <const> = 26
local VISIBLE_ROWS <const> = 6
local FOOTER_Y <const> = 218

local NAME_PATTERN <const> = "^[%w_]+$"

---@class LobbyRow
---@field kind "register"|"new"|"code"|"game"|"open"|"none"
---@field text string
---@field detail string?
---@field id string? the game, for "game" and "open"
---@field yourTurn boolean? draw a dot: the game is waiting on you

---@class LobbyCallbacks
---@field openGame fun(id: string)
---@field close fun()

---@class LobbyScreen
---@field online OnlineGames
---@field callbacks LobbyCallbacks
---@field tab integer 1 = my games, 2 = open games
---@field selected integer[] per tab
---@field scroll integer[] per tab: rows scrolled off the top
---@field message string? shown in the footer
---@field busy string? an action in progress ("Joining..."); A does nothing meanwhile
---@field showing boolean
---@field lastChoiceDialog ChoiceDialog? (tests)
---@field titleFont _Font
---@field font _Font
---@field smallFont _Font
---@field inputHandler table

class('LobbyScreen').extends(gfx.sprite)

---@param online OnlineGames
---@param callbacks LobbyCallbacks
function LobbyScreen:init(online, callbacks)
    LobbyScreen.super.init(self)
    self.online = online
    self.callbacks = callbacks
    self.tab = 1
    self.selected = { 1, 1 }
    self.scroll = { 0, 0 }
    self.message = nil
    self.busy = nil
    self.showing = false
    self.titleFont = gfx.font.new("fonts/Roobert-11-Bold")
    self.font = gfx.font.new("fonts/Roobert-11-Medium")
    self.smallFont = gfx.font.new("fonts/Roobert-10-Bold")
    self:setCenter(0, 0)
    self:moveTo(0, 0)
    self:setSize(400, 240)
    self:setZIndex(LOBBY_Z)

    self.inputHandler = {
        upButtonDown = function() self:moveSelection(-1) end,
        downButtonDown = function() self:moveSelection(1) end,
        leftButtonDown = function() self:switchTab(1) end,
        rightButtonDown = function() self:switchTab(2) end,
        AButtonDown = function() self:activate() end,
        BButtonDown = function() self.callbacks.close() end,
        cranked = function()
            local ticks = playdate.getCrankTicks(6)
            if ticks ~= 0 then self:moveSelection(ticks) end
        end,
    }
end

function LobbyScreen:show()
    if self.showing then return end
    self.showing = true
    self.message = nil
    self:add()
    -- masks the board's handlers underneath
    playdate.inputHandlers.push(self.inputHandler, true)
    self.online:setMode("lobby")
    self:refresh()
end

function LobbyScreen:hide()
    if not self.showing then return end
    self.showing = false
    self:remove()
    playdate.inputHandlers.pop()
end

---@return boolean
function LobbyScreen:isShowing()
    return self.showing
end

-- the lists changed: redraw
function LobbyScreen:refresh()
    if not self.showing then return end
    self:clampSelection()
    self:markDirty()
end

---@param text string?
function LobbyScreen:setMessage(text)
    self.message = text
    self:markDirty()
end

---@param text string?
function LobbyScreen:setBusy(text)
    self.busy = text
    self:markDirty()
end

-- ---------- rows

---@param g GameView
---@return LobbyRow
local function myGameRow(g)
    if g.status == "waiting" then
        if g.visibility == "private" then
            return { kind = "game", id = g.id, text = "Private game", detail = "code " .. (g.code or "") }
        end
        return { kind = "game", id = g.id, text = "Open game", detail = "waiting" }
    end
    local detail
    if g.status == "finished" then
        detail = g.result == "draw" and "Draw" or (g.result == g.myColor and "You won" or "You lost")
    else
        detail = g.yourTurn and "Your turn" or "Their turn"
    end
    return { kind = "game", id = g.id, text = "vs " .. (g.opponent or "?"), detail = detail, yourTurn = g.yourTurn }
end

---@return LobbyRow[]
function LobbyScreen:rows()
    if not self.online:isRegistered() then
        return { { kind = "register", text = "Choose your name", detail = "to play online" } }
    end
    local rows = {
        { kind = "new", text = "New game" },
        { kind = "code", text = "Join with a code" },
    }
    if self.tab == 1 then
        for _, g in ipairs(self.online.inbox) do
            rows[#rows + 1] = myGameRow(g)
        end
        if #self.online.inbox == 0 then
            rows[#rows + 1] = { kind = "none", text = "No games yet" }
        end
    else
        for _, g in ipairs(self.online.lobbyGames) do
            rows[#rows + 1] = { kind = "open", id = g.id, text = g.creator, detail = "you play " .. g.yourColor }
        end
        if #self.online.lobbyGames == 0 then
            rows[#rows + 1] = { kind = "none", text = "No open games right now" }
        end
    end
    return rows
end

function LobbyScreen:clampSelection()
    local n = #self:rows()
    local t = self.tab
    self.selected[t] = math.max(1, math.min(self.selected[t], n))
    if self.selected[t] <= self.scroll[t] then
        self.scroll[t] = self.selected[t] - 1
    elseif self.selected[t] > self.scroll[t] + VISIBLE_ROWS then
        self.scroll[t] = self.selected[t] - VISIBLE_ROWS
    end
end

---@param delta integer
function LobbyScreen:moveSelection(delta)
    self.selected[self.tab] += delta
    self:clampSelection()
    self:markDirty()
end

---@param tab integer
function LobbyScreen:switchTab(tab)
    if self.tab == tab then return end
    self.tab = tab
    self:clampSelection()
    self:markDirty()
end

-- ---------- actions

-- A on the selected row
function LobbyScreen:activate()
    if self.busy then return end
    local row = self:rows()[self.selected[self.tab]]
    if row == nil then return end
    if row.kind == "register" then
        self:askName()
    elseif row.kind == "new" then
        self:newGame()
    elseif row.kind == "code" then
        self:askCode()
    elseif row.kind == "game" then
        self.callbacks.openGame(row.id)
    elseif row.kind == "open" then
        self:join(row.id)
    end
end

---@param initial string
---@param maxLength integer
---@param transform (fun(text: string): string)?
---@param onDone fun(text: string)
function LobbyScreen:showKeyboard(initial, maxLength, transform, onDone)
    keyboard.textChangedCallback = function()
        local text = keyboard.text
        if transform then text = transform(text) end
        if #text > maxLength then text = text:sub(1, maxLength) end
        if text ~= keyboard.text then keyboard.text = text end
    end
    keyboard.keyboardWillHideCallback = function(ok)
        keyboard.textChangedCallback = nil
        keyboard.keyboardWillHideCallback = nil
        if ok then onDone(keyboard.text) end
    end
    keyboard.show(initial)
end

function LobbyScreen:askName()
    self:showKeyboard(self.online:playerName() or "", 12, nil, function(name)
        if #name < 3 or not name:match(NAME_PATTERN) then
            self:setMessage("Names are 3-12 letters, numbers or _")
            return
        end
        self:register(name)
    end)
end

---@param name string
function LobbyScreen:register(name)
    self:setBusy("Signing up...")
    self.online:register(name, function(err)
        self:setBusy(nil)
        if err then
            self:setMessage(err.message)
        else
            self:setMessage("Welcome, " .. name .. "!")
            self.online:pollSoon()
        end
        self:refresh()
    end)
end

function LobbyScreen:askCode()
    self:showKeyboard("", 4, string.upper, function(code)
        if #code ~= 4 then
            self:setMessage("Codes are 4 letters")
            return
        end
        self:joinByCode(code)
    end)
end

---@param code string
function LobbyScreen:joinByCode(code)
    self:setBusy("Joining...")
    self.online:joinByCode(code, function(view, err)
        self:setBusy(nil)
        if view then
            self.callbacks.openGame(view.id)
        else
            self:setMessage(err and err.message or "Couldn't join")
        end
    end)
end

---@param id string
function LobbyScreen:join(id)
    self:setBusy("Joining...")
    self.online:joinGame(id, function(view, err)
        self:setBusy(nil)
        if view then
            self.callbacks.openGame(view.id)
        else
            self:setMessage(err and err.message or "Couldn't join")
            self.online:refreshLobby()
        end
    end)
end

function LobbyScreen:newGame()
    ---@param visibility "open"|"private"
    local function pickColor(visibility)
        local function choice(label, color)
            return { label = label, run = function() self:create(color, visibility) end }
        end
        local colors = ChoiceDialog("Play As", {
            choice("White", "white"), choice("Black", "black"), choice("Random", "random"),
        })
        self.lastChoiceDialog = colors
        colors:show()
    end
    local kinds = ChoiceDialog("New Game", {
        { label = "Open", detail = "anyone can join", run = function() pickColor("open") end },
        { label = "Private", detail = "share a code", run = function() pickColor("private") end },
    })
    self.lastChoiceDialog = kinds
    kinds:show()
end

---@param color "white"|"black"|"random"
---@param visibility "open"|"private"
function LobbyScreen:create(color, visibility)
    self:setBusy("Creating...")
    self.online:createGame(color, visibility, function(view, err)
        self:setBusy(nil)
        if view then
            self.callbacks.openGame(view.id)
        else
            self:setMessage(err and err.message or "Couldn't create the game")
        end
    end)
end

-- ---------- drawing

function LobbyScreen:draw()
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        gfx.fillRect(0, 0, 400, 240)

        -- header
        gfx.setColor(gfx.kColorBlack)
        gfx.fillRect(0, 0, 400, HEADER_H)
        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.titleFont)
        gfx.drawText("Online Chess", 10, 6)
        local name = self.online:playerName()
        if name then
            gfx.setFont(self.font)
            gfx.drawTextAligned(name, 390, 6, kTextAlignment.right)
        end
        gfx.setImageDrawMode(gfx.kDrawModeCopy)

        -- tabs
        local inbox = #self.online.inbox
        local tabs = { "My Games" .. (inbox > 0 and (" (" .. inbox .. ")") or ""), "Open Games" }
        gfx.setFont(self.titleFont)
        for i, label in ipairs(tabs) do
            local x = (i - 1) * 200
            gfx.drawTextAligned(label, x + 100, TABS_Y, kTextAlignment.center)
            if i == self.tab then
                gfx.setLineWidth(3)
                gfx.drawLine(x + 40, TABS_Y + 20, x + 160, TABS_Y + 20)
            end
        end
        gfx.setLineWidth(1)
        gfx.drawLine(0, LIST_Y - 3, 400, LIST_Y - 3)

        -- rows
        local rows = self:rows()
        local t = self.tab
        for i = 1, VISIBLE_ROWS do
            local index = self.scroll[t] + i
            local row = rows[index]
            if row == nil then break end
            local y = LIST_Y + (i - 1) * ROW_H
            local selected = index == self.selected[t] and row.kind ~= "none"
            if selected then
                gfx.setColor(gfx.kColorBlack)
                gfx.fillRoundRect(6, y, 388, ROW_H - 2, 5)
                gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
            else
                gfx.setImageDrawMode(gfx.kDrawModeCopy)
            end
            local font = (row.kind == "new" or row.kind == "code" or row.kind == "register") and self.titleFont or self.font
            gfx.setFont(font)
            if row.yourTurn then
                gfx.setColor(selected and gfx.kColorWhite or gfx.kColorBlack)
                gfx.fillCircleAtPoint(16, y + ROW_H / 2 - 1, 4)
            end
            gfx.drawText(row.text, 26, y + 5)
            if row.detail then
                gfx.setFont(self.smallFont)
                gfx.drawTextAligned(row.detail, 384, y + 6, kTextAlignment.right)
            end
        end
        gfx.setImageDrawMode(gfx.kDrawModeCopy)

        -- scroll hints: small arrows at the right edge
        gfx.setColor(gfx.kColorBlack)
        if self.scroll[t] > 0 then
            gfx.fillTriangle(392, LIST_Y + 2, 388, LIST_Y + 8, 396, LIST_Y + 8)
        end
        if self.scroll[t] + VISIBLE_ROWS < #rows then
            gfx.fillTriangle(392, FOOTER_Y - 6, 388, FOOTER_Y - 12, 396, FOOTER_Y - 12)
        end
        gfx.setFont(self.smallFont)

        -- footer
        gfx.setColor(gfx.kColorBlack)
        gfx.drawLine(0, FOOTER_Y - 2, 400, FOOTER_Y - 2)
        local footer = self.busy or self.message or "Ⓐ Select   Ⓑ Back   Left/Right: lists"
        gfx.drawTextInRect(footer, 10, FOOTER_Y + 3, 380, 18, nil, "...")
    gfx.popContext()
end
