-- fire_sword.lua — Diamond Sword ignition
--
-- A player at or above the configured XP level (default 125) who hits a
-- monster while wielding a diamond sword sets that monster on fire. Every
-- qualifying hit starts (or restarts) the burn, so a single hit is enough.
--
-- Hook: mcl_mobs.mob_class.check_for_death, the same entry point that
-- monster_slayer.lua uses. It runs on every damage event; a "fresh player
-- hit" is detected from last_player_hit_name / last_player_hit_time, which
-- mcl_mobs sets before check_for_death runs.
--
-- Monster Slayer interplay: the ignited mob remembers who lit it
-- (_awards_burn_by / _awards_burn_until) so monster_slayer.lua can still
-- credit a kill when the fire finishes the mob after its 5 second window.
--
-- Settings:
--   awards_mcl.fire_sword            bool  master switch (default true)
--   awards_mcl.fire_sword_min_level  int   minimum XP level (default 125)
--   awards_mcl.fire_sword_burn_time  int   burn seconds per hit (default 5)

local modname = core.get_current_modname()
local S = core.get_translator and core.get_translator(modname) or function(s) return s end

awards_mcl.fire_sword = {}

local fs = awards_mcl.fire_sword

local DEFAULT_MIN_LEVEL = 125
local DEFAULT_BURN_TIME = 5

-- Swords that ignite monsters. Mineclonia swaps an enchanted tool to an
-- "_enchanted" item name, so both variants are listed. Add
-- "mcl_tools:sword_netherite" (and its "_enchanted" twin) here to extend.
fs.swords = {
	["mcl_tools:sword_diamond"] = true,
	["mcl_tools:sword_diamond_enchanted"] = true,
}

-- Which hook got installed ("check_for_death" or nil), shown by /firesword.
fs.hook = nil

-- ---------------------------------------------------------------------------
-- Settings (read on use, so a changed value applies without restarting)
-- ---------------------------------------------------------------------------

local function is_enabled()
	return core.settings:get_bool("awards_mcl.fire_sword", true)
end

local function min_level()
	return tonumber(core.settings:get("awards_mcl.fire_sword_min_level")) or DEFAULT_MIN_LEVEL
end

local function burn_time()
	return tonumber(core.settings:get("awards_mcl.fire_sword_burn_time")) or DEFAULT_BURN_TIME
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

-- True when this player currently meets every requirement: feature enabled,
-- level high enough and a qualifying sword in hand.
function fs.player_qualifies(player)
	if not is_enabled() then
		return false
	end
	local held = player:get_wielded_item():get_name()
	if not fs.swords[held] then
		return false
	end
	local ok, level = pcall(mcl_experience.get_level, player)
	return ok and type(level) == "number" and level >= min_level()
end

-- Set one monster on fire on behalf of a player. Returns true when ignited.
function fs.ignite(mob, player)
	if not mob or mob.dead or mob.type ~= "monster" then
		return false
	end
	if mob.fire_resistant then
		return false
	end
	local obj = mob.object
	if not obj or not obj:get_pos() then
		return false
	end
	if not fs.player_qualifies(player) then
		return false
	end

	local seconds = burn_time()
	mcl_burning.set_on_fire(obj, seconds)

	-- Remember the igniter so Monster Slayer can credit a death by fire.
	mob._awards_burn_by = player:get_player_name()
	mob._awards_burn_until = core.get_gametime() + seconds + 2
	return true
end

-- ---------------------------------------------------------------------------
-- Hook
-- ---------------------------------------------------------------------------

-- The player who hit this mob within the last second (nil if none).
local function recent_hitter(mob)
	local pname = mob.last_player_hit_name
	local t = mob.last_player_hit_time
	if not pname or not t or core.get_gametime() - t > 1 then
		return nil
	end
	return core.get_player_by_name(pname)
end

core.register_on_mods_loaded(function()
	if not (core.global_exists("mcl_mobs") and mcl_mobs.mob_class
			and mcl_mobs.mob_class.check_for_death) then
		core.log("warning", "[awards_mcl] mcl_mobs not found — Fire Sword disabled")
		return
	end
	if not (core.global_exists("mcl_burning") and mcl_burning.set_on_fire) then
		core.log("warning", "[awards_mcl] mcl_burning.set_on_fire not found — Fire Sword disabled")
		return
	end

	local mob_class = mcl_mobs.mob_class
	local orig_check_for_death = mob_class.check_for_death

	mob_class.check_for_death = function(self, ...)
		local result = orig_check_for_death(self, ...)
		-- Only ignite mobs that survived this damage event. The flag guards
		-- against re-entry if igniting ever triggers another damage event.
		if not self.dead and not self._awards_igniting then
			local hitter = recent_hitter(self)
			if hitter then
				self._awards_igniting = true
				local ok, err = pcall(fs.ignite, self, hitter)
				self._awards_igniting = nil
				if not ok then
					core.log("warning", "[awards_mcl] Fire Sword error: " .. tostring(err))
				end
			end
		end
		return result
	end

	fs.hook = "check_for_death"
	core.log("action", "[awards_mcl] Fire Sword hook installed (check_for_death)")
end)

-- ---------------------------------------------------------------------------
-- Chat command: quick status check (also handy for testing)
-- ---------------------------------------------------------------------------

core.register_chatcommand("firesword", {
	description = S("Show whether your sword currently ignites monsters"),
	func = function(name)
		local player = core.get_player_by_name(name)
		if not player then
			return false, S("You must be online.")
		end
		local ok, level = pcall(mcl_experience.get_level, player)
		if not ok or type(level) ~= "number" then
			level = 0
		end
		local held = player:get_wielded_item():get_name()
		if held == "" then
			held = "-"
		end
		local lines = {
			S("Fire Sword: @1", is_enabled() and S("enabled") or S("disabled")),
			S("Level: @1 (needs @2)", level, min_level()),
			S("Wielding: @1", held),
			S("Active right now: @1", fs.player_qualifies(player) and S("yes") or S("no")),
			S("Hook: @1", fs.hook or S("not installed")),
		}
		return true, table.concat(lines, "\n")
	end,
})
