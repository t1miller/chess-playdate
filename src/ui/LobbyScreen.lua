import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import "CoreLibs/qrcode"

import 'ui/ChoiceDialog'
import 'ui/TextInput'
import 'helper/Utils'

-- LobbyScreen: the online lobby, drawn over the whole screen.
--
--   My Games    games you're playing (yours to move first), waiting or just finished
--   Open Games  games other people started that anyone can join
--   Lichess     a linked Lichess account: find an opponent, challenge a
--               friend, answer challenges, and the games going there
--
-- The first two lists start with "New game" and "Join with a code". Left
-- and right switch lists, up/down (or the crank) pick a row, A opens it, B
-- leaves the lobby. The first visit asks for a name other players will see.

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
-- the Lichess link's QR code, at most this wide and tall
local QR_SIZE <const> = 150

---@class LobbyRow
---@field kind "register"|"new"|"code"|"game"|"open"|"none"|"liLink"|"liSeek"|"liChallenge"|"liIn"|"liOut"|"liUnlink"
---@field text string
---@field detail string?
---@field id string? the game, for "game" and "open"; the challenge, for "liIn" and "liOut"
---@field yourTurn boolean? draw a dot: the game is waiting on you

---@class LobbyCallbacks
---@field openGame fun(id: string)
---@field close fun()

---@class LobbyScreen
---@field online OnlineGames
---@field callbacks LobbyCallbacks
---@field tab integer 1 = my games, 2 = open games, 3 = Lichess
---@field selected integer[] per tab
---@field scroll integer[] per tab: rows scrolled off the top
---@field message string? shown in the footer
---@field busy string? an action in progress ("Joining..."); A does nothing meanwhile
---@field showing boolean
---@field entry {title: string, hint: string, limit: integer}? while the keyboard is visible
---@field lastChoiceDialog ChoiceDialog? (tests)
---@field titleFont _Font
---@field font _Font
---@field smallFont _Font
---@field bigFont _Font the Lichess link code
---@field seekLabel string? what the Lichess seek is for, e.g. "Rapid 10+0"
---@field drawnPhase integer? the dots' last drawn step
---@field qrImage _Image? the Lichess link address as a QR code
---@field qrFor string? the address qrImage encodes (or is being made for)
---@field inputHandler table

class('LobbyScreen').extends(gfx.sprite)

---@param online OnlineGames
---@param callbacks LobbyCallbacks
function LobbyScreen:init(online, callbacks)
    LobbyScreen.super.init(self)
    self.online = online
    self.callbacks = callbacks
    self.tab = 1
    self.selected = { 1, 1, 1 }
    self.scroll = { 0, 0, 0 }
    self.message = nil
    self.busy = nil
    self.showing = false
    self.titleFont = gfx.font.new("fonts/Roobert-11-Bold")
    self.font = gfx.font.new("fonts/Roobert-11-Medium")
    self.smallFont = gfx.font.new("fonts/Roobert-10-Bold")
    self.bigFont = gfx.font.new("fonts/Roobert-24-Medium")
    self.seekLabel = nil
    self:setCenter(0, 0)
    self:moveTo(0, 0)
    self:setSize(400, 240)
    self:setZIndex(LOBBY_Z)

    self.inputHandler = {
        upButtonDown = function() self:moveSelection(-1) end,
        downButtonDown = function() self:moveSelection(1) end,
        leftButtonDown = function() self:switchTab(math.max(1, self.tab - 1)) end,
        rightButtonDown = function() self:switchTab(math.min(3, self.tab + 1)) end,
        AButtonDown = function() self:activate() end,
        BButtonDown = function() self:back() end,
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

---@param g GameView
---@return LobbyRow
local function lichessGameRow(g)
    local row = myGameRow(g)
    if g.opponentRating then
        row.text = row.text .. " (" .. g.opponentRating .. ")"
    end
    if g.speed and g.status == "active" then
        row.detail = row.detail .. ", " .. g.speed
    end
    return row
end

-- the Lichess tab (the link and seek panels are drawn instead while those go on)
---@return LobbyRow[]
function LobbyScreen:lichessRows()
    local li = self.online.lichess
    if li.linked ~= true then
        return { { kind = "liLink", text = "Link your Lichess account", detail = li.linked == nil and "checking..." or "free account" } }
    end
    local rows = {
        { kind = "liSeek", text = "Find an opponent" },
        { kind = "liChallenge", text = "Challenge a friend" },
    }
    for _, c in ipairs(li.challenges) do
        local who = c.opponent .. (c.opponentRating and (" (" .. c.opponentRating .. ")") or "")
        if c.direction == "in" then
            rows[#rows + 1] = { kind = "liIn", id = c.id, text = who .. " challenges you", detail = c.timeControl, yourTurn = true }
        else
            rows[#rows + 1] = { kind = "liOut", id = c.id, text = "You challenged " .. who, detail = c.timeControl }
        end
    end
    for _, g in ipairs(li.games) do
        rows[#rows + 1] = lichessGameRow(g)
    end
    if #li.games == 0 and #li.challenges == 0 then
        rows[#rows + 1] = { kind = "none", text = "No Lichess games going" }
    end
    rows[#rows + 1] = { kind = "liUnlink", text = "Unlink " .. (li.username or "Lichess") }
    return rows
end

---@return LobbyRow[]
function LobbyScreen:rows()
    if not self.online:isRegistered() then
        return { { kind = "register", text = "Choose your name", detail = "to play online" } }
    end
    if self.tab == 3 then
        return self:lichessRows()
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
    if tab == 3 and self.online:isRegistered() and self.online.lichess.linked ~= false then
        -- find out whether Lichess is linked (then the lobby keeps polling)
        self.online:refreshLichess()
    end
    self:clampSelection()
    self:markDirty()
end

-- B: stop linking or seeking, else leave the lobby
function LobbyScreen:back()
    local li = self.online.lichess
    if self.tab == 3 and li.link then
        self.online:cancelLichessLink()
        self:setMessage("Linking cancelled")
    elseif self.tab == 3 and li.seeking then
        self.online:cancelSeek()
        self:setMessage("Stopped looking")
    else
        self.callbacks.close()
    end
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
    elseif row.kind == "liLink" then
        self:linkLichess()
    elseif row.kind == "liSeek" then
        self:seekLichess()
    elseif row.kind == "liChallenge" then
        self:challengeLichess()
    elseif row.kind == "liIn" then
        self:answerChallenge(row.id, row.text)
    elseif row.kind == "liOut" then
        self:cancelChallenge(row.id)
    elseif row.kind == "liUnlink" then
        self:unlinkLichess()
    end
end

-- ---------- Lichess

-- the time controls offered: seeks are rapid and slower (Lichess's rule for
-- the Board API); challenges to a friend may be blitz too
local SEEK_CONTROLS <const> = {
    { label = "Correspondence", detail = "3 days", days = 3 },
    { label = "Correspondence", detail = "7 days", days = 7 },
    { label = "Rapid", detail = "10+0", minutes = 10, increment = 0 },
    { label = "Rapid", detail = "10+5", minutes = 10, increment = 5 },
    { label = "Rapid", detail = "15+10", minutes = 15, increment = 10 },
    { label = "Classical", detail = "30+0", minutes = 30, increment = 0 },
    { label = "Classical", detail = "30+20", minutes = 30, increment = 20 },
}
local CHALLENGE_CONTROLS <const> = {
    { label = "Correspondence", detail = "3 days", days = 3 },
    { label = "Blitz", detail = "5+3", minutes = 5, increment = 3 },
    { label = "Rapid", detail = "10+0", minutes = 10, increment = 0 },
    { label = "Rapid", detail = "15+10", minutes = 15, increment = 10 },
    { label = "Classical", detail = "30+20", minutes = 30, increment = 20 },
}

---@param title string
---@param controls table[]
---@param onPicked fun(control: table)
function LobbyScreen:pickTimeControl(title, controls, onPicked)
    local choices = {}
    for i, c in ipairs(controls) do
        choices[i] = { label = c.label, detail = c.detail, run = function() onPicked(c) end }
    end
    local dialog = ChoiceDialog(title, choices)
    self.lastChoiceDialog = dialog
    dialog:show()
end

---@param control table
---@return table {days} or {minutes, increment}
local function timeParams(control)
    if control.days then return { days = control.days } end
    return { minutes = control.minutes, increment = control.increment }
end

function LobbyScreen:linkLichess()
    if self.online.lichess.linked == nil then
        self.online:refreshLichess()
        return
    end
    self:setMessage(nil)
    self:setBusy("Getting a code...")
    self.online:startLichessLink(function(_, err)
        self:setBusy(nil)
        if err then self:setMessage(err.message) end
        self:refresh()
    end)
end

function LobbyScreen:seekLichess()
    self:pickTimeControl("Find an Opponent", SEEK_CONTROLS, function(control)
        local rated = ChoiceDialog("Rated?", {
            { label = "Rated", detail = "counts for your rating", run = function() self:startSeek(control, true) end },
            { label = "Casual", detail = "just for fun", run = function() self:startSeek(control, false) end },
        })
        self.lastChoiceDialog = rated
        rated:show()
    end)
end

---@param control table
---@param rated boolean
function LobbyScreen:startSeek(control, rated)
    local params = timeParams(control)
    params.rated = rated
    self.seekLabel = control.label .. " " .. control.detail
    self:setMessage(nil)
    self.online:startSeek(params)
    self:refresh()
end

function LobbyScreen:challengeLichess()
    self:showKeyboard("Lichess username", "Who do you want to play?", "", 30, nil, function(username)
        username = username:gsub("^%s+", ""):gsub("%s+$", "")
        if #username < 2 or not username:match("^[%w_%-]+$") then
            self:setMessage("That isn't a Lichess username")
            return
        end
        self:pickTimeControl("vs " .. username, CHALLENGE_CONTROLS, function(control)
            local function send(color)
                local params = timeParams(control)
                params.username, params.color, params.rated = username, color, false
                self:sendChallenge(params, control)
            end
            local colors = ChoiceDialog("Play As", {
                { label = "White", run = function() send("white") end },
                { label = "Black", run = function() send("black") end },
                { label = "Random", run = function() send("random") end },
            })
            self.lastChoiceDialog = colors
            colors:show()
        end)
    end)
end

---@param params table
---@param control table
function LobbyScreen:sendChallenge(params, control)
    local who = params.username
    self:setBusy(control.days and ("Challenging " .. who .. "...") or ("Waiting for " .. who .. " to accept..."))
    self.online:challengeLichess(params, function(result, err)
        self:setBusy(nil)
        if err then
            self:setMessage(err.message)
        elseif result.status == "waiting" then
            self:setMessage("Challenge sent to " .. who)
        elseif result.status == "accepted" then
            self:setMessage(who .. " accepted!")
        elseif result.status == "declined" then
            self:setMessage(who .. " declined")
        else
            self:setMessage(who .. " didn't answer; try again or play by correspondence")
        end
        self:refresh()
    end)
end

---@param id string
---@param text string
function LobbyScreen:answerChallenge(id, text)
    local function answer(action)
        self:setBusy(action == "accept" and "Accepting..." or "Declining...")
        self.online:lichessChallengeAction(id, action, function(_, err)
            self:setBusy(nil)
            if err then self:setMessage(err.message) end
            self:refresh()
        end)
    end
    local dialog = ChoiceDialog("Challenge", {
        { label = "Accept", run = function() answer("accept") end },
        { label = "Decline", run = function() answer("decline") end },
    })
    self.lastChoiceDialog = dialog
    dialog:show()
    self:setMessage(text)
end

---@param id string
function LobbyScreen:cancelChallenge(id)
    local dialog = ChoiceDialog("Your Challenge", {
        { label = "Keep waiting", run = function() end },
        { label = "Withdraw it", run = function()
            self.online:lichessChallengeAction(id, "cancel", function(_, err)
                if err then self:setMessage(err.message) end
                self:refresh()
            end)
        end },
    })
    self.lastChoiceDialog = dialog
    dialog:show()
end

function LobbyScreen:unlinkLichess()
    local dialog = ChoiceDialog("Unlink Lichess?", {
        { label = "Keep it linked", run = function() end },
        { label = "Unlink", run = function()
            self:setBusy("Unlinking...")
            self.online:unlinkLichess(function(err)
                self:setBusy(nil)
                self:setMessage(err and err.message or "Lichess unlinked")
                self:refresh()
            end)
        end },
    })
    self.lastChoiceDialog = dialog
    dialog:show()
end

---@param title string
---@param hint string
---@param initial string
---@param maxLength integer
---@param transform (fun(text: string): string)?
---@param onDone fun(text: string)
function LobbyScreen:showKeyboard(title, hint, initial, maxLength, transform, onDone)
    self.entry = { title = title, hint = hint, limit = maxLength }
    self:markDirty()
    TextInput.show(initial, maxLength, transform, onDone, function()
        self:markDirty()
    end, function()
        self.entry = nil
        self:markDirty()
    end)
end

function LobbyScreen:askName()
    self:showKeyboard("Choose your name", "3-12 letters, numbers or _", self.online:playerName() or "", 12, nil, function(name)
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
    self:showKeyboard("Join with a code", "Enter the 4-letter code.", "", 4, string.upper, function(code)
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

-- keep the "finding an opponent" dots moving
function LobbyScreen:update()
    if self.showing and self.tab == 3 and self.online.lichess.seeking then
        local phase = playdate.getCurrentTimeMilliseconds() // 500
        if phase ~= self.drawnPhase then
            self.drawnPhase = phase
            self:markDirty()
        end
    end
end

-- the link address as a QR code, made in the background (a few frames);
-- the panel shows it once it's ready
---@param url string
function LobbyScreen:makeQRCode(url)
    if self.qrFor == url then return end
    self.qrFor = url
    self.qrImage = nil
    gfx.generateQRCode(url, QR_SIZE, function(image)
        if self.qrFor == url then
            self.qrImage = image
            self:markDirty()
        end
    end)
end

-- the link panel: a QR code to scan with the phone, and the address and
-- code to type instead
function LobbyScreen:drawLinkPanel()
    local link = assert(self.online.lichess.link)
    self:makeQRCode(link.url)
    local panelH = FOOTER_Y - 2 - LIST_Y
    if self.qrImage then
        local w, h = self.qrImage:getSize()
        self.qrImage:draw(10 + (QR_SIZE - w) // 2, LIST_Y + (panelH - h) // 2)
    else
        gfx.setFont(self.smallFont)
        gfx.drawTextAligned("Making the code...", 10 + QR_SIZE // 2, LIST_Y + panelH // 2 - 8, kTextAlignment.center)
    end
    local x, w = 10 + QR_SIZE + 12, 400 - (10 + QR_SIZE + 12) - 10
    gfx.setFont(self.font)
    gfx.drawTextInRect("Scan with your phone, or open:", x, LIST_Y + 4, w, 22)
    gfx.setFont(self.smallFont)
    gfx.drawTextInRect((link.url:gsub("^https?://", "")), x, LIST_Y + 28, w, 40)
    gfx.setFont(self.font)
    gfx.drawTextInRect("then approve on Lichess.", x, LIST_Y + 70, w, 22)
    gfx.drawTextInRect("Code:", x, LIST_Y + 104, w, 22)
    gfx.setFont(self.bigFont)
    gfx.drawText(link.code, x + 52, LIST_Y + 96)
    gfx.setFont(self.smallFont)
    gfx.setColor(gfx.kColorBlack)
    gfx.drawLine(0, FOOTER_Y - 2, 400, FOOTER_Y - 2)
    gfx.drawTextInRect(plainText(self.busy or self.message or "Waiting for Lichess...   Ⓑ Cancel"), 10, FOOTER_Y + 3, 380, 18, nil, "...")
end

-- instead of the Lichess list: the code to enter on the phone, or "finding
-- an opponent"
function LobbyScreen:drawLichessPanel()
    local li = self.online.lichess
    local lines, big, footer
    if li.link then
        self:drawLinkPanel()
        return
    else
        lines = { "Finding an opponent on Lichess", self.seekLabel or "", "" }
        big = string.rep(".", playdate.getCurrentTimeMilliseconds() // 500 % 4)
        footer = "The game opens when someone accepts.   Ⓑ Stop"
    end
    gfx.setImageDrawMode(gfx.kDrawModeCopy)
    gfx.setFont(self.font)
    gfx.drawTextAligned(lines[1], 200, LIST_Y + 4, kTextAlignment.center)
    gfx.setFont(self.titleFont)
    gfx.drawTextInRect(lines[2], 10, LIST_Y + 28, 380, 44, nil, "...", kTextAlignment.center)
    gfx.setFont(self.font)
    gfx.drawTextAligned(lines[3], 200, LIST_Y + 76, kTextAlignment.center)
    gfx.setFont(self.bigFont)
    gfx.drawTextAligned(big, 200, LIST_Y + 100, kTextAlignment.center)
    gfx.setFont(self.smallFont)
    gfx.setColor(gfx.kColorBlack)
    gfx.drawLine(0, FOOTER_Y - 2, 400, FOOTER_Y - 2)
    gfx.drawTextInRect(plainText(self.busy or self.message or footer), 10, FOOTER_Y + 3, 380, 18, nil, "...")
end

-- The system keyboard draws only the keys. Keep the whole entry, including
-- long Lichess names, in the space to its left.
function LobbyScreen:drawEntry()
    local entry = assert(self.entry)
    local w = keyboard.left()
    ---@cast w integer
    gfx.setColor(gfx.kColorBlack)
    gfx.fillRect(0, 0, w, HEADER_H)
    gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
    gfx.setFont(self.titleFont)
    gfx.drawTextAligned(entry.title, w // 2, 6, kTextAlignment.center)
    gfx.setImageDrawMode(gfx.kDrawModeCopy)

    gfx.setFont(self.smallFont)
    gfx.drawTextInRect(plainText(entry.hint), 10, 39, w - 20, 34)
    gfx.setLineWidth(2)
    gfx.drawRoundRect(10, 76, w - 20, 98, 4)
    -- Draw literal characters so a wrap cannot split an escaped underscore.
    self.font:drawText(keyboard.text .. "|", 18, 83, w - 36, 86, -2, gfx.kWrapCharacter)
    gfx.drawTextAligned(#keyboard.text .. "/" .. entry.limit, w - 10, 180, kTextAlignment.right)
    gfx.setLineWidth(1)
    gfx.drawLine(0, FOOTER_Y - 2, w, FOOTER_Y - 2)
    gfx.drawText("Ⓐ Select   Ⓑ Delete", 10, FOOTER_Y + 3)
end

function LobbyScreen:draw()
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        gfx.fillRect(0, 0, 400, 240)

        if self.entry then
            self:drawEntry()
            gfx.popContext()
            return
        end

        -- header
        gfx.setColor(gfx.kColorBlack)
        gfx.fillRect(0, 0, 400, HEADER_H)
        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.titleFont)
        gfx.drawText("Online Chess", 10, 6)
        local name = self.online:playerName()
        if self.tab == 3 and self.online.lichess.username then
            name = "Lichess: " .. self.online.lichess.username
        end
        local nameLeft = 390
        if name then
            gfx.setFont(self.font)
            gfx.drawTextAligned(plainText(name), 390, 6, kTextAlignment.right)
            nameLeft = 390 - self.font:getTextWidth(plainText(name))
        end
        -- who else is around on this server (not Lichess), between the two
        local activity = self.tab ~= 3 and OnlineGames.activityText(self.online.activity)
        if activity then
            gfx.setFont(self.smallFont)
            local left = 10 + self.titleFont:getTextWidth("Online Chess") + 14
            gfx.drawTextInRect(activity, left, 8, nameLeft - 14 - left, self.smallFont:getHeight(), nil, "...")
        end
        gfx.setImageDrawMode(gfx.kDrawModeCopy)

        -- tabs
        local inbox = #self.online.inbox
        local tabs = { "My Games" .. (inbox > 0 and (" (" .. inbox .. ")") or ""), "Open", "Lichess" }
        gfx.setFont(self.titleFont)
        local tabW = 400 // #tabs
        for i, label in ipairs(tabs) do
            local x = (i - 1) * tabW
            gfx.drawTextAligned(label, x + tabW // 2, TABS_Y, kTextAlignment.center)
            if i == self.tab then
                gfx.setLineWidth(3)
                gfx.drawLine(x + 20, TABS_Y + 20, x + tabW - 20, TABS_Y + 20)
            end
        end
        gfx.setLineWidth(1)
        gfx.drawLine(0, LIST_Y - 3, 400, LIST_Y - 3)

        local li = self.online.lichess
        if self.tab == 3 and (li.link or li.seeking) and self.online:isRegistered() then
            self:drawLichessPanel()
            gfx.popContext()
            return
        end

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
            if row.yourTurn then
                gfx.setColor(selected and gfx.kColorWhite or gfx.kColorBlack)
                gfx.fillCircleAtPoint(16, y + (ROW_H - 2) // 2, 4)
            end
            -- centred in the row's highlight (ROW_H - 2 tall); a long name
            -- stops short of the detail
            local right = 384
            if row.detail then
                gfx.setFont(self.smallFont)
                local detail = plainText(row.detail)
                gfx.drawTextAligned(detail, right, y + (ROW_H - 2 - self.smallFont:getHeight()) // 2 + 1, kTextAlignment.right)
                right = right - self.smallFont:getTextWidth(detail) - 12
            end
            gfx.setFont(font)
            gfx.drawTextInRect(plainText(row.text), 26, y + (ROW_H - 2 - font:getHeight()) // 2, right - 26, font:getHeight(), nil, "...")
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
        gfx.drawTextInRect(plainText(footer), 10, FOOTER_Y + 3, 380, 18, nil, "...")
    gfx.popContext()
end
