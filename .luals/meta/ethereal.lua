---@meta
-- Type definitions for the Ethereal chess engine's Lua API, which is
-- implemented in C (c/main.c, c/ethereal_api.c). For LuaLS only; never
-- loaded by the game.

---Ethereal chess engine (C), registered by c/main.c.
ethereal = {}

---Set up the engine's tables; call once. hashMegabytes is the
---transposition table size (2 MB minimum).
---@param hashMegabytes? integer
function ethereal.init(hashMegabytes) end

---Forget what earlier searches learned (new game); cancels a search.
function ethereal.newGame() end

---Search to completion (blocking). Stops after timeLimitMs or at
---depthLimit (0 = no limit; at least one must be set). On a Playdate a
---search over 10 s trips the watchdog: use startSearch/stepSearch.
---@param fen string start position
---@param moves string the game's moves from fen, "e2e4 e7e5" ("" for none)
---@param timeLimitMs integer
---@param depthLimit integer
---@param nodeLimit integer? stop after this many positions, keeping the last full iteration (0 or nil: no limit)
---@return string? move coordinate notation, e.g. "e2e4", "a7a8q"; nil if no legal move
---@return integer depth deepest completed iteration
---@return integer score centipawns, from the side to move's view
---@return integer nodes
---@return integer elapsedMs
function ethereal.bestMove(fen, moves, timeLimitMs, depthLimit, nodeLimit) end

---Start a search that runs a slice at a time (see stepSearch).
---@param fen string
---@param moves string
---@param timeLimitMs integer
---@param depthLimit integer
---@param nodeLimit integer? as for bestMove
---@return boolean started false if a search is already running or no limit was given
function ethereal.startSearch(fen, moves, timeLimitMs, depthLimit, nodeLimit) end

---Continue the search for about sliceMs milliseconds.
---Returns false while it's still thinking; when done the same values as
---bestMove (move is nil if it failed).
---@param sliceMs integer
---@return string|false|nil move
---@return integer? depth
---@return integer? score
---@return integer? nodes
---@return integer? elapsedMs
function ethereal.stepSearch(sliceMs) end

---How the search in progress is going: the best move of its deepest
---completed iteration so far ("" before the first), that depth and score,
---positions searched and time so far; nil if no search is running.
---@return string? move
---@return integer depth
---@return integer score
---@return integer nodes
---@return integer elapsedMs
function ethereal.searchProgress() end

---Stop the search in progress (its result is discarded).
function ethereal.cancelSearch() end

---Number of legal move sequences of the given depth (testing).
---@param fen string
---@param depth integer
---@return integer
function ethereal.perft(fen, depth) end

---Diagnostics: milliseconds for 2^depth recursive calls, on the game's
---stack or the engine task's.
---@param depth integer
---@param onTask boolean
---@return integer
function ethereal.benchStack(depth, onTask) end

---Diagnostics: milliseconds for `reads` random reads from a heap table.
---@param kilobytes integer
---@param reads integer
---@return integer
function ethereal.benchMemory(kilobytes, reads) end

---Diagnostics: perft on the game's own stack (small depths only).
---@param fen string
---@param depth integer
---@return integer
function ethereal.perftHere(fen, depth) end

---The legal moves after playing `moves` from `fen`, space-separated
---("e2e4 g1f3"; "" if there are none). Promotions are listed once, as a
---queen. nil if a move in the list isn't legal. Needs ethereal.init.
---@param fen string
---@param moves string
---@return string?
function ethereal.legalMoves(fen, moves) end
