## Resolves character and monster projectile spell attacks.

class_name SpellProjectileResolver
extends SpellResolutionSupport

func resolve_character_projectile(caster: CharacterState, caste: CasteDefinition, projectile_item: ItemDefinition, target: MonsterState, spell: SpellDefinition, power_level: int, rng: RealmzRng, definitions: Dictionary = {}) -> ProjectileResolution:
	if caster == null or projectile_item == null or target == null or spell == null or rng == null or power_level < 0 or absi(spell.spell_class) != 9 or absi(spell.damage_type) != 9 or absi(spell.special) not in [0, 7, 28, 49]:
		return null
	var duration := _scaled_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, &"combat.projectile.duration")
	var damage := _scaled_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, &"combat.projectile.damage")
	damage += projectile_item.damage_bonus
	var effective_to_hit := spell.to_hit_bonus + 5 * projectile_item.damage_bonus
	if caste != null and caste.gets_missile_bonus:
		damage += rng.draw_between(1, maxi(1, caster.level / 2), &"combat.projectile.caste-bonus")
	damage = _special_projectile_damage(spell, target.current_health, damage, duration)
	var hit_count := 0
	var miss_count := 0
	var total_damage := 0
	var maximum_hits := maxi(1, spell.fixed_target_count)
	var caster_missile := ActorEffectiveState.character_stat(caster, &"missile", definitions)
	var target_agility := ActorEffectiveState.monster_stat(target, &"agility", definitions)
	if hook_context != null:
		var pre := hook_context.hooks.on_before_attack(hook_context.state, hook_context.content, "char:" + caster.id, "mon:" + target.id, projectile_item.id, true, effective_to_hit, rng, hook_context.events)
		if pre.get("cancel", false) == true:
			return ProjectileResolution.new(true, 0, 1, 0, damage, duration, false)
		var delta_val: Variant = pre.get("toHitDelta", 0)
		if delta_val is int:
			var delta_int: int = delta_val
			effective_to_hit += delta_int
	for hit_index: int in maximum_hits:
		if ActorEffectiveState.has_monster_condition(target, ConditionRules.SHIELD_FROM_PROJECTILES, definitions):
			miss_count += 1
			break
		var miss_chance := 10 + 5 * target_agility - caster_missile - effective_to_hit
		if rng.draw(100, StringName("combat.projectile.miss.%d" % hit_index)) <= miss_chance:
			miss_count += 1
			break
		var applied := _before_spell_damage("char:" + caster.id, "mon:" + target.id, damage, spell, rng)
		target.current_health -= applied
		hit_count += 1
		total_damage += applied
		if absi(spell.special) == 28:
			_apply_combat_condition(target.conditions, spell, duration, true)
		_after_spell_damage("char:" + caster.id, "mon:" + target.id, applied, spell, target.current_health <= 0, rng)
		if target.current_health <= 0:
			break
	return ProjectileResolution.new(true, hit_count, miss_count, total_damage, damage, duration, target.current_health <= 0)


func resolve_monster_projectile(caster: MonsterState, projectile_item: ItemDefinition, target: CharacterState, spell: SpellDefinition, power_level: int, rng: RealmzRng, definitions: Dictionary = {}) -> ProjectileResolution:
	if caster == null or projectile_item == null or target == null or spell == null or rng == null or power_level < 0 or absi(spell.spell_class) != 9 or absi(spell.damage_type) != 9 or absi(spell.special) not in [0, 7, 28, 49]:
		return null
	var duration := _scaled_roll(spell.duration_min, spell.duration_max, spell.power_duration_min, spell.power_duration_max, power_level, rng, &"combat.monster-projectile.duration")
	var damage := _scaled_roll(spell.damage_min, spell.damage_max, spell.power_damage_min, spell.power_damage_max, power_level, rng, &"combat.monster-projectile.damage")
	damage += projectile_item.damage_bonus
	damage = _special_projectile_damage(spell, target.current_health, damage, duration)
	var effective_to_hit := spell.to_hit_bonus + 5 * projectile_item.damage_bonus
	if hook_context != null:
		var pre := hook_context.hooks.on_before_attack(hook_context.state, hook_context.content, "mon:" + caster.id, "char:" + target.id, projectile_item.id, true, effective_to_hit, rng, hook_context.events)
		if pre.get("cancel", false) == true:
			return ProjectileResolution.new(true, 0, 1, 0, damage, duration, false)
		var delta_val: Variant = pre.get("toHitDelta", 0)
		if delta_val is int:
			var delta_int: int = delta_val
			effective_to_hit += delta_int
	var miss_count := 0
	if ActorEffectiveState.has_character_condition(target, ConditionRules.SHIELD_FROM_PROJECTILES, definitions):
		miss_count = 1
	elif rng.draw(100, &"combat.monster-projectile.miss") <= ActorEffectiveState.character_stat(target, &"dodge", definitions) - effective_to_hit:
		miss_count = 1
	if miss_count > 0:
		return ProjectileResolution.new(true, 0, miss_count, 0, damage, duration, false)
	var applied := _before_spell_damage("mon:" + caster.id, "char:" + target.id, damage, spell, rng)
	target.current_health -= applied
	_apply_projectile_special(spell, target, duration)
	_after_spell_damage("mon:" + caster.id, "char:" + target.id, applied, spell, target.current_health <= 0, rng)
	return ProjectileResolution.new(true, 1, 0, applied, applied, duration, target.current_health <= 0)


static func _special_projectile_damage(spell: SpellDefinition, target_health: int, damage: int, duration: int) -> int:
	if absi(spell.special) == 49:
		return target_health + 10
	if absi(spell.special) == 28:
		return duration
	return damage


static func _apply_projectile_special(spell: SpellDefinition, target: CharacterState, duration: int) -> void:
	if absi(spell.special) == 7:
		target.movement /= 2
	elif absi(spell.special) == 28:
		_apply_combat_condition(target.conditions, spell, duration, false)
