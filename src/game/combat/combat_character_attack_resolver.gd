## Resolves deterministic character physical attacks and weapon effects.

class_name CombatCharacterAttackResolver
extends CombatAttackResolutionSupport

const AttackPolicy := preload("res://src/game/combat/combat_attack_policy.gd")


class CharacterMonsterAttackAttempt extends RefCounted:
	var condition_roll: Dictionary
	var chance: int
	var roll: int
	var hit: bool
	var fumble: Dictionary
	var type_damage: int


func resolve_character_attack(attacker: CharacterState, equipment: CharacterCombatEquipment, defender: MonsterState, defender_definition: MonsterDefinition, rng: RealmzRng, realmz_day: int = 0, behind: bool = false, allow_fumbles: bool = false, can_queue_fumble: bool = true, definitions: Dictionary = {}, hook_context: RuleHookContext = null) -> AttackResolution:
	if attacker == null or equipment == null or not equipment.valid or defender == null or defender_definition == null or rng == null:
		return null
	var attempt_value: Variant = _prepare_character_monster_attack(attacker, equipment, defender, defender_definition, rng, realmz_day, behind, allow_fumbles, can_queue_fumble, definitions, hook_context)
	if attempt_value is AttackResolution:
		var blocked_resolution: AttackResolution = attempt_value
		return blocked_resolution
	var typed_attempt: CharacterMonsterAttackAttempt = attempt_value
	return _resolve_character_monster_hit(attacker, equipment, defender, defender_definition, rng, typed_attempt, definitions, hook_context)


func _prepare_character_monster_attack(attacker: CharacterState, equipment: CharacterCombatEquipment, defender: MonsterState, defender_definition: MonsterDefinition, rng: RealmzRng, realmz_day: int, behind: bool, allow_fumbles: bool, can_queue_fumble: bool, definitions: Dictionary, hook_context: RuleHookContext = null) -> Variant:
	var profile := ActorEffectiveState.character_attack_profile(attacker, equipment, definitions)
	var weapon: ItemDefinition = null if profile.uses_form_override else equipment.melee_weapon
	var invalid_weapon := AttackPolicy.invalid_weapon_reason(weapon)
	if not invalid_weapon.is_empty():
		return _blocked_character_attack(invalid_weapon)
	var condition_roll := _roll_weapon_condition_monster(weapon, defender, defender_definition, rng, definitions)
	if condition_roll.get("blocked", false):
		return _blocked_character_attack(StringName(condition_roll.get("reason", "invalid_weapon_condition")))
	var attempt := CharacterMonsterAttackAttempt.new()
	attempt.condition_roll = condition_roll
	var chance := 50 + ActorEffectiveState.character_stat(attacker, &"to_hit", definitions) + (20 if behind else 0) + (0 if profile.uses_form_override else 5 * equipment.equipped_damage_bonus)
	if weapon != null and weapon.special_1 == 121:
		chance += 5 * weapon.damage_bonus
	chance += AttackPolicy.character_attacker_modifier(attacker, definitions)
	if defender_definition.type_flag(4) and ActorEffectiveState.has_character_condition(attacker, ConditionRules.PROTECTION_FROM_EVIL, definitions):
		chance += 10
	chance += rng.draw_classic(equipment.effective_luck, &"combat.attack.luck")
	for index: int in 8:
		if defender_definition.type_flag(index):
			chance += 5 * attacker.special_value(index)
			attempt.type_damage += attacker.special_value(index)
	chance -= ActorEffectiveState.monster_stat(defender, &"armor", definitions)
	chance += AttackPolicy.monster_defender_modifier(defender, true, definitions)
	chance -= int(float(realmz_day) / 120.0)
	var pre_attack := _before_attack_hook(hook_context, "char:" + attacker.id, "mon:" + defender.id, weapon, false, chance, rng)
	if pre_attack.get("cancel", false) == true:
		return _blocked_character_attack(&"hook_cancelled", maxi(5, chance), 0)
	chance += _hook_to_hit_delta(pre_attack)
	attempt.chance = maxi(5, chance)
	attempt.roll = rng.draw(100, &"combat.attack.hit")
	attempt.hit = attempt.roll <= attempt.chance or ActorEffectiveState.has_monster_condition(defender, ConditionRules.HELPLESS, definitions)
	var fumble_equipment := CharacterCombatEquipment.new() if profile.uses_form_override else equipment
	attempt.fumble = AttackPolicy.character_fumble(attacker, fumble_equipment, rng, allow_fumbles, can_queue_fumble)
	if attempt.fumble.get("fumbled", false):
		return AttackPolicy.fumbled_attack(attempt.chance, attempt.roll, int(attempt.fumble["roll"]))
	var magic_requirement := AttackPolicy.magic_weapon_requirement_reason(attacker, fumble_equipment, defender_definition, attempt.hit)
	if not magic_requirement.is_empty():
		return AttackPolicy.with_fumble_observation(_blocked_character_attack(magic_requirement, attempt.chance, attempt.roll), attempt.fumble)
	var weapon_requirement := AttackPolicy.required_weapon_reason(fumble_equipment, defender_definition, attempt.hit)
	if not weapon_requirement.is_empty():
		return AttackPolicy.with_fumble_observation(_blocked_character_attack(weapon_requirement, attempt.chance, attempt.roll), attempt.fumble)
	if weapon != null and weapon.special_1 == 120:
		attempt.hit = true
	if not attempt.hit:
		attacker.lifetime_record.add_damage_given(0, false, false)
		return AttackPolicy.with_fumble_observation(AttackResolution.new(false, false, attempt.chance, attempt.roll, 0), attempt.fumble)
	return attempt


func _resolve_character_monster_hit(attacker: CharacterState, equipment: CharacterCombatEquipment, defender: MonsterState, defender_definition: MonsterDefinition, rng: RealmzRng, attempt: CharacterMonsterAttackAttempt, definitions: Dictionary, hook_context: RuleHookContext = null) -> AttackResolution:
	var reflected := ActorEffectiveState.has_monster_condition(defender, ConditionRules.REFLECTING_ATTACKS, definitions) and rng.draw(100, &"combat.attack.reflect") < 34
	var profile := ActorEffectiveState.character_attack_profile(attacker, equipment, definitions)
	var bonus_damage := profile.damage_bonus if profile.uses_form_override else equipment.effective_damage_bonus
	var physical_damage := attempt.type_damage + bonus_damage + ActorEffectiveState.character_condition_value(attacker, ConditionRules.ATTACK_BONUS, definitions)
	if ActorEffectiveState.has_character_condition(attacker, ConditionRules.STRONG, definitions):
		physical_damage += 3
	var effects: Array[Dictionary] = []
	var elemental_damage := 0
	if profile.uses_form_override:
		for _die: int in profile.dice_count:
			physical_damage += rng.draw(maxi(1, profile.dice_sides), &"combat.attack.unarmed-damage")
	elif equipment.is_armed():
		elemental_damage = _roll_weapon_elements_character(equipment.melee_weapon, attacker, rng, effects, definitions) if reflected else _roll_weapon_elements_monster(equipment.melee_weapon, defender, defender_definition, rng, effects, definitions)
		physical_damage += AttackPolicy.roll_weapon_physical(equipment.melee_weapon, defender_definition if not reflected else null, rng)
	else:
		physical_damage += rng.draw(maxi(1, ActorEffectiveState.character_stat(attacker, &"hand_to_hand", definitions)), &"combat.attack.unarmed-damage")
	var critical_rolls: Array[int] = [rng.draw(100, &"combat.attack.sneak-critical"), rng.draw(100, &"combat.attack.major-wound-critical")]
	physical_damage = maxi(0, physical_damage)
	if not reflected and ActorEffectiveState.has_monster_condition(defender, ConditionRules.HELPLESS, definitions):
		physical_damage = defender.current_health
	elif reflected and ActorEffectiveState.has_character_condition(attacker, ConditionRules.HELPLESS, definitions):
		physical_damage = attacker.current_health
	var source_handle := "char:" + attacker.id
	var target_handle := source_handle if reflected else ("mon:" + defender.id)
	var total_damage := _before_damage_hook(hook_context, source_handle, target_handle, physical_damage + elemental_damage, profile.damage_type, false, rng)
	var resolution := AttackResolution.new(true, false, attempt.chance, attempt.roll, total_damage, reflected)
	AttackPolicy.with_fumble_observation(resolution, attempt.fumble)
	resolution.physical_damage = physical_damage
	resolution.weapon_effects = effects
	resolution.critical_rolls = critical_rolls
	if reflected:
		_apply_weapon_condition_character(attacker, attempt.condition_roll, resolution)
		attacker.current_health -= total_damage
		resolution.killed = attacker.current_health <= 0
		attacker.lifetime_record.add_damage_taken(total_damage, true)
		_after_damage_hook(hook_context, source_handle, target_handle, total_damage, profile.damage_type, resolution.killed, rng)
		return resolution
	_apply_weapon_condition_monster(defender, attempt.condition_roll, resolution)
	defender.current_health -= total_damage
	resolution.killed = defender.current_health <= 0
	attacker.lifetime_record.add_damage_given(total_damage, true, resolution.killed)
	_after_damage_hook(hook_context, source_handle, target_handle, total_damage, profile.damage_type, resolution.killed, rng)
	return resolution


func resolve_character_attack_character(attacker: CharacterState, attacker_equipment: CharacterCombatEquipment, defender: CharacterState, defender_equipment: CharacterCombatEquipment, rng: RealmzRng, behind: bool = false, allow_fumbles: bool = false, can_queue_fumble: bool = true, definitions: Dictionary = {}, hook_context: RuleHookContext = null) -> AttackResolution:
	if attacker == null or attacker_equipment == null or not attacker_equipment.valid or defender == null or defender_equipment == null or not defender_equipment.valid or rng == null: return null
	var profile := ActorEffectiveState.character_attack_profile(attacker, attacker_equipment, definitions)
	var weapon: ItemDefinition = null if profile.uses_form_override else attacker_equipment.melee_weapon
	var invalid_weapon := AttackPolicy.invalid_weapon_reason(weapon)
	if not invalid_weapon.is_empty(): return _blocked_character_attack(invalid_weapon)
	var condition_roll := _roll_weapon_condition_character(weapon, defender, rng, definitions)
	if condition_roll.get("blocked", false): return _blocked_character_attack(StringName(condition_roll.get("reason", "invalid_weapon_condition")))
	var chance := 50 + ActorEffectiveState.character_stat(attacker, &"to_hit", definitions) + (20 if behind else 0) + (0 if profile.uses_form_override else 5 * attacker_equipment.equipped_damage_bonus)
	if weapon != null and weapon.special_1 == 121: chance += 5 * weapon.damage_bonus
	chance += AttackPolicy.character_attacker_modifier(attacker, definitions)
	chance += rng.draw_classic(attacker_equipment.effective_luck, &"combat.attack.luck")
	chance -= defender_equipment.effective_armor
	chance += AttackPolicy.character_defender_modifier(defender, false, definitions)
	var pre_attack := _before_attack_hook(hook_context, "char:" + attacker.id, "char:" + defender.id, weapon, false, chance, rng)
	if pre_attack.get("cancel", false) == true: return _blocked_character_attack(&"hook_cancelled", maxi(5, chance), 0)
	chance = maxi(5, chance + _hook_to_hit_delta(pre_attack))
	var roll := rng.draw(100, &"combat.attack.hit")
	var hit := roll <= chance or ActorEffectiveState.has_character_condition(defender, ConditionRules.HELPLESS, definitions)
	var fumble := AttackPolicy.character_fumble(attacker, CharacterCombatEquipment.new() if profile.uses_form_override else attacker_equipment, rng, allow_fumbles, can_queue_fumble)
	if fumble.get("fumbled", false): return AttackPolicy.fumbled_attack(chance, roll, int(fumble["roll"]))
	if weapon != null and weapon.special_1 == 120: hit = true
	if not hit: return AttackPolicy.with_fumble_observation(AttackResolution.new(false, false, chance, roll, 0), fumble)
	var reflected := ActorEffectiveState.has_character_condition(defender, ConditionRules.REFLECTING_ATTACKS, definitions) and rng.draw(100, &"combat.attack.reflect") < 34
	var target := attacker if reflected else defender
	var physical_damage := (profile.damage_bonus if profile.uses_form_override else attacker_equipment.effective_damage_bonus) + ActorEffectiveState.character_condition_value(attacker, ConditionRules.ATTACK_BONUS, definitions)
	if ActorEffectiveState.has_character_condition(attacker, ConditionRules.STRONG, definitions): physical_damage += 3
	var effects: Array[Dictionary] = []
	var elemental_damage := 0
	if profile.uses_form_override:
		for _die: int in profile.dice_count: physical_damage += rng.draw(maxi(1, profile.dice_sides), &"combat.attack.unarmed-damage")
	elif attacker_equipment.is_armed():
		elemental_damage = _roll_weapon_elements_character(attacker_equipment.melee_weapon, target, rng, effects, definitions)
		physical_damage += AttackPolicy.roll_weapon_physical(attacker_equipment.melee_weapon, null, rng)
	else:
		physical_damage += rng.draw(maxi(1, ActorEffectiveState.character_stat(attacker, &"hand_to_hand", definitions)), &"combat.attack.unarmed-damage")
	var critical_rolls: Array[int] = [rng.draw(100, &"combat.attack.sneak-critical"), rng.draw(100, &"combat.attack.major-wound-critical")]
	physical_damage = maxi(0, physical_damage)
	if ActorEffectiveState.has_character_condition(target, ConditionRules.HELPLESS, definitions): physical_damage = target.current_health
	var total_damage := _before_damage_hook(hook_context, "char:" + attacker.id, "char:" + target.id, physical_damage + elemental_damage, profile.damage_type, false, rng)
	var resolution := AttackResolution.new(true, false, chance, roll, total_damage, reflected)
	AttackPolicy.with_fumble_observation(resolution, fumble)
	resolution.physical_damage = physical_damage
	resolution.weapon_effects = effects
	resolution.critical_rolls = critical_rolls
	_apply_weapon_condition_character(target, condition_roll, resolution)
	target.current_health -= total_damage
	resolution.killed = target.current_health <= 0
	target.lifetime_record.add_damage_taken_without_hit(total_damage)
	_after_damage_hook(hook_context, "char:" + attacker.id, "char:" + target.id, total_damage, profile.damage_type, resolution.killed, rng)
	return resolution


static func _blocked_character_attack(reason: StringName, chance: int = 0, roll: int = 0) -> AttackResolution:
	var resolution := AttackResolution.new(false, false, chance, roll, 0)
	resolution.blocked = true
	resolution.block_reason = reason
	return resolution
