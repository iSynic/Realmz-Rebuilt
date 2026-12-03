## Resolves monster-cast combat spells and targeting sequences.

class_name MonsterSpellResolver
extends SpellResolutionSupport

func resolve_monster_targeted_spell(caster: MonsterState, caster_definition: MonsterDefinition, selection: SpellTargetSelection, spell: SpellDefinition, power_level: int, cast_level: int, rng: RealmzRng, polymorph_context: MonsterPolymorphContext = null, definitions: Dictionary = {}) -> GroupSpellResolution:
	if caster == null or caster_definition == null or not _selection_is_valid(selection) or spell == null or rng == null or power_level < 1:
		return null
	var spell_cost := spell.cost * power_level
	if spell_cost < 0 or caster.spell_points < spell_cost:
		return GroupSpellResolution.new(false, maxi(0, spell_cost), 0, 0)
	caster.spell_points -= spell_cost
	var effective := selection if is_condition_cure_spell(spell) else _reflect_to_monster_caster(caster, caster_definition, selection, rng, &"magic.monster-spell.reflect", definitions)
	var duration := _scaled_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, &"magic.monster-spell.duration")
	var damage := _scaled_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, &"magic.monster-spell.damage")
	var result := GroupSpellResolution.new(true, spell_cost, duration, damage)
	if not effective.reflected and effective.kind == &"monster" and ActorEffectiveState.monster_stat(effective.monster, &"magic_resistance", definitions) > 100:
		return result
	var resolution := _resolve_monster_selection(caster, effective, spell, power_level, cast_level, damage, duration, spell_cost, rng, &"magic.monster-spell.damage-save", polymorph_context, definitions)
	result.append_target(effective.id, effective.kind, resolution, effective.original_target_id, effective.reflected)
	if not result.cast and not result.error_code.is_empty():
		return result
	return result


func resolve_monster_group_spell(caster: MonsterState, caster_definition: MonsterDefinition, selections: Array[SpellTargetSelection], spell: SpellDefinition, power_level: int, cast_level: int, rng: RealmzRng, allow_empty: bool = false, spend_spell_points: bool = true, polymorph_context: MonsterPolymorphContext = null, allow_area_reflection: bool = false, definitions: Dictionary = {}) -> GroupSpellResolution:
	if caster == null or caster_definition == null or spell == null or rng == null or power_level < 1 or not allow_empty and selections.is_empty():
		return null
	for selection: SpellTargetSelection in selections:
		if not _selection_is_valid(selection):
			return null
	var spell_cost := spell.cost * power_level
	if spell_cost < 0 or spend_spell_points and caster.spell_points < spell_cost:
		return GroupSpellResolution.new(false, maxi(0, spell_cost), 0, 0)
	if spend_spell_points:
		caster.spell_points -= spell_cost
	else:
		spell_cost = 0
	var effective_selections := selections
	if allow_area_reflection and absi(spell.spell_class) != 9:
		effective_selections = _reflect_monster_area_targets(caster, caster_definition, selections, rng, definitions)
	var duration := _scaled_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, &"magic.monster-group.duration")
	var damage := _scaled_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, &"magic.monster-group.damage")
	var result := GroupSpellResolution.new(true, spell_cost, duration, damage)
	for selection: SpellTargetSelection in effective_selections:
		if not selection.reflected and selection.kind == &"monster" and ActorEffectiveState.monster_stat(selection.monster, &"magic_resistance", definitions) > 100:
			continue
		var resolution := _resolve_monster_selection(caster, selection, spell, power_level, cast_level, damage, duration, 0, rng, &"magic.monster-group.damage-save", polymorph_context, definitions)
		result.append_target(selection.id, selection.kind, resolution, selection.original_target_id, selection.reflected)
		if not result.cast and not result.error_code.is_empty():
			return result
	return result


func _reflect_monster_area_targets(caster: MonsterState, caster_definition: MonsterDefinition, selections: Array[SpellTargetSelection], rng: RealmzRng, definitions: Dictionary = {}) -> Array[SpellTargetSelection]:
	var effective_by_id: Dictionary = {}
	for index: int in selections.size():
		var effective := _reflect_to_monster_caster(caster, caster_definition, selections[index], rng, StringName("magic.monster-area.reflect.%d" % index), definitions)
		if not effective_by_id.has(effective.id):
			effective_by_id[effective.id] = effective
	var result: Array[SpellTargetSelection] = []
	for kind: StringName in [&"character", &"monster"]:
		for selection: SpellTargetSelection in effective_by_id.values():
			if selection.kind == kind:
				result.append(selection)
	return result


func resolve_monster_repeated_spell(caster: MonsterState, caster_definition: MonsterDefinition, selections: Array[SpellTargetSelection], spell: SpellDefinition, power_level: int, cast_level: int, rng: RealmzRng, before_selection: Callable = Callable(), spend_spell_points: bool = true, allow_empty: bool = false, definitions: Dictionary = {}) -> RepeatedSpellResolution:
	if caster == null or caster_definition == null or spell == null or rng == null or power_level < 1 or (not allow_empty and selections.is_empty()) or selections.size() > power_level:
		return null
	return _resolve_monster_selection_sequence(caster, caster_definition, selections, spell, power_level, cast_level, rng, true, &"magic.monster-repeated", before_selection, spend_spell_points, definitions)


func resolve_monster_ray_spell(caster: MonsterState, caster_definition: MonsterDefinition, selections: Array[SpellTargetSelection], spell: SpellDefinition, power_level: int, cast_level: int, rng: RealmzRng, definitions: Dictionary = {}) -> RepeatedSpellResolution:
	if caster == null or caster_definition == null or spell == null or rng == null or power_level < 1 or selections.is_empty():
		return null
	return _resolve_monster_selection_sequence(caster, caster_definition, selections, spell, power_level, cast_level, rng, false, &"magic.monster-ray", Callable(), true, definitions)


func _resolve_monster_selection_sequence(caster: MonsterState, caster_definition: MonsterDefinition, selections: Array[SpellTargetSelection], spell: SpellDefinition, power_level: int, cast_level: int, rng: RealmzRng, allow_reflection: bool, rng_tag: StringName, before_selection: Callable = Callable(), spend_spell_points: bool = true, definitions: Dictionary = {}) -> RepeatedSpellResolution:
	for selection: SpellTargetSelection in selections:
		if not _selection_is_valid(selection):
			return null
	var spell_cost := spell.cost * power_level
	if spend_spell_points and (spell_cost < 0 or caster.spell_points < spell_cost):
		return RepeatedSpellResolution.new(false, maxi(0, spell_cost), selections.size())
	if spend_spell_points:
		caster.spell_points -= spell_cost
	else:
		spell_cost = 0
	var result := RepeatedSpellResolution.new(true, spell_cost, selections.size())
	for index: int in selections.size():
		if before_selection.is_valid():
			before_selection.call(index)
		var selection := selections[index]
		if allow_reflection and not is_condition_cure_spell(spell):
			selection = _reflect_to_monster_caster(caster, caster_definition, selection, rng, StringName("%s.reflect.%d" % [rng_tag, index]), definitions)
		var duration := _scaled_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, StringName("%s.duration.%d" % [rng_tag, index]))
		var damage := _scaled_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, StringName("%s.damage.%d" % [rng_tag, index]))
		if not selection.reflected and selection.kind == &"monster" and ActorEffectiveState.monster_stat(selection.monster, &"magic_resistance", definitions) > 100:
			result.exclude_target(selection.original_target_id)
			continue
		var save_tag := StringName("%s.damage-save.%d" % [rng_tag, index])
		var resolution := _resolve_monster_selection(caster, selection, spell, power_level, cast_level, damage, duration, 0, rng, save_tag, null, definitions)
		result.append_target(selection.id, selection.kind, resolution, selection.original_target_id, selection.reflected)
		if not result.cast and not result.error_code.is_empty():
			return result
	return result
