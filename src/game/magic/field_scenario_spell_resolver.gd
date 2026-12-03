## Resolves field and scenario spell effects outside combat targeting flow.

class_name FieldScenarioSpellResolver
extends SpellResolutionSupport


class NoncombatEffectRoll:
	extends RefCounted

	var damage: int
	var saved: bool
	var terminal_resolution: SpellResolution

	func _init(next_damage: int, did_save: bool = false, terminal: SpellResolution = null) -> void:
		damage = next_damage
		saved = did_save
		terminal_resolution = terminal

func resolve_field_spell(caster: CharacterState, targets: Array[CharacterState], spell: SpellDefinition, power_level: int, rng: RealmzRng, castes: Array[CasteDefinition] = [], races: Array[RaceDefinition] = [], spend_spell_points: bool = true, allow_empty: bool = false, item_definitions: Array[ItemDefinition] = [], ally_targets: Array[MonsterState] = [], ally_definitions: Array[MonsterDefinition] = [], definitions: Dictionary = {}) -> GroupSpellResolution:
	if caster == null or spell == null or rng == null or power_level < 1 or ally_targets.size() != ally_definitions.size() or not allow_empty and targets.is_empty() and ally_targets.is_empty():
		return null
	if not castes.is_empty() and castes.size() != targets.size() or not races.is_empty() and races.size() != targets.size():
		return null
	for target: CharacterState in targets:
		if target == null:
			return null
	for index: int in ally_targets.size():
		if ally_targets[index] == null or ally_definitions[index] == null:
			return null
	var spell_cost := absi(spell.cost * power_level)
	if spend_spell_points and caster.spell_points < spell_cost:
		return GroupSpellResolution.new(false, spell_cost, 0, 0)
	if spend_spell_points:
		caster.spell_points -= spell_cost
	else:
		spell_cost = 0
	var tag_prefix := "field-spell.%d" % spell.classic_id
	var duration := _scaled_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, StringName("%s.duration" % tag_prefix))
	var damage := _scaled_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, StringName("%s.damage" % tag_prefix))
	var result := GroupSpellResolution.new(true, spell_cost, duration, damage)
	for index: int in targets.size():
		var target := targets[index]
		var caste: CasteDefinition = null if castes.is_empty() else castes[index]
		var race: RaceDefinition = null if races.is_empty() else races[index]
		var resolution := _resolve_noncombat_character_effect(target, spell, power_level, 0, false, rng, caste, race, duration, damage, "%s.%s" % [tag_prefix, target.id], item_definitions, definitions)
		result.append_target(target.id, &"character", resolution)
	for index: int in ally_targets.size():
		var ally_resolution := _resolve_character_spell_monster_target(caster, ally_targets[index], ally_definitions[index], spell, power_level, 0, damage, duration, 0, rng, null, 0, false, true, definitions)
		result.append_target(ally_targets[index].id, &"monster", ally_resolution)
	return result


func resolve_scenario_empty_spell(party: PartyState, spell: SpellDefinition, power_level: int, rng: RealmzRng) -> GroupSpellResolution:
	if party == null or spell == null or rng == null:
		return null
	var special := absi(spell.special)
	# These branches read an active native actor/destination even with no picks.
	if special in [56, 58] or spell.spell_class == 9:
		var failure := GroupSpellResolution.new(false, 0, 0, 0)
		failure.error_code = &"unavailable_scenario_spell_context"
		failure.error_message = "This unpicked scenario spell requires an explicit native combat source or destination."
		return failure
	if spell.target_type == 7 and special != 50 and special != 68 and special >= party.conditions.size():
		return null
	var duration := _classic_scenario_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, &"scenario-empty.duration")
	var damage := _classic_scenario_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, &"scenario-empty.damage")
	if special == 68:
		party.fatigue = 4
	elif spell.target_type == 7:
		var index := ConditionRules.PARTY_TORCH_LIT if special == 50 else special
		if special == 50:
			if power_level * 30 > party.conditions.value(index):
				party.conditions.set_value(index, RealmzArithmetic.new().signed_16(power_level * 30 - 1))
		elif duration > party.conditions.value(index):
			party.conditions.set_value(index, duration)
	elif special == 66 and spell.size == 0:
		rng.draw(5, &"scenario-empty.attribute")
	return GroupSpellResolution.new(true, 0, duration, damage)


func _classic_scenario_roll(low: int, high: int, power_low: int, power_high: int, power: int, rng: RealmzRng, tag: StringName) -> int:
	var value := rng.draw_between_classic(low, high, tag)
	if power_low != 0:
		for index: int in maxi(0, power):
			value = RealmzArithmetic.new().signed_16(value + rng.draw_between_classic(power_low, power_high, StringName("%s.power.%d" % [tag, index])))
	return value


func resolve_scenario_spell(target: CharacterState, spell: SpellDefinition, power_level: int, extra_save_adjust: int, force_affect: bool, rng: RealmzRng, caste: CasteDefinition = null, race: RaceDefinition = null, definitions: Dictionary = {}) -> SpellResolution:
	if target == null or spell == null or rng == null or power_level < 0:
		return null
	var tag_prefix := "scenario-spell.%d.%s" % [spell.classic_id, target.id]
	var duration := _scaled_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, StringName("%s.duration" % tag_prefix))
	var damage := _scaled_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, StringName("%s.damage" % tag_prefix))
	return _resolve_noncombat_character_effect(target, spell, power_level, extra_save_adjust, force_affect, rng, caste, race, duration, damage, tag_prefix, [], definitions)


func resolve_scenario_group_spell(targets: Array[CharacterState], spell: SpellDefinition, power_level: int, extra_save_adjust: int, force_affect: bool, rng: RealmzRng, castes: Array[CasteDefinition] = [], races: Array[RaceDefinition] = [], definitions: Dictionary = {}) -> GroupSpellResolution:
	if spell == null or rng == null or power_level < 0 or targets.is_empty() or not castes.is_empty() and castes.size() != targets.size() or not races.is_empty() and races.size() != targets.size():
		return null
	for target: CharacterState in targets:
		if target == null:
			return null
	var tag_prefix := "scenario-group-spell.%d" % spell.classic_id
	var duration := _scaled_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, StringName("%s.duration" % tag_prefix))
	var damage := _scaled_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, StringName("%s.damage" % tag_prefix))
	var result := GroupSpellResolution.new(true, 0, duration, damage)
	for index: int in targets.size():
		var target := targets[index]
		var caste: CasteDefinition = null if castes.is_empty() else castes[index]
		var race: RaceDefinition = null if races.is_empty() else races[index]
		result.append_target(target.id, &"character", _resolve_noncombat_character_effect(target, spell, power_level, extra_save_adjust, force_affect, rng, caste, race, duration, damage, "%s.%s" % [tag_prefix, target.id], [], definitions))
	return result


func _resolve_noncombat_character_effect(target: CharacterState, spell: SpellDefinition, power_level: int, extra_save_adjust: int, force_affect: bool, rng: RealmzRng, caste: CasteDefinition, race: RaceDefinition, duration: int, damage: int, tag_prefix: String, item_definitions: Array[ItemDefinition] = [], definitions: Dictionary = {}) -> SpellResolution:
	var special := absi(spell.special)
	if special == 62:
		return _remove_curse_character(target, 0, duration, item_definitions, race)
	var roll := _apply_noncombat_save_and_protection(target, spell, power_level, extra_save_adjust, force_affect, rng, duration, damage, tag_prefix, definitions)
	if roll.terminal_resolution != null:
		return roll.terminal_resolution
	damage = roll.damage
	_apply_noncombat_condition(target, spell, duration)
	damage = _apply_noncombat_special(target, spell, caste, rng, tag_prefix, duration, damage, definitions)
	var aging := _resolve_noncombat_aging(target, spell, power_level, duration, race, caste, rng, tag_prefix)
	_apply_noncombat_health(target, damage, definitions)
	var result := SpellResolution.new(true, false, roll.saved, 0, damage, duration, target.current_health <= -10)
	result.cleared_condition = condition_cure_index(spell) if special > 99 else -1
	result.aging = aging
	return result


func _apply_noncombat_save_and_protection(target: CharacterState, spell: SpellDefinition, power_level: int, extra_save_adjust: int, force_affect: bool, rng: RealmzRng, duration: int, damage: int, tag_prefix: String, definitions: Dictionary = {}) -> NoncombatEffectRoll:
	var damage_type := absi(spell.damage_type)
	var saved := false
	if damage_type > 0 and damage_type < 8 and not force_affect and spell.cannot < 2:
		var save_target := ActorEffectiveState.character_save(target, damage_type, definitions) + power_level * (spell.save_adjust + extra_save_adjust) + spell.save_bonus
		saved = rng.draw(100, StringName("%s.save" % tag_prefix)) <= save_target
		if saved:
			if damage == 0:
				return NoncombatEffectRoll.new(0, true, SpellResolution.new(true, false, true, 0, 0, duration))
			damage /= 2
	if damage != 0 and damage_type > 0 and damage_type <= 6 and ActorEffectiveState.has_character_condition(target, ConditionRules.FIRE_PROTECTION + damage_type - 1, definitions):
		damage /= 2
	return NoncombatEffectRoll.new(damage, saved)


func _apply_noncombat_condition(target: CharacterState, spell: SpellDefinition, duration: int) -> void:
	var special := absi(spell.special)
	if special > 0 and special < 41:
		var condition_index := special - 1
		var current_condition := target.conditions.value(condition_index)
		if current_condition > -1 and current_condition + duration < 100:
			target.conditions.add(condition_index, duration)
	elif special > 99:
		var cured_condition := condition_cure_index(spell)
		if cured_condition >= 0:
			target.conditions.set_value(cured_condition, 0)


func _apply_noncombat_special(target: CharacterState, spell: SpellDefinition, caste: CasteDefinition, rng: RealmzRng, tag_prefix: String, duration: int, damage: int, definitions: Dictionary = {}) -> int:
	var special := absi(spell.special)
	if special == 28:
		damage = duration
	match special:
		2:
			target.movement = 0
		3, 7:
			target.movement /= 2
		10:
			if ActorEffectiveState.character_condition_value(target, ConditionRules.ANIMATED, definitions) < 0:
				target.conditions.set_value(ConditionRules.POISONED, 0)
		26:
			if target.current_health < -9:
				target.conditions.set_value(ConditionRules.ANIMATED, -1)
			target.current_health = int(float(ActorEffectiveState.character_stat(target, &"maximum_health", definitions)) / 4.0)
		27, 49:
			damage = 10 + target.current_health
			if special == 27:
				target.conditions.set_value(ConditionRules.TURNED_TO_STONE, -1)
		48:
			for item: ItemInstance in target.inventory():
				item.identified = true
		57:
			damage = -damage
		59:
			target.spell_points = mini(ActorEffectiveState.character_stat(target, &"maximum_spell_points", definitions), target.spell_points + damage)
			damage = 0
		60:
			target.spell_points = maxi(0, target.spell_points - damage)
			damage = 0
		61:
			target.conditions.clear_positive()
		64:
			if not ActorEffectiveState.has_character_condition(target, ConditionRules.TURNED_TO_STONE, definitions) and (target.current_health < -9 or ActorEffectiveState.has_character_condition(target, ConditionRules.ANIMATED, definitions)):
				target.conditions.set_value(ConditionRules.ANIMATED, 0)
				target.current_health = -9
		66:
			_apply_attribute_increase(target, spell.size, caste, rng, tag_prefix)
	return damage


func _resolve_noncombat_aging(target: CharacterState, spell: SpellDefinition, power_level: int, duration: int, race: RaceDefinition, caste: CasteDefinition, rng: RealmzRng, tag_prefix: String) -> CharacterAgingResult:
	var special := absi(spell.special)
	if race != null and caste != null and special in [24, 91]:
		var age_percent_months := power_level * 30 if special == 24 else duration * 30
		var added_days := int(float(race.max_age) * 0.01 * float(age_percent_months))
		return _characters.advance_age_days(target, race, caste, added_days)
	elif race != null and caste != null and special == 92:
		var youth_months := duration * 30
		var removed_days := int(float(race.max_age) * 0.01 * float(youth_months))
		var next_age := maxi(3_650, target.age_days - removed_days)
		var stamina_loss := rng.draw(3, StringName("%s.youth-stamina" % tag_prefix))
		target.maximum_health = maxi(1, target.maximum_health - stamina_loss)
		target.current_health = maxi(1, target.current_health - stamina_loss)
		return _characters.advance_age_days(target, race, caste, next_age - target.age_days)
	return null


func _apply_noncombat_health(target: CharacterState, damage: int, definitions: Dictionary = {}) -> void:
	if damage < 0:
		target.current_health = mini(ActorEffectiveState.character_stat(target, &"maximum_health", definitions), target.current_health - damage)
	elif damage > 0 and target.current_health >= 0 and target.current_health > -10:
		target.current_health -= damage
