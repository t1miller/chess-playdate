-- HttpTransport: sends HTTP requests with playdate.network, one at a time.
--
-- request() only queues; update() (called every frame from the game loop)
-- starts them. playdate.network.http.new() may pause the game to ask the
-- player for network access, which the system only allows from the update
-- context, never from a button handler.
--
-- onDone(status, body, err): status is the HTTP status (nil if there was no
-- response), body the response text, err "denied" if the player refused
-- network access, or the connection's error text.

import 'online/OnlineConfig'

local net <const> = playdate.network
local now <const> = playdate.getCurrentTimeMilliseconds

---@alias HttpDone fun(status: integer?, body: string, err: string?)

---@class HttpRequest
---@field method string
---@field path string
---@field headers table<string, string>
---@field body string?
---@field onDone HttpDone
---@field timeoutMs integer? longer than OnlineConfig.requestTimeoutMs (requests the server holds open)

---@class HttpTransport
---@field server OnlineServer
---@field queue HttpRequest[]
---@field current table? the request in flight: {request, conn, chunks, startedAt, finished}
---@field wifiRequested boolean
HttpTransport = {}
HttpTransport.__index = HttpTransport

---@param server OnlineServer
---@return HttpTransport
function HttpTransport.new(server)
    local self = setmetatable({}, HttpTransport)
    self.server = server
    self.queue = {}
    self.current = nil
    self.wifiRequested = false
    return self
end

---@param method string "GET" or "POST"
---@param path string e.g. "/games"
---@param headers table<string, string>
---@param body string?
---@param onDone HttpDone
---@param timeoutMs integer? how long to wait (default OnlineConfig.requestTimeoutMs)
function HttpTransport:request(method, path, headers, body, onDone, timeoutMs)
    self.queue[#self.queue + 1] = { method = method, path = path, headers = headers, body = body, onDone = onDone,
        timeoutMs = timeoutMs }
end

-- true while a request is queued or in flight
---@return boolean
function HttpTransport:isBusy()
    return self.current ~= nil or #self.queue > 0
end

-- call every frame, from playdate.update()
function HttpTransport:update()
    local current = self.current
    if current then
        if now() - current.startedAt > (current.request.timeoutMs or OnlineConfig.requestTimeoutMs) then
            self:finish("timed out")
        end
        return
    end
    local request = table.remove(self.queue, 1)
    if request then
        self:start(request)
    end
end

---@param request HttpRequest
function HttpTransport:start(request)
    if not self.wifiRequested then
        -- connecting to the access point can take 10 s; start it now
        self.wifiRequested = true
        net.setEnabled(true, function(err)
            if err then DebugLog.add("wifi: %s", err) end
        end)
    end
    local s = self.server
    local conn = net.http.new(s.host, s.port, s.ssl, OnlineConfig.accessReason)
    if not conn then
        -- the player said no to network access
        request.onDone(nil, "", "denied")
        return
    end
    local current = { request = request, conn = conn, chunks = {}, startedAt = now(), finished = false }
    self.current = current
    conn:setConnectTimeout(10)
    conn:setRequestCallback(function() self:readAvailable(current) end)
    conn:setRequestCompleteCallback(function() self:finish(nil, current) end)
    conn:setConnectionClosedCallback(function() self:finish(nil, current) end)

    local ok, err
    if request.method == "GET" then
        ok, err = conn:get(request.path, request.headers)
    else
        ok, err = conn:query(request.method, request.path, request.headers, request.body or "")
    end
    if not ok then
        self:finish(err or "request failed", current)
    end
end

---@param current table
function HttpTransport:readAvailable(current)
    local n = current.conn:getBytesAvailable()
    if n and n > 0 then
        local data = current.conn:read(n)
        if data then current.chunks[#current.chunks + 1] = data end
    end
end

-- the request is over: complete, closed, failed or timed out
---@param err string?
---@param current table? defaults to the request in flight
function HttpTransport:finish(err, current)
    current = current or self.current
    if current == nil or current.finished then
        return
    end
    current.finished = true
    if self.current == current then
        self.current = nil
    end
    self:readAvailable(current)
    local conn = current.conn
    local status = conn:getResponseStatus()
    local connErr = conn:getError()
    conn:close()
    if status == nil or status == 0 then
        status = nil
        err = err or connErr or "no response"
    end
    current.request.onDone(status, table.concat(current.chunks), err)
end
