
-- I like to keep my settings keys global and descriptive.
SettingKeys = {
	difficulty = "difficulty",
	isUserWhite = "isUserWhite",
	twoPlayer = "twoPlayer",
	timeControl = "timeControl",
	learningMode = "learningMode",
}

local store = playdate.datastore
local DEBUG <const> = false

---User settings on disk (settings.json), with defaults.
---@class Settings
---@field defaults table<string, any>
---@field settings table<string, any>

class("Settings").extends()

---@param default_settings table<string, any>?
function Settings:init(default_settings)
	Settings.super.init(self)
	self.defaults = default_settings or {}
	self.settings = nil
	self:load()
end

---@param k string one of SettingKeys
---@param v any
function Settings:set(k, v)
	self.settings[k] = v
end

---@param k string one of SettingKeys
---@return any
function Settings:get(k)
	return self.settings[k]
end

function Settings:delete()
	store.delete("settings")
end

function Settings:save()
	printDebug("Settings: saved", DEBUG)
	store.write(self.settings, "settings", true)
end

function Settings:load()
	self.settings = table.deepcopy(self.defaults)
	local current_settings = store.read("settings") or {}
	for k, v in pairs(current_settings) do
		printDebug("Settings: setting "..k.."="..tostring(v), DEBUG)
		self.settings[k] = v
	end
	printDebug("Settings: loaded settings", DEBUG)
end

