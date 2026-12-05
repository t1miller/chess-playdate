
import 'helper/Utils'

local sampler <const> = playdate.sound.sampleplayer

local DEBUG <const> = false
local SOUND_NAMES = {
    GAME_START = "GAME_START",
    GAME_END = "GAME_END",
    MOVE_USER = "MOVE_USER",
    MOVE_OPPONENT = "MOVE_OPPONENT",
    CAPTURE = "CAPTURE",
    CASTLE = "CASTLE",
    CHECK = "CHECK",
    PROMOTE = "PROMOTE",
    USER_IN_CHECK = "USER_IN_CHECK"
}
local SOUND_FILE_PATHS <const>  = {
    ["sounds/capture"] = SOUND_NAMES.CAPTURE,
    ["sounds/castle"] = SOUND_NAMES.CASTLE,
    ["sounds/check"] = SOUND_NAMES.CHECK,
    ["sounds/move"] = SOUND_NAMES.MOVE_USER,
    ["sounds/promote"] = SOUND_NAMES.PROMOTE,
    ["sounds/game-end"] = SOUND_NAMES.GAME_END,
    ["sounds/game-start"] = SOUND_NAMES.GAME_START,
    ["sounds/illegal"] = SOUND_NAMES.USER_IN_CHECK,
    ["sounds/move-opponent"] = SOUND_NAMES.MOVE_OPPONENT,
}

local samplePlayers = {}

local function loadSounds()
    for path, name in pairs(SOUND_FILE_PATHS) do
        local player = sampler.new(path)
        samplePlayers[name] = player
    end
    printDebug(samplePlayers, DEBUG)
end

---@param name string one of SOUND_NAMES
local function playSound(name)
    if samplePlayers[name] then
        printDebug("SoundHelper: playing sound "..name, DEBUG)
        samplePlayers[name]:play()
    else
        printDebug("SoundHelper: sound w/ name: "..name.." doesnt exist",DEBUG)
    end
end

function playGameStartSound()
    playSound(SOUND_NAMES.GAME_START)
end

function playGameEndSound()
    playSound(SOUND_NAMES.GAME_END)
end

-- play the sound for whatever the last action in the game did
---@param chessGame ChessGame
function playSoundForGame(chessGame)
    if chessGame:wasIllegalMoveIntoCheck() then
        playSound(SOUND_NAMES.USER_IN_CHECK)
        return
    end

    local move = chessGame:getLastMove()
    if move == nil then
        return
    end

    if chessGame:isGameOver() then
        playSound(SOUND_NAMES.GAME_END)
    elseif move.check then
        playSound(SOUND_NAMES.CHECK)
    elseif move.promoted then
        playSound(SOUND_NAMES.PROMOTE)
    elseif move.castled then
        playSound(SOUND_NAMES.CASTLE)
    elseif move.captured then
        playSound(SOUND_NAMES.CAPTURE)
    elseif move.byUser then
        playSound(SOUND_NAMES.MOVE_USER)
    else
        playSound(SOUND_NAMES.MOVE_OPPONENT)
    end
end

loadSounds()