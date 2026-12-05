-- PuzzleBook: the bundled puzzles (src/puzzles/<level>.txt, made by
-- tools/make_puzzles.py) and the player's progress through them, saved in
-- the "puzzles" datastore file.
--
-- Each level is played in order, from its easiest puzzle to its hardest.
-- Only the level being played is kept in memory.

import "CoreLibs/object"

import 'game/PuzzleSession'
import 'debug/DebugLog'

local store <const> = playdate.datastore
local SAVE_NAME <const> = "puzzles"
local SAVE_VERSION <const> = 1

---@alias PuzzleLevel "easy"|"medium"|"hard"

PUZZLE_LEVELS = { "easy", "medium", "hard" }
PUZZLE_LEVEL_NAMES = { easy = "Easy", medium = "Medium", hard = "Hard" }

---@class PuzzleLevelProgress
---@field next integer the puzzle to play next (1-based)
---@field solved integer puzzles solved
---@field clean integer puzzles solved with no mistake and no hint

---@class PuzzleProgress
---@field version integer
---@field level PuzzleLevel the level last played
---@field active boolean the player was in puzzle mode (resume there on launch)
---@field levels table<PuzzleLevel, PuzzleLevelProgress>

---@class PuzzleBook
---@field progress PuzzleProgress
---@field loadedLevel PuzzleLevel?
---@field puzzles Puzzle[] the loaded level's puzzles
---@field counts table<PuzzleLevel, integer> how many puzzles each level has

class('PuzzleBook').extends()

---@param level PuzzleLevel
---@return string
local function path(level)
    return "puzzles/" .. level .. ".txt"
end

---@return PuzzleProgress
local function newProgress()
    local levels = {}
    for _, level in ipairs(PUZZLE_LEVELS) do
        levels[level] = { next = 1, solved = 0, clean = 0 }
    end
    return { version = SAVE_VERSION, level = "easy", active = false, levels = levels }
end

function PuzzleBook:init()
    PuzzleBook.super.init(self)
    self.puzzles = {}
    self.loadedLevel = nil
    self.counts = {}
    self.progress = newProgress()
    local saved = store.read(SAVE_NAME)
    if type(saved) == "table" and saved.version == SAVE_VERSION and type(saved.levels) == "table" then
        for _, level in ipairs(PUZZLE_LEVELS) do
            local p = saved.levels[level]
            if type(p) == "table" and type(p.next) == "number" then
                self.progress.levels[level] = { next = p.next, solved = p.solved or 0, clean = p.clean or 0 }
            end
        end
        if PUZZLE_LEVEL_NAMES[saved.level] then
            self.progress.level = saved.level
        end
        self.progress.active = saved.active == true
    end
end

function PuzzleBook:save()
    store.write(self.progress, SAVE_NAME, false)
end

-- read a level's puzzles (cached until another level is loaded)
---@param level PuzzleLevel
---@return Puzzle[]
function PuzzleBook:load(level)
    if self.loadedLevel == level then
        return self.puzzles
    end
    local puzzles = {}
    local f = playdate.file.open(path(level), playdate.file.kFileRead)
    if f then
        local line = f:readline()
        while line do
            local puzzle = PuzzleSession.parse(line)
            if puzzle then
                puzzles[#puzzles + 1] = puzzle
            end
            line = f:readline()
        end
        f:close()
    else
        DebugLog.add("ERROR no puzzle file %s", path(level))
    end
    self.puzzles = puzzles
    self.loadedLevel = level
    self.counts[level] = #puzzles
    return puzzles
end

-- how many puzzles a level has (reads the file once, to count its lines)
---@param level PuzzleLevel
---@return integer
function PuzzleBook:count(level)
    if self.counts[level] == nil then
        local n = 0
        local f = playdate.file.open(path(level), playdate.file.kFileRead)
        if f then
            while f:readline() do n += 1 end
            f:close()
        end
        self.counts[level] = n
    end
    return self.counts[level]
end

---@param level PuzzleLevel
---@return PuzzleLevelProgress
function PuzzleBook:levelProgress(level)
    return self.progress.levels[level]
end

-- the number of the puzzle to play next in a level (1 after the last one)
---@param level PuzzleLevel
---@return integer
function PuzzleBook:nextIndex(level)
    local n = self.progress.levels[level].next
    if n < 1 or n > self:count(level) then
        return 1
    end
    return n
end

---@param level PuzzleLevel
---@param index integer
---@return Puzzle?
function PuzzleBook:get(level, index)
    return self:load(level)[index]
end

-- record the result of puzzle `index` and move on to the next one. Returns
-- true when that was the level's last puzzle (it starts over).
---@param level PuzzleLevel
---@param index integer
---@param solved boolean false if skipped
---@param clean boolean solved without a mistake or a hint
---@return boolean finishedLevel
function PuzzleBook:finish(level, index, solved, clean)
    local p = self.progress.levels[level]
    if solved then
        p.solved += 1
        if clean then p.clean += 1 end
    end
    local finished = index >= self:count(level)
    p.next = finished and 1 or index + 1
    self:save()
    return finished
end

-- jump to a puzzle (debug panel)
---@param level PuzzleLevel
---@param index integer
function PuzzleBook:setNext(level, index)
    self.progress.levels[level].next = index
    self:save()
end

---@param level PuzzleLevel
---@param active boolean
function PuzzleBook:setCurrent(level, active)
    self.progress.level = level
    self.progress.active = active
    self:save()
end

---@return PuzzleLevel
function PuzzleBook:currentLevel()
    return self.progress.level
end

---@return boolean
function PuzzleBook:isActive()
    return self.progress.active
end
