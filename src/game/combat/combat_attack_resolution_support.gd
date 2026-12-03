## Shares source-backed monster saving-throw calculations between attack resolvers.

class_name CombatAttackResolutionSupport
extends RefCounted


static func _monster_save_chance(monster: MonsterState, definition: MonsterDefinition, save_index: int, definitions: Dictionary = {}) -> int:
	if save_index == 7:
		var total := 0
		for index: int in 6:
			total += ActorEffectiveState.monster_save(monster, index, definition, definitions)
		return int(float(total) / 6.0)
	return ActorEffectiveState.monster_save(monster, save_index - 1, definition, definitions) if save_index > 0 else 0


static func _monster_saved(_monster: MonsterState, definition: MonsterDefinition, save_index: int, roll: int, chance: int) -> bool:
	if save_index < 6 and definition.spell_immune(save_index):
		return true
	if save_index > 0 and roll <= chance:
		return true
	return definition.type_flag(1) and save_index in [0, 4, 5]


func _roll_weapon_condition_monster(weapon: ItemDefinition, defender: MonsterState, defender_definition: MonsterDefinition, rng: RealmzRng, definitions: Dictionary = {}) -> Dictionary:
	if weapon == null or weapon.special_1 != -10:
		return {}
	var result := {"index": weapon.special_3 - 20, "amount": weapon.special_5, "applies": false}
	match weapon.special_2:
		1:
			var roll := rng.draw(100, &"combat.attack.weapon-condition-save")
			var chance := _monster_save_chance(defender, defender_definition, weapon.special_4, definitions)
			result["saveIndex"] = weapon.special_4
			result["saveChance"] = chance
			result["saveRoll"] = roll
			result["applies"] = not _monster_saved(defender, defender_definition, weapon.special_4, roll, chance)
		2:
			var roll := rng.draw(100, &"combat.attack.weapon-condition-chance")
			result["chance"] = weapon.special_4
			result["roll"] = roll
			result["applies"] = roll <= weapon.special_4
		_:
			result["applies"] = true
	return result


static func _roll_weapon_condition_character(weapon: ItemDefinition, defender: CharacterState, rng: RealmzRng, definitions: Dictionary = {}) -> Dictionary:
	if weapon == null or weapon.special_1 != -10:
		return {}
	var result := {"index": weapon.special_3 - 20, "amount": weapon.special_5, "applies": false}
	match weapon.special_2:
		1:
			var roll := rng.draw(100, &"combat.attack.weapon-condition-save")
			var save_chance := ActorEffectiveState.character_save(defender, weapon.special_4, definitions)
			result["saveIndex"] = weapon.special_4
			result["saveChance"] = save_chance
			result["saveRoll"] = roll
			result["applies"] = roll > save_chance
		2:
			var roll := rng.draw(100, &"combat.attack.weapon-condition-chance")
			result["chance"] = weapon.special_4
			result["roll"] = roll
			result["applies"] = roll <= weapon.special_4
		_:
			result["applies"] = true
	return result


static func _apply_weapon_condition_monster(defender: MonsterState, condition_roll: Dictionary, resolution: AttackResolution) -> void:
	if condition_roll.is_empty() or not condition_roll.get("applies", false):
		return
	var index := int(condition_roll["index"])
	resolution.weapon_condition_index = index
	resolution.weapon_condition_before = defender.conditions.value(index)
	resolution.weapon_condition_after = resolution.weapon_condition_before
	if resolution.weapon_condition_before > -1:
		resolution.weapon_condition_after += int(condition_roll["amount"])
		defender.conditions.set_value(index, resolution.weapon_condition_after)


static func _apply_weapon_condition_character(defender: CharacterState, condition_roll: Dictionary, resolution: AttackResolution) -> void:
	_record_weapon_condition_character(defender, condition_roll, resolution)
	if resolution.weapon_condition_index >= 0:
		defender.conditions.set_value(resolution.weapon_condition_index, resolution.weapon_condition_after)


static func _record_weapon_condition_character(defender: CharacterState, condition_roll: Dictionary, resolution: AttackResolution) -> void:
	if condition_roll.is_empty() or not condition_roll.get("applies", false):
		return
	var index := int(condition_roll["index"])
	resolution.weapon_condition_index = index
	resolution.weapon_condition_before = defender.conditions.value(index)
	resolution.weapon_condition_after = resolution.weapon_condition_before
	if resolution.weapon_condition_before > -1:
		resolution.weapon_condition_after += int(condition_roll["amount"])


func _roll_weapon_elements_monster(weapon: ItemDefinition, defender: MonsterState, defender_definition: MonsterDefinition, rng: RealmzRng, effects: Array[Dictionary], definitions: Dictionary = {}) -> int:
	var total := 0
	var ranges: Array[int] = [weapon.heat, weapon.cold, weapon.electric]
	var names: Array[StringName] = [&"fire", &"cold", &"electrical"]
	var save_indexes: Array[int] = [1, 2, 3]
	var conditions: Array[int] = [ConditionRules.FIRE_PROTECTION, ConditionRules.COLD_PROTECTION, ConditionRules.ELECTRICAL_PROTECTION]
	for index: int in 3:
		if ranges[index] == 0 or defender_definition.spell_immune(save_indexes[index]):
			continue
		var rolled := rng.draw(ranges[index], StringName("combat.attack.weapon-%s" % names[index]))
		var effective := rolled
		var protected := ActorEffectiveState.has_monster_condition(defender, conditions[index], definitions)
		if protected:
			effective = int(float(effective) / 2.0)
		var save_roll := rng.draw(100, StringName("combat.attack.weapon-%s-save" % names[index]))
		var save_chance := _monster_save_chance(defender, defender_definition, save_indexes[index], definitions)
		var saved := _monster_saved(defender, defender_definition, save_indexes[index], save_roll, save_chance)
		if saved:
			effective = int(float(effective) / 2.0)
		effects.append({"element": String(names[index]), "rolled": rolled, "saveIndex": save_indexes[index], "saveChance": save_chance, "saveRoll": save_roll, "saved": saved, "protected": protected, "amount": effective})
		total += effective
	return total


static func _roll_weapon_elements_character(weapon: ItemDefinition, defender: CharacterState, rng: RealmzRng, effects: Array[Dictionary], definitions: Dictionary = {}) -> int:
	var total := 0
	var ranges: Array[int] = [weapon.heat, weapon.cold, weapon.electric]
	var names: Array[StringName] = [&"fire", &"cold", &"electrical"]
	var save_indexes: Array[int] = [1, 2, 3]
	var conditions: Array[int] = [ConditionRules.FIRE_PROTECTION, ConditionRules.COLD_PROTECTION, ConditionRules.ELECTRICAL_PROTECTION]
	for index: int in 3:
		if ranges[index] == 0:
			continue
		var rolled := rng.draw(ranges[index], StringName("combat.attack.weapon-%s" % names[index]))
		var save_roll := rng.draw(100, StringName("combat.attack.weapon-%s-save" % names[index]))
		var save_chance := ActorEffectiveState.character_save(defender, save_indexes[index], definitions)
		var saved := save_roll <= save_chance
		var effective := int(float(rolled) / 2.0) if saved else rolled
		var protected := ActorEffectiveState.has_character_condition(defender, conditions[index], definitions)
		if protected:
			effective = int(float(effective) / 2.0)
		effects.append({"element": String(names[index]), "rolled": rolled, "saveIndex": save_indexes[index], "saveChance": save_chance, "saveRoll": save_roll, "saved": saved, "protected": protected, "amount": effective})
		total += effective
	return total


static func _before_attack_hook(hook_context: RuleHookContext, attacker_handle: String, target_handle: String, weapon: ItemDefinition, is_missile: bool, to_hit_bonus: int, rng: RealmzRng) -> Dictionary:
	if hook_context == null:
		return {"toHitDelta": 0, "cancel": false}
	return hook_context.hooks.on_before_attack(hook_context.state, hook_context.content, attacker_handle, target_handle, weapon.id if weapon != null else "", is_missile, to_hit_bonus, rng, hook_context.events)


static func _hook_to_hit_delta(pre_attack: Dictionary) -> int:
	var val: Variant = pre_attack.get("toHitDelta", 0)
	if val is int:
		var delta: int = val
		return delta
	return 0


static func _before_damage_hook(hook_context: RuleHookContext, source_handle: String, target_handle: String, amount: int, damage_type: StringName, is_spell: bool, rng: RealmzRng) -> int:
	if hook_context == null or amount <= 0:
		return amount
	return maxi(0, hook_context.hooks.on_before_damage(hook_context.state, hook_context.content, source_handle, target_handle, amount, damage_type, is_spell, rng, hook_context.events))


static func _after_damage_hook(hook_context: RuleHookContext, source_handle: String, target_handle: String, amount_applied: int, damage_type: StringName, downed: bool, rng: RealmzRng) -> void:
	if hook_context == null or (amount_applied <= 0 and not downed):
		return
	hook_context.hooks.on_after_damage(hook_context.state, hook_context.content, source_handle, target_handle, amount_applied, damage_type, downed, rng, hook_context.events)
