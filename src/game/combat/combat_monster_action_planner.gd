## Plans deterministic, legal spell use and action categories for monsters.

class_name CombatMonsterActionPlanner
extends CombatAiScoringSupport

const HARMFUL_CONDITIONS: Array[int] = [ConditionRules.RUNS_AWAY, ConditionRules.HELPLESS, ConditionRules.TANGLED, ConditionRules.CURSED, ConditionRules.STUPID, ConditionRules.SLOW, ConditionRules.POISONED, ConditionRules.TURNED_TO_STONE, ConditionRules.BLIND, ConditionRules.DISEASED, ConditionRules.CONFUSED, ConditionRules.HINDERED_ATTACKS, ConditionRules.HINDERED_DEFENSE, ConditionRules.SILENCED]

func choose_monster_plan(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, rng: RealmzRng, allow_missile: bool = true, events: Array[DomainEvent] = []) -> Dictionary:
	if ActorEffectiveState.has_monster_trait(monster, &"berserk", content.status_effects):
		return {"action": &"advance"}
	if ActorEffectiveState.has_monster_condition(monster, ConditionRules.RUNS_AWAY, content.status_effects):
		return {"action": &"retreat"}
	var hook_plan := _hook_monster_plan(state, content, monster, definition, rng, events)
	if not hook_plan.is_empty():
		return hook_plan
	var decision := CombatDecisionContext.new()
	var adjacent := not _hostile_adjacent_ids_for_monster(state, monster).is_empty()
	var choices: Array[Dictionary] = []
	_append_positive_choice(choices, _advance_plan(state, content, monster, definition, adjacent, decision))
	var spell_plan := best_monster_spell_plan(state, content, monster, definition, decision)
	var cast_score := int(spell_plan.get("score", -1)) + definition.cast_percent
	if not spell_plan.is_empty() and cast_score > 0:
		choices.append({"action": &"cast", "score": cast_score, "spellPlan": spell_plan})
	if allow_missile and not adjacent and definition.missile_percent > 0 and _context.automation().monster_actions().projectile_is_available(state, content, monster, definition):
		var missile_score := 250 + definition.missile_percent * 2
		if missile_score > 0:
			choices.append({"action": &"missile", "score": missile_score})
	var selected := _weighted_choice(choices, rng, StringName("combat.monster.%s.action-choice" % monster.id))
	return selected


func _advance_plan(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, adjacent: bool, decision: CombatDecisionContext) -> Dictionary:
	var actions: CombatMonsterActions = _context.automation().monster_actions()
	if adjacent and actions.attack_limit(monster, definition, content.status_effects) > 0:
		return {"action": &"advance", "score": 560}
	var turn := state.combat.turns.active_turn
	var movement: int = turn.movement_remaining if turn != null and turn.movement_remaining >= 0 else actions.movement_allowance(monster, definition, content.status_effects)
	if movement <= 0: return {}
	var field := state.combat.battlefield
	var terrain: BattleTerrainSetDefinition = actions.battle_terrain_set(content, field)
	if terrain == null: return {}
	var targets: Array[String] = []
	var retained := turn.target_id if turn != null else monster.target_id
	if actions.target_is_available(state, monster, retained): targets.append(retained)
	else:
		for target_id: String in field.actors.actor_ids():
			if actions.target_is_available(state, monster, target_id): targets.append(target_id)
	var pursuit_goals := CombatPursuitGoals.new(_context)
	var profiles := pursuit_goals.monster_profiles(state, content, monster, definition)
	var has_attacks := actions.attack_limit(monster, definition, content.status_effects) > 0
	for target_id: String in targets:
		var anchors := pursuit_goals.firing_anchors(state, content, monster.id, target_id, profiles, decision)
		if has_attacks and anchors.has(field.actors.actor_position(monster.id)):
			anchors.clear()
		var step := _context.battlefield.probe_path_step_toward_actors(field, terrain, monster.id, [target_id], movement, [], [], anchors, has_attacks)
		if step.allowed:
			return {"action": &"advance", "score": 100, "targetId": target_id, "pursuitPlan": CombatPursuitPlan.new(field, monster.id, target_id, movement, has_attacks, step)}
	return {}


func best_monster_spell_plan(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, decision: CombatDecisionContext = null) -> Dictionary:
	if state.monster_spellcasting_blocked or state.combat.actor_statuses.was_attacked(monster.id) or definition.magic_attack_count <= 0:
		return {}
	if ActorEffectiveState.has_monster_trait(monster, &"berserk", content.status_effects):
		return {}
	for condition: int in [ConditionRules.STUPID, ConditionRules.CONFUSED, ConditionRules.SILENCED, ConditionRules.HELPLESS]:
		if ActorEffectiveState.has_monster_condition(monster, condition, content.status_effects):
			return {}
	var best: Dictionary = {}
	if decision == null: decision = CombatDecisionContext.new()
	var actors_by_cell := decision.occupied(state.combat.battlefield)
	var area_placement_cache := decision.placements()
	var area_center_cache := decision.area_centers
	var scored_spells: Dictionary = {}
	var protection_threats := decision.threats(state, content, monster.classic_traitor)
	for slot: int in 10:
		var spell := content.magic.spell_by_id(definition.spell_id_at(slot))
		if spell == null or not _context.automation().monster_spell_unavailable_reason(spell).is_empty():
			continue
		# Repeated native slots have identical plans. Strict score comparison has
		# always retained the earliest slot; repetition must not multiply work.
		if scored_spells.has(spell.id): continue
		scored_spells[spell.id] = true
		if (spell.target_type in [5, 9] or spell.cannot == 4) and not protection_threats.supports(ClassicSpellConditionRules.combat_condition_effect_index(spell)): continue
		if spell.target_type != 12 and not _auto_group_target_is_safe(spell):
			continue
		if ClassicSpellConditionRules.is_combat_persistent_field_spell(spell) and not state.combat.spell_runtime.can_queue_persistent_field():
			continue
		var fixed_resolution_power := ClassicSpellSourceRules.is_combat_application_elemental_attack(spell) or ClassicSpellSourceRules.is_zero_cost_monster_projectile_spell(spell)
		var maximum_power := 1 if fixed_resolution_power else 7 if spell.cost == 0 else mini(7, monster.spell_points / spell.cost)
		for power: int in range(1, maximum_power + 1):
			var plan := _monster_spell_power_plan(state, content, monster, definition, spell, slot, power, actors_by_cell, area_placement_cache, area_center_cache)
			best = _prefer(best, plan)
	return best


func _monster_spell_power_plan(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, spell: SpellDefinition, slot: int, power: int, actors_by_cell: Dictionary, area_placement_cache: Dictionary, area_center_cache: Dictionary) -> Dictionary:
	if ClassicSpellSourceRules.is_inert_self_duration_effect(spell):
		return {}
	if CombatFlowSummoning.is_summon_spell(spell):
		return _monster_summon_spell_power_plan(state, content, monster, spell, slot, power)
	if ClassicSpellSpecialEffectRules.is_combat_destroy_magic_spell(spell):
		return _monster_destroy_magic_plan(state, content, monster, spell, slot, power)
	if ClassicSpellSpecialEffectRules.is_combat_magic_detection_spell(spell):
		return {}
	if ClassicSpellSpecialEffectRules.is_combat_polymorph_spell(spell) and spell.target_type == 1:
		return _monster_polymorph_plan(state, content, monster, spell, slot, power)
	if spell.target_type in [3, 4]:
		return _monster_area_spell_power_plan(state, content, monster, definition, spell, slot, power, actors_by_cell, area_placement_cache, area_center_cache)
	if spell.target_type == 6:
		return _monster_ray_spell_power_plan(state, content, monster, spell, slot, power)
	if spell.target_type in [9, 10, 12]:
		return _monster_group_spell_power_plan(state, content, monster, spell, slot, power)
	var cure_index := MagicRules.condition_cure_index(spell) if MagicRules.is_condition_cure_spell(spell) else -1
	var effect_index := ClassicSpellConditionRules.combat_condition_effect_index(spell)
	if effect_index < 0:
		effect_index = ClassicSpellConditionRules.combat_persistent_field_condition_index(spell)
	var spell_point_restore := ClassicSpellSpecialEffectRules.is_combat_spell_point_restore_spell(spell)
	var spell_point_drain := ClassicSpellSpecialEffectRules.is_combat_spell_point_drain_spell(spell)
	var friendly := spell.target_type == 5 or spell.cannot == 4 or cure_index >= 0 or spell_point_restore
	var candidates: Array[String] = []
	for character: CharacterState in state.party.characters():
		if character.current_health > 0 and (character.classic_traitor == monster.classic_traitor) == friendly and (spell.target_type != 5 or character.id == monster.id) and (not spell_point_restore or _target_missing_spell_points(state, character.id, content.status_effects) > 0) and (not spell_point_drain or _target_spell_points(state, character.id) > 0) and (cure_index < 0 or character.conditions.is_active(cure_index)) and (effect_index < 0 or ActorEffectiveState.character_condition_value(character, effect_index, content.status_effects) == 0) and (cure_index >= 0 or character.id == monster.id or not _target_reflects(state, character.id, content.status_effects)) and (friendly or not _target_hard_immune(state, content, character.id, spell)) and state.combat.battlefield.actors.has_actor(character.id) and _context.magic_flow().selection().spell_actor_target_is_valid(state, content, monster.id, character.id, spell, power):
			candidates.append(character.id)
	for candidate: MonsterState in state.combat.roster.monsters():
		if candidate.current_health > 0 and (candidate.classic_traitor == monster.classic_traitor) == friendly and (spell.target_type != 5 or candidate.id == monster.id) and (not spell_point_restore or _target_missing_spell_points(state, candidate.id, content.status_effects) > 0 and (candidate.id != monster.id or not _self_restore_is_net_loss(spell, power))) and (not spell_point_drain or _target_spell_points(state, candidate.id) > 0) and (cure_index < 0 or candidate.conditions.is_active(cure_index)) and (effect_index < 0 or ActorEffectiveState.monster_condition_value(candidate, effect_index, content.status_effects) == 0) and (cure_index >= 0 or candidate.id == monster.id or not _target_reflects(state, candidate.id, content.status_effects)) and (friendly or not _target_hard_immune(state, content, candidate.id, spell)) and state.combat.battlefield.actors.has_actor(candidate.id) and content.combat.monster_by_id(candidate.definition_id) != null and _context.magic_flow().selection().spell_actor_target_is_valid(state, content, monster.id, candidate.id, spell, power):
			candidates.append(candidate.id)
	if candidates.is_empty():
		return {}
	var healing: bool = _context.automation().is_source_backed_combat_healing_spell(spell)
	var target_scores: Dictionary = {}
	for target_id: String in candidates:
		target_scores[target_id] = _monster_target_score(state, target_id, spell, power, healing, cure_index, effect_index, content.status_effects)
	candidates.sort_custom(func(left: String, right: String) -> bool: return int(target_scores[left]) > int(target_scores[right]) or (target_scores[left] == target_scores[right] and left < right))
	var selected: Array[String] = []
	for target_id: String in candidates:
		if selected.size() >= (power if spell.target_type == 0 else 1):
			break
		if cure_index >= 0 or spell_point_restore or spell_point_drain or not healing or _target_missing_health(state, target_id, content.status_effects) > 0:
			selected.append(target_id)
	if selected.is_empty():
		return {}
	var score := 0
	for target_id: String in selected:
		score += _monster_target_score(state, target_id, spell, power, healing, cure_index, effect_index, content.status_effects)
	return {"spellId": spell.id, "spellSlot": slot, "power": power, "targetIds": selected, "score": score - spell.cost * power * 3}


func _monster_summon_spell_power_plan(state: GameState, content: RealmzContent, monster: MonsterState, spell: SpellDefinition, slot: int, power: int) -> Dictionary:
	var friendly_count := 0
	var hostile_count := 0
	var allied_summon_count := 0
	for character: CharacterState in state.party.characters():
		if character.current_health > 0 and state.combat.battlefield.actors.has_actor(character.id):
			if character.classic_traitor == monster.classic_traitor: friendly_count += 1
			else: hostile_count += 1
	for candidate: MonsterState in state.combat.roster.monsters():
		if candidate.current_health <= 0 or not state.combat.battlefield.actors.has_actor(candidate.id):
			continue
		if candidate.classic_traitor == monster.classic_traitor:
			friendly_count += 1
			if candidate.summoned: allied_summon_count += 1
		else:
			hostile_count += 1
	if hostile_count <= 0 or friendly_count > hostile_count or allied_summon_count >= maxi(1, hostile_count - friendly_count + 1):
		return {}
	var coordinate: Vector2i = _context.summoning().automatic_monster_coordinate(state, content, monster, spell, power)
	if coordinate == INVALID_COORDINATE:
		return {}
	return {"spellId": spell.id, "spellSlot": slot, "power": power, "targetIds": [], "targetCoordinates": [coordinate], "score": 400 + (hostile_count - friendly_count) * 120 + hostile_count * 20 - spell.cost * power * 3}


func _monster_destroy_magic_plan(state: GameState, content: RealmzContent, monster: MonsterState, spell: SpellDefinition, slot: int, power: int) -> Dictionary:
	var candidates := _destroy_magic_candidates(state, content, monster.id, monster.classic_traitor, spell, power)
	if candidates.is_empty():
		return {}
	var selected: Array[String] = []
	for target_id: String in candidates:
		if selected.size() >= power:
			break
		selected.append(target_id)
	var score := 0
	for target_id: String in selected:
		score += _destroy_magic_target_score(state, monster.traitor, target_id)
	return {"spellId": spell.id, "spellSlot": slot, "power": power, "targetIds": selected, "score": score - spell.cost * power * 3}


func _monster_polymorph_plan(state: GameState, content: RealmzContent, monster: MonsterState, spell: SpellDefinition, slot: int, power: int) -> Dictionary:
	var best: Dictionary = {}
	for target: MonsterState in state.combat.roster.monsters():
		if target.current_health <= 0 or target.classic_traitor == monster.classic_traitor or not state.combat.battlefield.actors.has_actor(target.id) or _target_reflects(state, target.id, content.status_effects) or _target_hard_immune(state, content, target.id, spell) or not _context.magic_flow().selection().spell_actor_target_is_valid(state, content, monster.id, target.id, spell, power):
			continue
		best = _prefer(best, {"spellId": spell.id, "spellSlot": slot, "power": power, "targetIds": [target.id], "score": 440 + ActorEffectiveState.monster_stat(target, &"hit_dice", content.status_effects) * 20 + target.current_health - spell.cost * power * 3})
	return best


func _monster_group_spell_power_plan(state: GameState, content: RealmzContent, monster: MonsterState, spell: SpellDefinition, slot: int, power: int) -> Dictionary:
	var target_ids: Array[String] = []
	match spell.target_type:
		9:
			target_ids = _friendly_actor_ids_for_monster(state, monster)
		10:
			target_ids = _opposed_actor_ids_for_monster(state, monster)
		12:
			target_ids = _everybody_actor_ids(state)
		_:
			return {}
	var condition_index := ClassicSpellConditionRules.combat_condition_effect_index(spell)
	var healing: bool = _context.automation().is_source_backed_combat_healing_spell(spell) or ClassicSpellConditionRules.is_combat_healing_spell(spell)
	var cure_index := MagicRules.condition_cure_index(spell) if MagicRules.is_condition_cure_spell(spell) else -1
	var spell_point_restore := ClassicSpellSpecialEffectRules.is_combat_spell_point_restore_spell(spell)
	var has_harmful_damage := absi(spell.damage_type) >= 1 and absi(spell.damage_type) <= 7 and (spell.damage_min != 0 or spell.damage_max != 0 or spell.power_damage_min != 0 or spell.power_damage_max != 0)
	var is_harmful := (condition_index in HARMFUL_CONDITIONS) or has_harmful_damage or spell.cannot in [1, 2]
	var is_beneficial := healing or cure_index >= 0 or spell_point_restore or spell.cannot == 4 or (condition_index >= 0 and not (condition_index in HARMFUL_CONDITIONS))
	if spell.target_type == 9 and not is_beneficial:
		return {}
	if spell.target_type == 10 and is_beneficial and not is_harmful:
		return {}
	var effective_target_count := 0
	var effective_target_balance := 0
	for target_id: String in target_ids:
		if _target_hard_immune(state, content, target_id, spell):
			continue
		var is_friendly := _actor_is_friendly_to_monster(state, monster, target_id)
		if healing:
			if _target_missing_health(state, target_id, content.status_effects) > 0:
				effective_target_count += 1
				effective_target_balance += 1 if is_friendly else -1
		elif cure_index >= 0:
			if _target_condition_value(state, target_id, cure_index) > 0:
				effective_target_count += 1
				effective_target_balance += 1 if is_friendly else -1
		elif spell_point_restore:
			if _target_missing_spell_points(state, target_id, content.status_effects) > 0:
				effective_target_count += 1
				effective_target_balance += 1 if is_friendly else -1
		elif condition_index >= 0:
			if _target_condition_value(state, target_id, condition_index, content.status_effects) == 0:
				effective_target_count += 1
				effective_target_balance += (-1 if is_friendly else 1) if condition_index in HARMFUL_CONDITIONS else (1 if is_friendly else -1)
		else:
			effective_target_count += 1
			effective_target_balance += -1 if is_friendly else 1
	if effective_target_count == 0 or spell.target_type == 12 and effective_target_balance <= 0:
		return {}
	var expected := expected_spell_effect(spell, power)
	if condition_index >= 0:
		expected = maxi(1, _maximum_condition_duration(spell, power))
		if is_beneficial and not is_harmful and CombatProtectionThreats.is_ward(condition_index): expected = mini(3, expected)
	var score := 340 + (effective_target_balance if spell.target_type == 12 else effective_target_count) * maxi(1, expected) * 5 - spell.cost * power * 3
	return {"spellId": spell.id, "spellSlot": slot, "power": power, "targetIds": target_ids, "score": score}


func _monster_area_spell_power_plan(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, spell: SpellDefinition, slot: int, power: int, actors_by_cell: Dictionary, area_placement_cache: Dictionary, area_center_cache: Dictionary) -> Dictionary:
	if ClassicSpellConditionRules.is_combat_persistent_field_spell(spell) and not state.combat.spell_runtime.can_queue_persistent_field():
		return {}
	var expected := expected_spell_effect(spell, power)
	var condition_index := ClassicSpellConditionRules.combat_persistent_field_condition_index(spell)
	var monster_targets_only := ClassicSpellSpecialEffectRules.is_combat_polymorph_spell(spell)
	if monster_targets_only: expected = 10
	if expected <= 0 and condition_index < 0:
		return {}
	expected = maxi(expected, _maximum_condition_duration(spell, power)) if condition_index >= 0 else expected
	var maximum_range := absi(spell.range_min + spell.range_max * power) + (1 if definition.size != 0 else 0) + (1 if definition.size == 3 else 0)
	var rotations: Array = _context.spell_areas.rotation_patterns(spell, power)
	var best: Dictionary = {}
	for rotation: int in rotations.size():
		var offsets: Array[Vector2i] = []
		offsets.assign(rotations[rotation])
		var shape := _context.spell_areas.shape_for(spell, power, rotation)
		var cache_key := "%d:%d:%d:%d:%d:%d" % [shape, maximum_range, 1 if spell.range_min + spell.range_max > 0 else 0, spell.spell_class, condition_index, 1 if monster_targets_only else 0]
		if not area_placement_cache.has(cache_key):
			var placements: Array[Dictionary] = []
			var center_key := "%d:%d:%d" % [shape, maximum_range, 1 if spell.range_min + spell.range_max > 0 else 0]
			if not area_center_cache.has(center_key):
				area_center_cache[center_key] = _monster_area_candidate_centers(state, content, monster, shape, offsets, maximum_range, spell.range_min + spell.range_max > 0)
			for center: Vector2i in area_center_cache[center_key]:
				var hostile_ids: Dictionary = {}
				var harms_friend := false
				for offset: Vector2i in offsets:
					var target_id := String(actors_by_cell.get(center + offset, ""))
					if target_id.is_empty():
						continue
					if monster_targets_only and state.combat.roster.monster_by_id(target_id) == null:
						continue
					if _actor_is_friendly_to_monster(state, monster, target_id):
						harms_friend = true
					elif _target_reflects(state, target_id, content.status_effects):
						harms_friend = true
					elif not _target_hard_immune(state, content, target_id, spell) and (condition_index < 0 or _target_condition_value(state, target_id, condition_index, content.status_effects) == 0):
						hostile_ids[target_id] = true
				if not harms_friend and not hostile_ids.is_empty():
					placements.append({"center": center, "hostileCount": hostile_ids.size()})
			area_placement_cache[cache_key] = placements
		for placement: Dictionary in area_placement_cache[cache_key]:
			var score := 370 + int(placement["hostileCount"]) * maxi(1, expected) * 7 - spell.cost * power * 3
			best = _prefer(best, {"spellId": spell.id, "spellSlot": slot, "power": power, "targetIds": [], "coordinate": placement["center"], "rotation": rotation, "score": score})
	return best


func _monster_area_candidate_centers(state: GameState, content: RealmzContent, monster: MonsterState, shape: int, offsets: Array[Vector2i], maximum_range: int, require_line_of_sight: bool) -> Array[Vector2i]:
	var unique: Dictionary = {}
	for target_id: String in _opposed_actor_ids_for_monster(state, monster):
		for target_cell: Vector2i in state.combat.battlefield.actors.actor_footprint(target_id):
			for offset: Vector2i in offsets:
				unique[target_cell - offset] = true
	var map := content.world.map_by_id(state.combat.battlefield.map_id)
	var terrain_set := content.world.battle_terrain_set_for_map(map, state.world) if map != null else null
	if terrain_set == null:
		return []
	var result: Array[Vector2i] = []
	for value: Variant in unique:
		var center: Vector2i = value
		if _context.spell_areas.pattern_fits(center, shape) and _context.battlefield.coordinate_target_is_valid(state.combat.battlefield, terrain_set, monster.id, center, maximum_range, require_line_of_sight):
			result.append(center)
	result.sort_custom(func(left: Vector2i, right: Vector2i) -> bool: return left.y < right.y or (left.y == right.y and left.x < right.x))
	return result


func _monster_ray_spell_power_plan(state: GameState, content: RealmzContent, monster: MonsterState, spell: SpellDefinition, slot: int, power: int) -> Dictionary:
	var expected := expected_spell_effect(spell, power)
	if expected <= 0:
		return {}
	var best: Dictionary = {}
	for endpoint_id: String in _opposed_actor_ids_for_monster(state, monster):
		if not _context.magic_flow().selection().spell_actor_target_is_valid(state, content, monster.id, endpoint_id, spell, power):
			continue
		var ray_ids: Array[String] = _context.magic_flow().ray_spell_actor_ids(state, content, monster.id, endpoint_id, spell, power)
		if ray_ids.is_empty() or ray_ids.any(func(target_id: String) -> bool: return _actor_is_friendly_to_monster(state, monster, target_id) or _target_hard_immune(state, content, target_id, spell)):
			continue
		var drain := ClassicSpellSpecialEffectRules.is_combat_spell_point_drain_spell(spell)
		var score := 340 - spell.cost * power * 3
		for target_id: String in ray_ids:
			score += mini(_target_spell_points(state, target_id), expected) * 6 if drain else expected * 6 + _lethal_bonus(state, target_id, expected)
		if drain and ray_ids.all(func(target_id: String) -> bool: return _target_spell_points(state, target_id) <= 0):
			continue
		best = _prefer(best, {"spellId": spell.id, "spellSlot": slot, "power": power, "targetIds": [endpoint_id], "score": score})
	return best


func _monster_target_score(state: GameState, target_id: String, spell: SpellDefinition, power: int, healing: bool, cure_index: int = -1, effect_index: int = -1, definitions: Dictionary = {}) -> int:
	var expected := expected_spell_effect(spell, power)
	if ClassicSpellSpecialEffectRules.is_combat_spell_point_restore_spell(spell):
		var missing_sp := _target_missing_spell_points(state, target_id, definitions)
		return 620 + mini(missing_sp, expected) * 5 + missing_sp
	if ClassicSpellSpecialEffectRules.is_combat_spell_point_drain_spell(spell):
		return 540 + mini(_target_spell_points(state, target_id), expected) * 6 + _target_spell_points(state, target_id)
	if cure_index >= 0:
		return _condition_cure_score(state, target_id, cure_index)
	if effect_index >= 0:
		if spell.target_type == 5 or spell.cannot == 4:
			var duration := _maximum_condition_duration(spell, power)
			return 520 + (mini(3, duration) if CombatProtectionThreats.is_ward(effect_index) else duration) * 8
		return 420 + expected * 5 + _lethal_bonus(state, target_id, expected) + _maximum_condition_duration(spell, power) * 4
	if healing:
		var missing := _target_missing_health(state, target_id, definitions)
		var health_percent := 100 * _target_health(state, target_id) / maxi(1, _target_maximum_health(state, target_id, definitions))
		return (950 if health_percent <= 35 else 650 if health_percent <= 65 else 180) + mini(missing, expected) * 5
	return 340 + expected * 5 + _lethal_bonus(state, target_id, expected)


func _hook_monster_plan(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, rng: RealmzRng, events: Array[DomainEvent]) -> Dictionary:
	if _context.hooks == null or not _context.hooks.is_active() or definition == null or not definition.script_hooks.has("chooseAiAction"):
		return {}
	var enemies: Array[String] = []
	var allies: Array[String] = []
	for id: String in CombatAiTargetFacts.all_actor_ids(state):
		if id == monster.id:
			continue
		var handle := ("char:" + id) if state.party.character_by_id(id) != null else ("mon:" + id)
		if _actor_is_friendly_to_monster(state, monster, id):
			allies.append(handle)
		else:
			enemies.append(handle)
	var max_hp := maxi(1, ActorEffectiveState.monster_stat(monster, &"maximum_health", content.status_effects))
	var hp_pct := clampi((monster.current_health * 100) / max_hp, 0, 100)
	var decision := _context.hooks.choose_ai_action(state, content, monster, definition, state.combat.turns.round_number, enemies, allies, hp_pct, rng, events)
	var kind_val: Variant = decision.get("kind", "fallback")
	var kind: String = kind_val if kind_val is String else "fallback"
	if kind == "fallback":
		return {}
	var raw_target: Variant = decision.get("target", "")
	var target_str: String = raw_target if raw_target is String else ""
	var target_id := _strip_actor_handle(target_str)
	match kind:
		"pass":
			return {"action": &"pass"}
		"flee":
			return {"action": &"retreat", "targetId": target_id} if not target_id.is_empty() else {"action": &"retreat"}
		"attack", "move":
			return {"action": &"advance", "targetId": target_id} if not target_id.is_empty() else {"action": &"advance"}
		"cast", "summon":
			var spell_val: Variant = decision.get("spellId", "")
			var spell_id: String = spell_val if spell_val is String else ""
			if spell_id.is_empty() or content.magic.spell_by_id(spell_id) == null:
				return {}
			var power_val: Variant = decision.get("powerLevel", 1)
			var power_int: int = power_val if power_val is int else 1
			var power := clampi(power_int, 1, 7)
			var spell_plan: Dictionary = {"spellId": spell_id, "spellSlot": 0, "power": power, "targetIds": [target_id] if not target_id.is_empty() else []}
			var coord_val: Variant = decision.get("coord")
			if coord_val is Dictionary:
				var coord_dict: Dictionary = coord_val
				var cx: Variant = coord_dict.get("x")
				var cy: Variant = coord_dict.get("y")
				if cx is int and cy is int:
					var ix: int = cx
					var iy: int = cy
					var cell := Vector2i(ix, iy)
					spell_plan["coordinate"] = cell
					spell_plan["targetCoordinates"] = [cell]
			return {"action": &"cast", "spellPlan": spell_plan}
	return {}


static func _strip_actor_handle(handle: String) -> String:
	if handle.begins_with("char:"):
		return handle.trim_prefix("char:")
	if handle.begins_with("mon:"):
		return handle.trim_prefix("mon:")
	return handle
