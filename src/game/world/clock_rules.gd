## Implements deterministic clock and fatigue rules without platform dependencies.

class_name ClockRules
extends RefCounted

var _conditions: ConditionRules
var _characters: CharacterRules
var _inventory: InventoryRules
var _status_effects: StatusEffectRules


func _init(condition_rules: ConditionRules, character_rules: CharacterRules, inventory_rules: InventoryRules, status_effect_rules: StatusEffectRules = null) -> void:
	_conditions = condition_rules
	_characters = character_rules
	_inventory = inventory_rules
	_status_effects = status_effect_rules if status_effect_rules != null else StatusEffectRules.new()


func change_fatigue(party: PartyState, amount: int) -> int:
	party.fatigue = clampi(party.fatigue + amount, 4, 135)
	return party.fatigue


func advance_minutes(state: GameState, content: RealmzContent, minutes: int, condition_ticks: int = 0) -> ClockMutationResult:
	var result := ClockMutationResult.new()
	var elapsed := maxi(0, minutes)
	var previous_day := state.clock.day()
	if not state.clock.advance_minutes(elapsed):
		result.events.append(DomainEvent.new(&"classic_clock_overflow_skipped", {"operation": "elapsed-minutes"}))
		return result
	var events := result.events
	events.append(DomainEvent.new(&"time_advanced", {"minutes": elapsed, "day": state.clock.day(), "hour": state.clock.hour(), "minute": state.clock.minute()}))
	for day_index: int in state.clock.day() - previous_day:
		events.append_array(_advance_age_day(state.party, content, result))
	var definitions: Dictionary = content.status_effects if content != null else {}
	for tick: int in condition_ticks:
		events.append_array(_conditions.tick_party(state.party, definitions))
	if elapsed > 0 and content != null:
		_status_effects.tick_exploration_minutes(state, content, elapsed, null, events)
	return result


func advance_classic_field_time(state: GameState, content: RealmzContent, timeclicks: int, minutes_per_timeclick: int, defer_midnight_recovery: bool = false) -> ClockMutationResult:
	var result := ClockMutationResult.new()
	var clicks := maxi(0, timeclicks)
	var scale := clampi(minutes_per_timeclick, 1, 5)
	var events := result.events
	var definitions: Dictionary = content.status_effects if content != null else {}
	for click_index: int in clicks:
		var flags := state.clock.advance_classic_click(scale)
		if flags < 0:
			events.append(DomainEvent.new(&"classic_clock_overflow_skipped", {"operation": "timeclick"}))
			break
		events.append(DomainEvent.new(&"time_advanced", {"minutes": scale, "day": state.clock.day(), "hour": state.clock.hour(), "minute": state.clock.minute(), "midnight": bool(flags & RealmzClock.MIDNIGHT), "classicTimeclick": click_index + 1, "classicTimeclickCount": clicks}))
		if content != null:
			_status_effects.tick_exploration_minutes(state, content, scale, null, events)
		if flags & RealmzClock.HOUR_ADVANCED:
			events.append_array(_conditions.tick_party(state.party, definitions))
			var previous_fatigue := state.party.fatigue
			change_fatigue(state.party, 1)
			events.append(DomainEvent.new(&"fatigue_changed", {"previous": previous_fatigue, "current": state.party.fatigue, "reason": "hour-boundary", "source": "classic"}))
			events.append_array(_restore_spell_points(state.party, definitions))
			if flags & RealmzClock.MIDNIGHT:
				events.append_array(_advance_age_day(state.party, content, result))
			if state.clock.hour() in [0, 12] and not (defer_midnight_recovery and flags & RealmzClock.MIDNIGHT):
				events.append_array(_restore_half_day_health(state.party, content))
	return result


func alter_classic_time(state: GameState, content: RealmzContent, mode: int, days: int, hours: int, minutes: int) -> ClockMutationResult:
	var result := ClockMutationResult.new()
	var flags := state.clock.alter_classic(mode, days, hours, minutes)
	if flags < 0:
		result.events.append(DomainEvent.new(&"classic_clock_overflow_skipped", {"operation": "opcode-63"}))
		return result
	result.scan_timers = bool(flags & RealmzClock.MIDNIGHT)
	result.events.append(DomainEvent.new(&"game_time_changed", {"mode": mode, "day": state.clock.day(), "hour": state.clock.hour(), "minute": state.clock.minute(), "totalMinutes": state.clock.total_minutes(), "timerScan": result.scan_timers, "source": "classic"}))
	if result.scan_timers:
		result.events.append_array(_advance_age_day(state.party, content, result))
	return result


func _advance_age_day(party: PartyState, content: RealmzContent, clock_result: ClockMutationResult) -> Array[DomainEvent]:
	var events: Array[DomainEvent] = []
	for character: CharacterState in party.characters():
		var race := content.characters.race_by_id(character.race_id) if content != null else null
		var caste := content.characters.caste_by_id(character.caste_id) if content != null else null
		if race == null or caste == null: continue
		var aging := _characters.advance_age_days(character, race, caste, 1)
		if aging != null and aging.changed_group():
			var update := aging.update_body(character, race)
			events.append(DomainEvent.new(&"character_age_changed", update.to_data()))
			clock_result.age_updates.append(update)
	return events


func restore_half_day_health(party: PartyState, content: RealmzContent) -> Array[DomainEvent]:
	return _restore_half_day_health(party, content)


func _restore_spell_points(party: PartyState, definitions: Dictionary = {}) -> Array[DomainEvent]:
	var events: Array[DomainEvent] = []
	for character: CharacterState in party.characters():
		var max_sp := ActorEffectiveState.character_stat(character, &"maximum_spell_points", definitions)
		if character.current_health <= 0 or ActorEffectiveState.has_character_condition(character, ConditionRules.ANIMATED, definitions) or character.spell_points >= max_sp:
			continue
		var amount := mini(maxi(1, floori(float(character.level) / 2.0)), max_sp - character.spell_points)
		character.spell_points += amount
		events.append(DomainEvent.new(&"spell_points_recovered", {"characterId": character.id, "amount": amount, "source": "classic-hour"}))
	for ally: MonsterState in party.allies():
		var ally_max_sp := ActorEffectiveState.monster_stat(ally, &"maximum_spell_points", definitions)
		if ally.spell_points >= ally_max_sp:
			continue
		var ally_hd := ActorEffectiveState.monster_stat(ally, &"hit_dice", definitions)
		var amount := mini(maxi(1, floori(float(ally_hd) / 2.0)), ally_max_sp - ally.spell_points)
		ally.spell_points += amount
		events.append(DomainEvent.new(&"ally_spell_points_recovered", {"allyId": ally.id, "amount": amount, "source": "classic-hour"}))
	return events


func _restore_half_day_health(party: PartyState, content: RealmzContent) -> Array[DomainEvent]:
	var events: Array[DomainEvent] = []
	var definitions: Dictionary = content.status_effects if content != null else {}
	for character: CharacterState in party.characters():
		var max_hp := ActorEffectiveState.character_stat(character, &"maximum_health", definitions)
		if character.current_health >= max_hp or character.current_health <= -10:
			continue
		var ration := _consume_iron_ration(party, content)
		var amount := floori(float(character.level) / 3.0)
		if ration.is_empty():
			amount = floori(float(amount) / 2.0)
		amount = maxi(1, amount)
		amount += character.conditions.value(ConditionRules.POISONED)
		if not ration.is_empty():
			events.append(DomainEvent.new(&"rest_ration_consumed", ration))
		if ActorEffectiveState.has_character_condition(character, ConditionRules.TURNED_TO_STONE, definitions):
			continue
		var previous_health := character.current_health
		character.current_health = clampi(character.current_health + amount, -10, max_hp)
		var restored := character.current_health - previous_health
		if restored != 0:
			events.append(DomainEvent.new(&"health_recovered", {"characterId": character.id, "amount": restored, "source": "classic-half-day"}))
	for ally: MonsterState in party.allies():
		var ally_max_hp := ActorEffectiveState.monster_stat(ally, &"maximum_health", definitions)
		if ally.current_health >= ally_max_hp:
			continue
		var previous_health := ally.current_health
		var ally_hd := ActorEffectiveState.monster_stat(ally, &"hit_dice", definitions)
		ally.current_health = mini(ally_max_hp, ally.current_health + floori(float(ally_hd) / 4.0) + 1)
		var restored := ally.current_health - previous_health
		if restored != 0:
			events.append(DomainEvent.new(&"ally_health_recovered", {"allyId": ally.id, "amount": restored, "source": "classic-half-day"}))
	return events


func _consume_iron_ration(party: PartyState, content: RealmzContent) -> Dictionary:
	var definition := content.items.item_by_classic_id(877)
	if definition == null:
		return {}
	for character: CharacterState in party.characters():
		for instance: ItemInstance in character.inventory():
			if instance.definition_id != definition.id or instance.charges <= 0:
				continue
			var instance_id := instance.id
			if not _inventory.use_charge(character, instance_id, definition):
				return {}
			return {"characterId": character.id, "instanceId": instance_id, "itemId": definition.id, "chargesRemaining": maxi(0, instance.charges), "source": "classic-half-day"}
	return {}
