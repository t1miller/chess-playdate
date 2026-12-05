-- Levels: the computer's difficulty levels, and how strong each one is.
--
-- Plain Lua (no Playdate APIs), shared by the Difficulty menu, the computer's
-- search (ChessGame:setDifficulty) and the About screen.
--
-- The ratings come from tests/rating/run_rating.sh: the game's engine, limited
-- like each level, played 2,000+ games against Stockfish set to fixed
-- ratings (CCRL Blitz scale, an engine rating list, not Lichess or FIDE).
-- See README.md, "How strong is the computer?".
--
-- Levels 1-3 stop at a fixed search depth. Levels 4-6 stop after searching a
-- fixed number of positions, which plays the same on any Playdate however
-- busy the screen is (a time limit would play weaker when the device is
-- slower). `seconds` is only a safety cap, set well above how long the
-- device needs for that search.

---@class Level
---@field key string the Difficulty menu value, "level 1"
---@field depth integer most half-moves the search looks ahead (64: no limit)
---@field nodes integer most positions the search looks at (0: no limit)
---@field seconds number most time it may think (a cap; see above)
---@field pace boolean? takes at least 0.5-1.5 s a move, so it doesn't answer instantly
---@field rating integer measured Elo (CCRL Blitz scale)
---@field margin integer half-width of the rating's 95% interval
---@field title string roughly who it plays like
---@field search string how far it searches, in words ("looks 3 moves ahead")

Levels = {}

---@type Level[]
Levels.LIST = {
    { key = "level 1", depth = 1, pace = true, nodes = 0, seconds = 2, rating = 470, margin = 130,
      title = "Beginner", search = "looks 1 move ahead" },
    { key = "level 2", depth = 3, pace = true, nodes = 0, seconds = 3, rating = 885, margin = 125,
      title = "Novice", search = "looks 3 moves ahead" },
    { key = "level 3", depth = 5, pace = true, nodes = 0, seconds = 4, rating = 1265, margin = 90,
      title = "Casual player", search = "looks 5 moves ahead" },
    { key = "level 4", depth = 64, nodes = 1500, seconds = 5, rating = 1675, margin = 70,
      title = "Club player", search = "searches 1,500 positions a move" },
    { key = "level 5", depth = 64, nodes = 4000, seconds = 10, rating = 2050, margin = 85,
      title = "Strong club player", search = "searches 4,000 positions a move" },
    { key = "level 6", depth = 64, nodes = 12000, seconds = 20, rating = 2490, margin = 70,
      title = "Expert", search = "searches 12,000 positions a move" },
}

Levels.DEFAULT = "level 1"

---@param key string?
---@return Level?
function Levels.get(key)
    for _, level in ipairs(Levels.LIST) do
        if level.key == key then return level end
    end
    return nil
end

-- the Difficulty menu's values
---@return string[]
function Levels.keys()
    local keys = {}
    for i, level in ipairs(Levels.LIST) do keys[i] = level.key end
    return keys
end

-- "Level 4"
---@param level Level
---@return string
function Levels.name(level)
    return (level.key:gsub("^l", "L"))
end
