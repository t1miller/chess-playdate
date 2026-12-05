import 'helper/Utils'

GAME_SAVE_KEYS = {
    History = "saved data for game history",
    ChessGame = "saved data for chessgame",
    Clock = "saved clocks",
}

local store <const> = playdate.datastore
local DEBUG <const> = false

---The saved game on disk (gameSave.json): a table of named parts.
---@class GameSave
---@field gameSave table<string, any>

class("GameSave").extends()

function GameSave:init()
    GameSave.super.init(self)
    self.gameSave = {}
    self:load()
end

function GameSave:delete()
    local result = store.delete("gameSave")
    self.gameSave = {}
    printDebug("GameSave: file deleted = "..tostring(result), DEBUG)
end

---@return integer bytes
function GameSave:getSize()
    local fileSize = playdate.file.getSize("gameSave.json")
    printDebug("GameSave: file size = "..tostring(fileSize), DEBUG)
    return fileSize
end

---@return boolean
function GameSave:exists()
    return playdate.file.exists("gameSave.json")
end

---@param k string one of GAME_SAVE_KEYS
---@param v any
function GameSave:put(k,v)
    self.gameSave[k] = v
end

---@param k string one of GAME_SAVE_KEYS
---@return any
function GameSave:get(k)
    printDebug("GameSave: get key="..k, DEBUG)
    return self.gameSave[k]
end
-- load all saved tables into object
-- save game state when app is about to exit
function GameSave:save()
    playdate.resetElapsedTime()
    local success = store.write(self.gameSave, "gameSave", false)
    printDebug("GameSave: saving gameSave file="..tostring(success).." took "..playdate.getElapsedTime().." seconds", DEBUG)
end

function GameSave:load()
    printDebug("GameSave: load gameSave file", DEBUG)
    playdate.resetElapsedTime()
	local gameSaveFile = store.read("gameSave")
    if gameSaveFile == nil then
        printDebug("GameSave: error loading gameSave file", DEBUG)
        return
    end
    self.gameSave = gameSaveFile
    printDebug("GameSave: game save file took "..playdate.getElapsedTime().." seconds to load", DEBUG)
end

