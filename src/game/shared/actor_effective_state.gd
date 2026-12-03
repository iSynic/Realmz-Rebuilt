## Evaluates deterministic read-only effective stats, saves, media, spells, attacks, and conditions.

class_name ActorEffectiveState
extends RefCounted

const NO_LAYER2_OVERRIDE := -2_147_483_648


class ResolvedEffect extends RefCounted:
	var instance: ActiveStatusEffect
	var definition: StatusEffectDefinition

	func _init(active_instance: ActiveStatusEffect, resolved_definition: StatusEffectDefinition) -> void:
		instance = active_instance
		definition = resolved_definition


static func character_stat(character: CharacterState, stat_key: StringName, definitions: Dictionary = {}, equipped_items: Array[ItemDefinition] = [], layer2_override: int = NO_LAYER2_OVERRIDE) -> int:
	if character == null:
		return 0
	if character.active_effects.is_empty():
		return _base_character_stat(character, stat_key) if layer2_override == NO_LAYER2_OVERRIDE else layer2_override
	var ordered := _ordered_effects(character.active_effects, definitions)
	var form := _winning_form_overlay(ordered)
	var suppress_equipment := form != null and form.suppress_equipment
	var value := _base_character_stat(character, stat_key)
	if layer2_override != NO_LAYER2_OVERRIDE and not suppress_equipment:
		value = layer2_override
	elif suppress_equipment and not equipped_items.is_empty():
		value = _strip_worn_stat_bonus(value, stat_key, equipped_items)
	if form != null:
		value = _form_stat_override(form, stat_key, value)
	return _apply_stat_modifiers(value, stat_key, ordered)


static func character_save(character: CharacterState, save_index: int, definitions: Dictionary = {}) -> int:
	if character == null:
		return 0
	if character.active_effects.is_empty():
		return character.save_value(save_index)
	var ordered := _ordered_effects(character.active_effects, definitions)
	var form := _winning_form_overlay(ordered)
	var value := character.save_value(save_index)
	if form != null:
		value = _form_save_override(form, save_index, value)
	return _apply_stat_modifiers(value, StringName("save_%d" % save_index), ordered)


static func character_portrait_id(character: CharacterState, definitions: Dictionary = {}) -> String:
	if character == null:
		return ""
	if character.active_effects.is_empty():
		return character.portrait_id
	var form := _winning_form_overlay(_ordered_effects(character.active_effects, definitions))
	return form.portrait_resource if form != null and not form.portrait_resource.is_empty() else character.portrait_id


static func character_combat_icon_id(character: CharacterState, definitions: Dictionary = {}) -> String:
	if character == null:
		return ""
	if character.active_effects.is_empty():
		return character.combat_icon_id
	var form := _winning_form_overlay(_ordered_effects(character.active_effects, definitions))
	return form.combat_icon_resource if form != null and not form.combat_icon_resource.is_empty() else character.combat_icon_id


static func character_known_spells(character: CharacterState, spells: SpellCatalog = null, definitions: Dictionary = {}) -> Array[String]:
	if character == null:
		return []
	if character.active_effects.is_empty():
		return character.known_spells()
	var form := _winning_form_overlay(_ordered_effects(character.active_effects, definitions))
	if form == null or (form.suppressed_spell_schools.is_empty() and form.granted_spells.is_empty()):
		return character.known_spells()
	var result: Array[String] = []
	var seen: Dictionary = {}
	for spell_id: String in character.known_spells():
		if not form.suppressed_spell_schools.is_empty() and spells != null:
			var spell := spells.spell_by_id(spell_id)
			var school := StatusEffectDefinition.spell_school_slug(spell)
			if not school.is_empty() and form.suppressed_spell_schools.has(school):
				continue
		if not seen.has(spell_id):
			seen[spell_id] = true
			result.append(spell_id)
	for granted_id: String in form.granted_spells:
		if not granted_id.is_empty() and not seen.has(granted_id):
			seen[granted_id] = true
			result.append(granted_id)
	return result


static func character_attack_profile(character: CharacterState, equipment: CharacterCombatEquipment = null, definitions: Dictionary = {}) -> ActorAttackProfile:
	if character == null:
		return ActorAttackProfile.new()
	if not character.active_effects.is_empty():
		var ordered := _ordered_effects(character.active_effects, definitions)
		var form := _winning_form_overlay(ordered)
		if form != null and not form.attack_overrides.is_empty():
			return _profile_from_override(form.attack_overrides[0], ordered)
	var attacks := maxi(0, character_stat(character, &"normal_attacks", definitions) + character_stat(character, &"attack_bonus", definitions))
	if equipment != null and equipment.valid and equipment.is_armed() and not is_character_equipment_suppressed(character, definitions):
		var weapon := equipment.melee_weapon
		var sides := maxi(1, weapon.vs_small)
		return ActorAttackProfile.new(weapon.name, weapon.id, attacks, 1, sides, 1, sides, equipment.effective_damage_bonus, 1, &"physical", false)
	var unarmed := maxi(1, character_stat(character, &"hand_to_hand", definitions))
	var bonus := equipment.effective_damage_bonus if equipment != null and equipment.valid else character_stat(character, &"damage_bonus", definitions)
	return ActorAttackProfile.new("Unarmed", "", attacks, 1, unarmed, 1, unarmed, bonus, 1, &"physical", false)


static func is_character_equipment_suppressed(character: CharacterState, definitions: Dictionary = {}) -> bool:
	if character == null or character.active_effects.is_empty():
		return false
	var form := _winning_form_overlay(_ordered_effects(character.active_effects, definitions))
	return form != null and form.suppress_equipment


static func is_character_equipment_slot_locked(character: CharacterState, slot: StringName, definitions: Dictionary = {}) -> bool:
	if character == null or character.active_effects.is_empty() or slot.is_empty():
		return false
	var form := _winning_form_overlay(_ordered_effects(character.active_effects, definitions))
	if form == null:
		return false
	if form.suppress_equipment or form.locked_slots.has(&"all") or form.locked_slots.has(slot):
		return true
	return slot == &"missile" and form.locked_slots.has(&"weapon")


static func has_character_condition(character: CharacterState, condition_slot: int, definitions: Dictionary = {}) -> bool:
	if character == null:
		return false
	if character.conditions.is_active(condition_slot):
		return true
	if character.active_effects.is_empty():
		return false
	return _effects_imply_condition(character.active_effects, condition_slot, definitions)


static func character_condition_value(character: CharacterState, condition_slot: int, definitions: Dictionary = {}) -> int:
	if character == null:
		return 0
	var base := character.conditions.value(condition_slot)
	if character.active_effects.is_empty() or base != 0:
		return base
	return _implied_condition_magnitude(character.active_effects, condition_slot, definitions)


static func monster_stat(monster: MonsterState, stat_key: StringName, definitions: Dictionary = {}) -> int:
	if monster == null:
		return 0
	if monster.active_effects.is_empty():
		return _base_monster_stat(monster, stat_key)
	var ordered := _ordered_effects(monster.active_effects, definitions)
	var form := _winning_form_overlay(ordered)
	var value := _base_monster_stat(monster, stat_key)
	if form != null:
		value = _form_stat_override(form, stat_key, value)
	return _apply_stat_modifiers(value, stat_key, ordered)


static func monster_save(monster: MonsterState, save_index: int, monster_definition: MonsterDefinition = null, definitions: Dictionary = {}) -> int:
	if monster == null:
		return 0
	var base := monster.save_value(save_index) if monster.has_runtime_saves() else (monster_definition.save_value(save_index) if monster_definition != null else 0)
	if monster.active_effects.is_empty():
		return base
	var ordered := _ordered_effects(monster.active_effects, definitions)
	var form := _winning_form_overlay(ordered)
	var value := base
	if form != null:
		value = _form_save_override(form, save_index, value)
	return _apply_stat_modifiers(value, StringName("save_%d" % save_index), ordered)


static func monster_icon_id(monster: MonsterState, definitions: Dictionary = {}) -> int:
	if monster == null:
		return 0
	if monster.active_effects.is_empty():
		return monster.icon_id
	var form := _winning_form_overlay(_ordered_effects(monster.active_effects, definitions))
	if form == null:
		return monster.icon_id
	if form.monster_icon_id > 0:
		return form.monster_icon_id
	if form.combat_icon_resource.begins_with("cicn:"):
		var suffix := form.combat_icon_resource.trim_prefix("cicn:")
		if suffix.is_valid_int():
			return suffix.to_int()
	return monster.icon_id


static func monster_attack_profile(monster: MonsterState, monster_definition: MonsterDefinition = null, weapon: ItemDefinition = null, attack_index: int = 0, definitions: Dictionary = {}) -> ActorAttackProfile:
	if monster == null:
		return ActorAttackProfile.new()
	if not monster.active_effects.is_empty():
		var ordered := _ordered_effects(monster.active_effects, definitions)
		var form := _winning_form_overlay(ordered)
		if form != null and not form.attack_overrides.is_empty():
			var idx := clampi(attack_index, 0, form.attack_overrides.size() - 1)
			return _profile_from_override(form.attack_overrides[idx], ordered)
	var base_bonus := monster_definition.damage_bonus if monster_definition != null else 0
	var count := monster_definition.attack_count if monster_definition != null else 1
	if weapon != null and not is_monster_equipment_suppressed(monster, definitions):
		var sides := maxi(1, weapon.vs_small)
		return ActorAttackProfile.new(weapon.name, weapon.id, count, 1, sides, 1, sides, base_bonus + weapon.damage_bonus, 1, &"physical", false)
	var attacks := monster_definition.attacks() if monster_definition != null else []
	if not attacks.is_empty():
		var row: MonsterAttackDefinition = attacks[clampi(attack_index, 0, attacks.size() - 1)]
		if row.damage_min == 0:
			row = attacks[0]
		return ActorAttackProfile.new("Natural", "", count, 1, maxi(1, row.damage_max), row.damage_min, row.damage_max, base_bonus, 1, &"physical", false)
	return ActorAttackProfile.new("Natural", "", count, 1, 1, 1, 1, base_bonus, 1, &"physical", false)


static func is_monster_equipment_suppressed(monster: MonsterState, definitions: Dictionary = {}) -> bool:
	if monster == null or monster.active_effects.is_empty():
		return false
	var form := _winning_form_overlay(_ordered_effects(monster.active_effects, definitions))
	return form != null and form.suppress_equipment


static func is_monster_equipment_slot_locked(monster: MonsterState, slot: StringName, definitions: Dictionary = {}) -> bool:
	if monster == null or monster.active_effects.is_empty() or slot.is_empty():
		return false
	var form := _winning_form_overlay(_ordered_effects(monster.active_effects, definitions))
	return form != null and (form.suppress_equipment or form.locked_slots.has(&"all") or form.locked_slots.has(slot))


static func has_monster_condition(monster: MonsterState, condition_slot: int, definitions: Dictionary = {}) -> bool:
	if monster == null:
		return false
	if monster.conditions.is_active(condition_slot):
		return true
	if monster.active_effects.is_empty():
		return false
	return _effects_imply_condition(monster.active_effects, condition_slot, definitions)


static func monster_condition_value(monster: MonsterState, condition_slot: int, definitions: Dictionary = {}) -> int:
	if monster == null:
		return 0
	var base := monster.conditions.value(condition_slot)
	if monster.active_effects.is_empty() or base != 0:
		return base
	return _implied_condition_magnitude(monster.active_effects, condition_slot, definitions)


static func has_character_trait(character: CharacterState, trait_slug: StringName, definitions: Dictionary = {}) -> bool:
	if character == null or character.active_effects.is_empty():
		return false
	return _effects_have_trait(character.active_effects, trait_slug, definitions)


static func has_monster_trait(monster: MonsterState, trait_slug: StringName, definitions: Dictionary = {}) -> bool:
	if monster == null or monster.active_effects.is_empty():
		return false
	return _effects_have_trait(monster.active_effects, trait_slug, definitions)


static func _base_character_stat(character: CharacterState, stat_key: StringName) -> int:
	match stat_key:
		&"brawn":
			return character.brawn
		&"knowledge":
			return character.knowledge
		&"judgment":
			return character.judgment
		&"agility":
			return character.agility
		&"vitality":
			return character.vitality
		&"luck":
			return character.luck
		&"to_hit":
			return character.to_hit
		&"dodge":
			return character.dodge
		&"missile":
			return character.missile
		&"two_hand":
			return character.two_hand
		&"hand_to_hand":
			return character.hand_to_hand
		&"damage_bonus":
			return character.damage_bonus
		&"armor":
			return character.armor
		&"magic_resistance":
			return character.magic_resistance
		&"maximum_movement":
			return character.maximum_movement
		&"normal_attacks":
			return character.normal_attacks
		&"attack_bonus":
			return character.attack_bonus
		&"maximum_spell_attacks":
			return character.maximum_spell_attacks
		&"maximum_health":
			return character.maximum_health
		&"maximum_spell_points":
			return character.maximum_spell_points
	return 0


static func _base_monster_stat(monster: MonsterState, stat_key: StringName) -> int:
	match stat_key:
		&"hit_dice":
			return monster.hit_dice
		&"agility":
			return monster.agility
		&"armor":
			return monster.armor
		&"magic_resistance":
			return monster.magic_resistance
		&"maximum_health":
			return monster.maximum_health
		&"maximum_spell_points":
			return monster.maximum_spell_points
	return 0


static func _strip_worn_stat_bonus(value: int, stat_key: StringName, equipped_items: Array[ItemDefinition]) -> int:
	var adjusted := value
	for item: ItemDefinition in equipped_items:
		if item == null:
			continue
		match stat_key:
			&"brawn":
				adjusted -= item.strength_bonus
			&"magic_resistance":
				adjusted -= item.magic_resistance_bonus
			&"maximum_spell_points":
				adjusted -= item.spell_point_bonus
			&"maximum_movement":
				adjusted -= item.movement_bonus
			&"attack_bonus":
				if item.special_1 == 122:
					adjusted -= item.special_2
	return adjusted


static func _resolve_definition(effect: ActiveStatusEffect, definitions: Dictionary) -> StatusEffectDefinition:
	if effect == null:
		return null
	if effect.definition != null:
		return effect.definition
	var candidate: Variant = definitions.get(effect.definition_id)
	if candidate is StatusEffectDefinition:
		var resolved: StatusEffectDefinition = candidate
		return resolved
	return null


static func _ordered_effects(effects: Array[ActiveStatusEffect], definitions: Dictionary) -> Array[ResolvedEffect]:
	var resolved: Array[ResolvedEffect] = []
	for effect: ActiveStatusEffect in effects:
		var definition := _resolve_definition(effect, definitions)
		if definition != null:
			resolved.append(ResolvedEffect.new(effect, definition))
	if resolved.size() > 1:
		resolved.sort_custom(func(left: ResolvedEffect, right: ResolvedEffect) -> bool:
			if left.instance.applied_order != right.instance.applied_order:
				return left.instance.applied_order < right.instance.applied_order
			return left.instance.instance_id < right.instance.instance_id
		)
	return resolved


static func _winning_form_overlay(ordered_effects: Array[ResolvedEffect]) -> StatusEffectDefinition.FormOverlay:
	var best: ResolvedEffect = null
	for entry: ResolvedEffect in ordered_effects:
		if entry.definition.kind != &"form" or entry.definition.form_overlay == null:
			continue
		if best == null or entry.definition.form_priority > best.definition.form_priority:
			best = entry
	return best.definition.form_overlay if best != null else null


static func _form_stat_override(form: StatusEffectDefinition.FormOverlay, stat_key: StringName, fallback: int) -> int:
	if form.stat_overrides.has(stat_key):
		var by_name: Variant = form.stat_overrides[stat_key]
		if by_name is int:
			var override_int: int = by_name
			return override_int
	var key_string := String(stat_key)
	if form.stat_overrides.has(key_string):
		var by_string: Variant = form.stat_overrides[key_string]
		if by_string is int:
			var override_str_int: int = by_string
			return override_str_int
	return fallback


static func _form_save_override(form: StatusEffectDefinition.FormOverlay, save_index: int, fallback: int) -> int:
	for key: Variant in [save_index, str(save_index), StringName("save_%d" % save_index), "save_%d" % save_index]:
		if form.save_overrides.has(key):
			var raw_override: Variant = form.save_overrides[key]
			if raw_override is int:
				var override_int: int = raw_override
				return override_int
	return fallback


static func _apply_stat_modifiers(initial: int, stat_key: StringName, ordered_effects: Array[ResolvedEffect]) -> int:
	var value := initial
	for entry: ResolvedEffect in ordered_effects:
		for mod: StatusEffectDefinition.StatModifier in entry.definition.modifiers:
			if mod.stat == stat_key and mod.op == &"add":
				var multiplier := maxi(1, entry.instance.stacks) if mod.per_stack else 1
				value += mod.value * multiplier
	for entry: ResolvedEffect in ordered_effects:
		for mod: StatusEffectDefinition.StatModifier in entry.definition.modifiers:
			if mod.stat == stat_key and mod.op == &"mul-pct":
				value = (value * mod.value) / 100
	for entry: ResolvedEffect in ordered_effects:
		for mod: StatusEffectDefinition.StatModifier in entry.definition.modifiers:
			if mod.stat == stat_key:
				if mod.op == &"set-min":
					value = maxi(value, mod.value)
				elif mod.op == &"set-max":
					value = mini(value, mod.value)
	return _clamp_domain(stat_key, value)


static func _clamp_domain(stat_key: StringName, value: int) -> int:
	match stat_key:
		&"maximum_health":
			return clampi(value, 1, 32_767)
		&"maximum_movement", &"normal_attacks", &"maximum_spell_attacks", &"hit_dice", &"hand_to_hand":
			return clampi(value, 0, 32_767)
	return clampi(value, -32_768, 32_767)


static func _profile_from_override(override: StatusEffectDefinition.AttackOverride, ordered_effects: Array[ResolvedEffect]) -> ActorAttackProfile:
	var count := maxi(0, override.attacks)
	var dice := maxi(1, override.dice_count)
	var sides := maxi(1, override.dice_sides)
	var bonus := _apply_stat_modifiers(override.damage_bonus, &"damage_bonus", ordered_effects)
	return ActorAttackProfile.new(override.name, "", count, dice, sides, dice, dice * sides, bonus, maxi(1, override.range_cells), override.damage_type, true)


static func _effects_imply_condition(effects: Array[ActiveStatusEffect], condition_slot: int, definitions: Dictionary) -> bool:
	for effect: ActiveStatusEffect in effects:
		var definition := _resolve_definition(effect, definitions)
		if definition != null and definition.implies_condition_slot(condition_slot):
			return true
	return false


static func _implied_condition_magnitude(effects: Array[ActiveStatusEffect], condition_slot: int, definitions: Dictionary) -> int:
	var magnitude := 0
	for effect: ActiveStatusEffect in effects:
		var definition := _resolve_definition(effect, definitions)
		if definition != null and definition.implies_condition_slot(condition_slot):
			magnitude = maxi(magnitude, maxi(1, effect.intensity))
	return magnitude


static func _effects_have_trait(effects: Array[ActiveStatusEffect], trait_slug: StringName, definitions: Dictionary) -> bool:
	for effect: ActiveStatusEffect in effects:
		var definition := _resolve_definition(effect, definitions)
		if definition != null and definition.implies_conditions.has(trait_slug):
			return true
	return false
