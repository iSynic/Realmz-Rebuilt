## Runs deterministic monster phases, movement, spells, attacks, and retreat.

class_name CombatMonsterAutomation
extends RefCounted

const MONSTER_ATTACK_COMPLETED := 0
const MONSTER_ATTACK_WAITING := 1
const MONSTER_ATTACK_DEATH_MACRO := 2
const MONSTER_ATTACK_FALLBACK := 3
const MONSTER_ATTACK_FAILED := 4
const REACTION_WAITING := 1
const REACTION_DEATH_MACRO := 2
const REACTION_MOVER_DEFEATED := 3
const MAX_MONSTERS: int = 100
const INVALID_COORDINATE := Vector2i(-100_000, -100_000)


class MonsterSpellTargetPlan:
	extends RefCounted

	var selections: Array[SpellTargetSelection] = []
	var target_ids: Array[String] = []
	var area_center := INVALID_COORDINATE
	var area_rotation := 0
	var area_shape := 0


var _context: CombatContext
var _ai_scoring: CombatAiScoring
var _monster_actions: CombatMonsterActions
var _occupancy: CombatOccupancyRules
var _activation_conditions: CombatActivationConditions
var _failure: CombatFlowResult


func _init(context: CombatContext) -> void:
	_context = context
	_ai_scoring = CombatAiScoring.new(context)
	_monster_actions = CombatMonsterActions.new(context)
	_occupancy = CombatOccupancyRules.new(context)
	_activation_conditions = CombatActivationConditions.new(context, _monster_actions)


func monster_actions() -> CombatMonsterActions:
	return _monster_actions


func process_monster_turns(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent]) -> CombatFlowResult:
	_failure = null
	var combat := state.combat
	if combat == null: return CombatFlowResult.from_combat(state.combat, events, true)
	var death_macros := combat.death_macros
	var turns := combat.turns
	var roster := combat.roster
	var actor_statuses := combat.actor_statuses
	if combat.pending_operations.death_macro != null or combat.round_cursor != null or not death_macros.pending_id().is_empty(): return CombatFlowResult.from_combat(state.combat, events)
	# The order may grow while this loop is active when a monster casts a
	# multi-summon or a death macro adds combatants. Bound the scan by the
	# authoritative actor capacities instead of the order's stale entry count.
	var guard := MAX_MONSTERS + state.party.characters().size()
	while guard > 0 and combat.pending_operations.death_macro == null and combat.round_cursor == null and not combat.completed and death_macros.pending_id().is_empty():
		var actor_id := turns.active_actor_id()
		var monster := roster.monster_by_id(actor_id)
		if monster == null:
			var character := state.party.character_by_id(actor_id)
			if character == null or character.current_health <= 0 or combat.battlefield == null or not combat.battlefield.actors.has_actor(character.id):
				if _context.rounds().skip_incapacitated_actor(state, content, actor_id, rng, events):
					break
				guard -= 1
				continue
			var activation := _activation_conditions.process_character(state, content, character, rng, events)
			if _activation_conditions.failure_result != null: return _activation_conditions.failure_result
			if activation == CombatActivationConditions.RETURN: return CombatFlowResult.from_combat(state.combat, events)
			if activation == CombatActivationConditions.BREAK: break
			guard -= 1
			continue
		if monster.current_health <= 0 or combat.battlefield == null or not combat.battlefield.actors.has_actor(monster.id):
			if _context.rounds().skip_incapacitated_actor(state, content, monster.id, rng, events):
				break
			guard -= 1
			continue
		var fresh_activation := turns.active_turn == null
		if fresh_activation:
			actor_statuses.set_guarding(monster.id, true)
			if _monster_turn_start_skips(state, content, monster, rng, events):
				if _context.rounds().advance_turn_and_check_resolved(state, content, rng, events): break
				guard -= 1
				continue
		if ActorEffectiveState.has_monster_condition(monster, ConditionRules.HELPLESS, content.status_effects) or fresh_activation and _activation_conditions.confused_monster_loses_turn(state, monster, rng, events, content.status_effects):
			events.append(DomainEvent.new(&"combat_monster_action", {"actorId": monster.id, "action": "incapacitated"}))
			if _context.rounds().advance_turn_and_check_resolved(state, content, rng, events):
				break
			guard -= 1
			continue
		var definition := content.combat.monster_by_id(monster.definition_id)
		if definition == null:
			return CombatFlowResult.failed(&"missing_monster_definition", "Combat actor '%s' references missing definition '%s'." % [monster.id, monster.definition_id])
		var selected_plan: Dictionary = {}
		var active_turn := _prepare_active_monster_turn(turns, monster, definition, state, content, rng, selected_plan, events)
		if _process_selected_monster_action(state, content, monster, definition, active_turn, rng, events, selected_plan) != MONSTER_ATTACK_COMPLETED:
			return _failure if _failure != null else CombatFlowResult.from_combat(state.combat, events)
		if _context.rounds().advance_turn_and_check_resolved(state, content, rng, events):
			break
		guard -= 1
	return CombatFlowResult.from_combat(state.combat, events, combat.completed)


func _fail(code: StringName, message: String) -> int:
	_failure = CombatFlowResult.failed(code, message)
	return MONSTER_ATTACK_FAILED


func _monster_turn_start_skips(state: GameState, content: RealmzContent, monster: MonsterState, rng: RealmzRng, events: Array[DomainEvent]) -> bool:
	if _context.hooks == null or not _context.hooks.is_active(): return false
	var hook_turn := _context.hooks.on_turn_start(state, content, &"monster", monster.id, state.combat.turns.round_number, rng, events)
	if monster.current_health <= 0:
		remove_defeated_position(state.combat, monster.id, true)
		return true
	if hook_turn.get("skipTurn", false) != true: return false
	events.append(DomainEvent.new(&"combat_monster_action", {"actorId": monster.id, "action": "hook-skipped"}))
	return true


func _prepare_active_monster_turn(turns: CombatTurnSequenceState, monster: MonsterState, definition: MonsterDefinition, state: GameState, content: RealmzContent, rng: RealmzRng, selected_plan: Dictionary, events: Array[DomainEvent] = []) -> CombatTurnState:
	var active_turn := turns.begin_active_turn()
	if active_turn.movement_remaining < 0:
		active_turn.movement_remaining = _monster_actions.movement_allowance(monster, definition, content.status_effects)
	if active_turn.target_id.is_empty() and active_turn.attack_index == 0:
		active_turn.target_id = monster.target_id
	if active_turn.action.is_empty():
		selected_plan.merge(_ai_scoring.choose_monster_plan(state, content, monster, definition, rng, true, events))
		if selected_plan.has("targetId"):
			active_turn.target_id = String(selected_plan["targetId"])
			monster.target_id = active_turn.target_id
		active_turn.action = StringName(selected_plan.get("action", &"advance"))
	return active_turn


func _process_selected_monster_action(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent], selected_plan: Dictionary) -> int:
	match active_turn.action:
		&"advance":
			return _advance_then_retry_cast(state, content, monster, definition, active_turn, rng, events, selected_plan.get("pursuitPlan"))
		&"missile":
			return _process_missile_action(state, content, monster, definition, active_turn, rng, events)
		&"cast":
			return _process_cast_action(state, content, monster, definition, active_turn, rng, events, selected_plan.get("spellPlan", {}))
		&"retreat":
			return process_monster_retreat(state, content, monster, definition, active_turn, rng, events)
		_:
			events.append(DomainEvent.new(&"combat_monster_action", {"actorId": monster.id, "action": String(active_turn.action)}))
			return MONSTER_ATTACK_COMPLETED


func _process_missile_action(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	var result := process_monster_projectile(state, content, monster, definition, active_turn, rng, events)
	if result != MONSTER_ATTACK_FALLBACK:
		return result
	var selected_plan := _ai_scoring.choose_monster_plan(state, content, monster, definition, rng, false)
	active_turn.action = StringName(selected_plan.get("action", &"advance"))
	if active_turn.action == &"cast":
		result = process_monster_cast(state, content, monster, definition, active_turn, rng, events, selected_plan.get("spellPlan", {}))
		if result != MONSTER_ATTACK_FALLBACK:
			return result
	active_turn.action = &"advance"
	return _advance_then_retry_cast(state, content, monster, definition, active_turn, rng, events)


func _process_cast_action(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent], selected_spell: Dictionary) -> int:
	var result := process_monster_cast(state, content, monster, definition, active_turn, rng, events, selected_spell)
	if result != MONSTER_ATTACK_FALLBACK:
		return result
	active_turn.action = &"advance"
	return _advance_then_retry_cast(state, content, monster, definition, active_turn, rng, events)


func _advance_then_retry_cast(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent], pursuit: CombatPursuitPlan = null) -> int:
	var result := process_monster_advance(state, content, monster, definition, active_turn, rng, events, pursuit)
	if result == MONSTER_ATTACK_COMPLETED and monster_can_retry_cast(state, monster, definition, active_turn):
		var retry_result := process_monster_cast(state, content, monster, definition, active_turn, rng, events)
		# A second failed cast has exhausted this activation's cast fallback chain.
		# The advance/contact probe above already supplied the ordinary physical path;
		# do not leak FALLBACK to process_monster_turns(), which would leave this
		# monster as the active actor without a continuation boundary.
		return MONSTER_ATTACK_COMPLETED if retry_result == MONSTER_ATTACK_FALLBACK else retry_result
	return result


func process_monster_cast(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent], selected_spell: Dictionary = {}) -> int:
	active_turn.monster_cast_attempt_count += 1
	if state.monster_spellcasting_blocked or state.combat.actor_statuses.was_attacked(monster.id) or definition.magic_attack_count <= 0:
		return MONSTER_ATTACK_FALLBACK
	if ActorEffectiveState.has_monster_trait(monster, &"berserk", content.status_effects):
		return MONSTER_ATTACK_FALLBACK
	for condition: int in [ConditionRules.STUPID, ConditionRules.CONFUSED, ConditionRules.SILENCED, ConditionRules.HELPLESS]:
		if ActorEffectiveState.has_monster_condition(monster, condition, content.status_effects):
			return MONSTER_ATTACK_FALLBACK
	var did_cast := active_turn.spell_cast_count > 0
	while active_turn.spell_cast_count < definition.magic_attack_count:
		var ai_plan: Dictionary = selected_spell if not selected_spell.is_empty() else _ai_scoring.best_monster_spell_plan(state, content, monster, definition)
		selected_spell = {}
		if ai_plan.is_empty():
			break
		var spell := content.magic.spell_by_id(String(ai_plan["spellId"]))
		if spell == null: return _fail(&"missing_monster_spell", "Actor '%s' selected missing spell '%s'." % [monster.id, ai_plan["spellId"]])
		var range_power := int(ai_plan["power"])
		var cost_power := range_power
		if ClassicSpellSourceRules.is_zero_cost_monster_projectile_spell(spell):
			range_power = rng.draw(7, StringName("combat.monster-spell-projectile.%s.range-power" % monster.id))
			cost_power = 1
		var summon_spell: bool = CombatFlowSummoning.is_summon_spell(spell)
		if summon_spell:
			var target_coordinates: Array[Vector2i] = []
			target_coordinates.assign(ai_plan.get("targetCoordinates", []))
			if target_coordinates.is_empty():
				break
			state.combat.actor_statuses.set_guarding(monster.id, false)
			active_turn.movement_remaining = 0
			var casts_before := active_turn.spell_cast_count
			var summon_result: CombatFlowResult = _context.summoning().cast_monster_summon(state, content, monster, spell, cost_power, rng, target_coordinates)
			if not summon_result.ok:
				return _fail(summon_result.error_code, summon_result.error_message)
			events.append_array(summon_result.events)
			if active_turn.spell_cast_count == casts_before:
				return _fail(&"monster_summon_not_committed", "Actor '%s' selected summon '%s' without a committed cast." % [monster.id, spell.id])
			did_cast = true
			continue
		var target_plan := _prepare_monster_spell_targets(state, content, monster, spell, cost_power, ai_plan)
		if target_plan.selections.is_empty():
			if did_cast:
				break
			return MONSTER_ATTACK_FALLBACK
		var cast_level := spell.classic_tier()
		if cast_level < 0 or cast_level > 6:
			return _fail(&"invalid_monster_spell_tier", "Actor '%s' selected spell '%s' with invalid Classic tier %d." % [monster.id, spell.id, cast_level])
		state.combat.actor_statuses.set_guarding(monster.id, false)
		active_turn.movement_remaining = 0
		if not _execute_monster_spell(state, content, monster, definition, spell, cost_power, range_power, cast_level, target_plan, rng, events):
			if _failure != null: return MONSTER_ATTACK_FAILED
			if did_cast:
				break
			return MONSTER_ATTACK_FALLBACK
		if _failure != null: return MONSTER_ATTACK_FAILED
		active_turn.spell_cast_count += 1
		if spell.target_type not in [9, 10, 12]: state.combat.classic_blank_rounds = 0
		did_cast = true
	return _finish_monster_cast(state, content, monster, did_cast, events)


func _prepare_monster_spell_targets(state: GameState, content: RealmzContent, monster: MonsterState, spell: SpellDefinition, power: int, ai_plan: Dictionary) -> MonsterSpellTargetPlan:
	var plan := MonsterSpellTargetPlan.new()
	if spell.target_type in [3, 4]:
		plan.area_center = ai_plan.get("coordinate", INVALID_COORDINATE)
		plan.area_rotation = int(ai_plan.get("rotation", 0))
		plan.area_shape = _context.spell_areas.shape_for(spell, power, plan.area_rotation)
		plan.selections = _monster_area_spell_selections(state, content, plan.area_center, plan.area_shape)
		return plan
	if spell.target_type == 5:
		plan.area_center = state.combat.battlefield.actors.actor_position(monster.id)
		plan.area_shape = 1
	for target_id: String in ai_plan["targetIds"]:
		plan.target_ids.append(target_id)
	if spell.target_type == 6:
		plan.target_ids = _context.magic_flow().ray_spell_actor_ids(state, content, monster.id, plan.target_ids[0], spell, power)
	for target_id: String in plan.target_ids:
		var selection := _monster_spell_target_selection(state, content, target_id)
		if selection != null:
			plan.selections.append(selection)
	return plan


func _execute_monster_spell(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, spell: SpellDefinition, cost_power: int, range_power: int, cast_level: int, target_plan: MonsterSpellTargetPlan, rng: RealmzRng, events: Array[DomainEvent]) -> bool:
	var created_fields: Array[RefCounted] = []
	var persistent_field: RefCounted = null
	if ClassicSpellConditionRules.is_combat_persistent_field_spell(spell):
		persistent_field = _context.fields().queue_persistent_field(state.combat, monster.id, spell, cost_power, cast_level, rng, target_plan.area_center, target_plan.area_rotation, target_plan.area_shape)
		if persistent_field == null:
			events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "cast", "spellId": spell.id, "reason": "persistent-field-queue-limit"}))
			return false
	if ClassicSpellConditionRules.is_combat_single_actor_field_spell(spell):
		var actor_field: RefCounted = _context.fields().queue_single_actor_field(state, monster.id, target_plan.target_ids[0], spell, cost_power, cast_level, rng)
		if actor_field != null:
			created_fields.append(actor_field)
	var prev_magic_hooks := _context.magic.set_hook_context(RuleHookContext.active(state, content, _context.hooks, events))
	var resolutions := _resolve_monster_spell(state, content, monster, definition, spell, cost_power, cast_level, target_plan, rng, created_fields)
	_context.magic.set_hook_context(prev_magic_hooks)
	if resolutions == null or not resolutions.cast:
		if resolutions != null and not resolutions.error_code.is_empty():
			_fail(resolutions.error_code, resolutions.error_message)
			return false
		_fail(&"monster_spell_execution_failed", "Actor '%s' could not execute its selected legal spell '%s' at power %d." % [monster.id, spell.id, cost_power])
		return false
	if persistent_field != null:
		created_fields.append(persistent_field)
	_context.fields().append_created_events(events, created_fields, "classic-monster")
	CombatSpellEventBuilder.append_sound(events, spell.sound_start, "classic-monster-spell-start")
	CombatSpellEventBuilder.append_cast(events, monster.id, spell, resolutions, target_plan.area_center, target_plan.area_shape, "classic-monster")
	_append_monster_spell_resolution_events(state, content, monster, spell, resolutions, cost_power, range_power, cast_level, target_plan.area_center, target_plan.area_shape, events)
	return true


func _resolve_monster_spell(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, spell: SpellDefinition, power: int, cast_level: int, target_plan: MonsterSpellTargetPlan, rng: RealmzRng, created_fields: Array[RefCounted]) -> GroupSpellResolution:
	if spell.target_type in [3, 4]:
		return _context.magic.resolve_monster_group_spell(monster, definition, target_plan.selections, spell, power, cast_level, rng, true, true, _monster_polymorph_context(state, content), true, content.status_effects)
	if spell.target_type in [9, 10, 12]:
		return _context.magic.resolve_monster_group_spell(monster, definition, target_plan.selections, spell, power, cast_level, rng, false, true, _monster_polymorph_context(state, content), false, content.status_effects)
	if spell.target_type == 0:
		var callback: Callable = _context.fields().repeated_field_callback(state, spell, monster.id, target_plan.target_ids, power, cast_level, rng, created_fields)
		return _context.magic.resolve_monster_repeated_spell(monster, definition, target_plan.selections, spell, power, cast_level, rng, callback, true, false, content.status_effects)
	if spell.target_type == 6:
		return _context.magic.resolve_monster_ray_spell(monster, definition, target_plan.selections, spell, power, cast_level, rng, content.status_effects)
	return _context.magic.resolve_monster_targeted_spell(monster, definition, target_plan.selections[0], spell, power, cast_level, rng, _monster_polymorph_context(state, content), content.status_effects)


static func _monster_polymorph_context(state: GameState, content: RealmzContent) -> MonsterPolymorphContext:
	return MonsterPolymorphContext.new(content, state.monster_set, state.difficulty, state.clock.day())


func _append_monster_spell_resolution_events(state: GameState, content: RealmzContent, monster: MonsterState, spell: SpellDefinition, resolutions: GroupSpellResolution, cost_power: int, range_power: int, cast_level: int, area_center: Vector2i, area_shape: int, events: Array[DomainEvent]) -> void:
	for index: int in resolutions.resolutions.size():
		var resolution := resolutions.resolutions[index]
		var resolved_target_id := resolutions.target_ids[index]
		var selected_target_id := resolutions.selected_target_ids[index]
		var target_kind := resolutions.target_kinds[index]
		var reflected := resolutions.reflected_targets[index]
		if resolution.damage > 0 or (resolution.damage < 0 and target_kind == &"monster"):
			state.combat.actor_statuses.mark_attacked(resolved_target_id)
		if resolution.clears_character_target:
			state.combat.turns.set_character_target(resolved_target_id, "")
		CombatSpellEventBuilder.append_projectile(events, monster.id, resolved_target_id, spell, "classic-monster")
		CombatSpellEventBuilder.append_sound(events, spell.sound_end, "classic-monster-spell-result")
		if resolution.target_defeated:
			CombatActionEvents.append_defeat_audio(events, resolved_target_id)
		var payload := {"actorId": monster.id, "targetId": resolved_target_id, "selectedTargetId": selected_target_id, "targetKind": String(target_kind), "spellId": spell.id, "targetType": spell.target_type, "power": cost_power, "rangePower": range_power, "classicTier": cast_level, "reflected": reflected, "resisted": resolution.resisted, "saved": resolution.saved, "damage": resolution.damage, "healing": maxi(0, -resolution.damage), "duration": resolution.duration, "defeated": resolution.target_defeated, "source": "classic-monster", "detectedMagicItemCount": resolution.detected_magic_item_count}
		if resolution.spell_point_delta != 0 or ClassicSpellSpecialEffectRules.is_combat_spell_point_restore_spell(spell) or ClassicSpellSpecialEffectRules.is_combat_spell_point_drain_spell(spell):
			payload["spellPointDelta"] = resolution.spell_point_delta
		if resolution.cleared_condition >= 0:
			payload["clearedCondition"] = resolution.cleared_condition
		if resolution.applied_condition >= 0:
			payload["appliedCondition"] = resolution.applied_condition
		if resolution.allegiance_changed:
			payload["traitorBefore"] = resolution.target_traitor_before
			payload["traitorAfter"] = resolution.target_traitor_after
		CombatSpellEventBuilder.append_helpless_state(payload, resolution)
		if not resolution.transformed_definition_after.is_empty():
			payload["transformedDefinitionBefore"] = resolution.transformed_definition_before
			payload["transformedDefinitionAfter"] = resolution.transformed_definition_after
		if area_shape > 0:
			payload["areaCenter"] = [area_center.x, area_center.y]
			payload["areaShape"] = area_shape
		CombatSpellEventBuilder.append_resolution_effect(payload, spell, index, resolutions.resolutions.size(), resolution.target_defeated)
		events.append(DomainEvent.new(&"combat_spell_resolved", payload))
		if not resolution.target_defeated:
			continue
		if target_kind == &"character":
			_context.actions().mark_character_bleeding(state, state.party.character_by_id(resolved_target_id), true)
			remove_defeated_position(state.combat, resolved_target_id, true)
		else:
			_handle_monster_spell_defeat(state, content, monster, resolved_target_id, events)


func _handle_monster_spell_defeat(state: GameState, content: RealmzContent, caster: MonsterState, target_id: String, events: Array[DomainEvent]) -> void:
	var defeated_monster := state.combat.roster.monster_by_id(target_id)
	var defeated_definition := content.combat.monster_by_id(defeated_monster.definition_id) if defeated_monster != null else null
	var queued := CombatDeathMacroOperations.queue_spell(state.combat, defeated_monster, defeated_definition)
	if not queued and defeated_definition != null and defeated_definition.has_death_macro():
		_fail(&"invalid_spell_death_macro_queue", "Actor '%s' could not queue defeated actor '%s' death macro." % [caster.id, target_id])
	# Castle continues after reflection kills the caster, so retain its anchor until
	# the spell sequence and queued death macros have both finished.
	remove_defeated_position(state.combat, target_id, not queued and target_id != caster.id)


func _finish_monster_cast(state: GameState, content: RealmzContent, monster: MonsterState, did_cast: bool, events: Array[DomainEvent]) -> int:
	if not state.combat.death_macros.pending_id().is_empty():
		if not state.combat.death_macros.begin_sequence(monster.id, true) or not CombatDeathMacroOperations.request_next(state.combat, content, events):
			return _fail(&"invalid_spell_death_macro_queue", "Actor '%s' could not begin its spell death-macro sequence." % monster.id)
		return MONSTER_ATTACK_DEATH_MACRO
	if monster.current_health <= 0:
		remove_defeated_position(state.combat, monster.id, true)
	return MONSTER_ATTACK_COMPLETED if did_cast else MONSTER_ATTACK_FALLBACK


func _monster_area_spell_selections(state: GameState, content: RealmzContent, center: Vector2i, shape: int) -> Array[SpellTargetSelection]:
	var selected_ids: Dictionary = {}
	for offset: Vector2i in _context.spell_areas.pattern(shape):
		var actor_id := state.combat.battlefield.actors.actor_at(center + offset)
		if not actor_id.is_empty():
			selected_ids[actor_id] = true
	var result: Array[SpellTargetSelection] = []
	for character: CharacterState in state.party.characters():
		if selected_ids.has(character.id) and character.current_health > 0 and state.combat.battlefield.actors.has_actor(character.id):
			result.append(SpellTargetSelection.for_character(character))
	for monster: MonsterState in state.combat.roster.monsters():
		if not selected_ids.has(monster.id) or monster.current_health <= 0 or not state.combat.battlefield.actors.has_actor(monster.id):
			continue
		var definition := content.combat.monster_by_id(monster.definition_id)
		if definition != null:
			result.append(SpellTargetSelection.for_monster(monster, definition))
	return result


static func _monster_spell_target_selection(state: GameState, content: RealmzContent, target_id: String) -> SpellTargetSelection:
	var character := state.party.character_by_id(target_id)
	if character != null:
		return SpellTargetSelection.for_character(character)
	var monster := state.combat.roster.monster_by_id(target_id)
	var definition := content.combat.monster_by_id(monster.definition_id) if monster != null else null
	return SpellTargetSelection.for_monster(monster, definition) if definition != null else null


static func monster_can_retry_cast(state: GameState, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState) -> bool:
	return definition.cast_percent != 0 and not active_turn.physical_action_committed and active_turn.spell_cast_count == 0 and active_turn.monster_cast_attempt_count < 2 and monster.current_health > 0 and not state.combat.actor_statuses.was_attacked(monster.id) and not state.monster_spellcasting_blocked


static func monster_spell_unavailable_reason(spell: SpellDefinition) -> String:
	if ClassicSpellDispositionRules.combat_monster_disposition(spell) != ClassicSpellDispositionRules.DISPOSITION_EXECUTABLE:
		return ClassicSpellDispositionRules.unsupported_reason(spell, &"combat-monster")
	return ""


static func is_source_backed_combat_healing_spell(spell: SpellDefinition) -> bool:
	return ClassicSpellConditionRules.is_combat_healing_spell(spell)


func process_monster_advance(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent], pursuit: CombatPursuitPlan = null) -> int:
	var combat := state.combat
	var terrain_set := _monster_actions.battle_terrain_set(content, combat.battlefield)
	if terrain_set == null:
		events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "advance", "reason": "missing-battle-terrain"}))
		active_turn.movement_remaining = 0
		return MONSTER_ATTACK_COMPLETED
	if pursuit != null and not _context.reactions().guarding_hostiles(state, monster.id, Vector2i(-1, -1), content.status_effects).is_empty(): pursuit = null
	var contact_result := _begin_monster_contact(state, content, monster, rng, events)
	if contact_result == REACTION_WAITING:
		return MONSTER_ATTACK_WAITING
	if contact_result == REACTION_DEATH_MACRO:
		return MONSTER_ATTACK_DEATH_MACRO
	if contact_result == REACTION_MOVER_DEFEATED:
		return MONSTER_ATTACK_COMPLETED
	var operation_guard := 512
	var visited_anchors: Array[Vector2i] = [combat.battlefield.actors.actor_position(monster.id)]
	while operation_guard > 0 and (active_turn.movement_remaining > 0 or active_turn.attack_index < _monster_actions.attack_limit(monster, definition, content.status_effects)):
		var adjacent_attack_result := _process_adjacent_monster_attacks(state, content, monster, definition, active_turn, rng, events)
		if adjacent_attack_result != MONSTER_ATTACK_FALLBACK:
			return adjacent_attack_result
		if active_turn.movement_remaining <= 0:
			return MONSTER_ATTACK_COMPLETED
		if not _refresh_monster_advance_target(state, monster, active_turn):
			active_turn.movement_remaining = 0
			events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "advance", "reason": "no-opposed-target"}))
			return MONSTER_ATTACK_COMPLETED
		var origin := combat.battlefield.actors.actor_position(monster.id)
		var probe := pursuit.initial_step(combat.battlefield, monster.id, active_turn.target_id, active_turn.movement_remaining, active_turn.attack_index < _monster_actions.attack_limit(monster, definition, content.status_effects), visited_anchors) if pursuit != null else null
		pursuit = null
		if probe == null: probe = _probe_monster_advance_step(state, content, monster, definition, terrain_set, active_turn, visited_anchors)
		if not probe.allowed:
			active_turn.target_id = ""
			monster.target_id = ""
			active_turn.movement_remaining = 0
			events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "advance", "reason": String(probe.reason)}))
			return MONSTER_ATTACK_COMPLETED
		combat.pending_reaction = CombatReactionState.new(CombatReactionState.MONSTER_MOVE, monster.id, origin, probe.destination, probe.movement_cost)
		combat.pending_reaction.set_phase(CombatReactionState.WITHDRAWAL, [])
		var movement_result := _context.reactions().continue_pending_reaction(state, content, rng, events)
		if movement_result == REACTION_WAITING:
			return MONSTER_ATTACK_WAITING
		if movement_result == REACTION_DEATH_MACRO:
			return MONSTER_ATTACK_DEATH_MACRO
		if movement_result == REACTION_MOVER_DEFEATED:
			return MONSTER_ATTACK_COMPLETED
		var settled_anchor := combat.battlefield.actors.actor_position(monster.id)
		if not visited_anchors.has(settled_anchor):
			visited_anchors.append(settled_anchor)
		if monster_can_retry_cast(state, monster, definition, active_turn):
			var casting_position_plan := _ai_scoring.best_monster_spell_plan(state, content, monster, definition)
			if not casting_position_plan.is_empty():
				var cast_result := process_monster_cast(state, content, monster, definition, active_turn, rng, events, casting_position_plan)
				if cast_result != MONSTER_ATTACK_FALLBACK: return cast_result
		operation_guard -= 1
	if operation_guard == 0:
		active_turn.movement_remaining = 0
		events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "advance", "reason": "monster-movement-budget-exhausted"}))
	return MONSTER_ATTACK_COMPLETED


func _process_adjacent_monster_attacks(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	if _monster_actions.attack_limit(monster, definition, content.status_effects) <= 0:
		return MONSTER_ATTACK_FALLBACK
	var adjacent_ids := hostile_adjacent_ids(state, monster.id)
	if adjacent_ids.is_empty():
		return MONSTER_ATTACK_FALLBACK
	if (active_turn.attack_index == 0 and not active_turn.physical_action_committed) or not adjacent_ids.has(active_turn.target_id):
		active_turn.target_id = _monster_actions.select_adjacent_target(state, monster, rng)
		monster.target_id = active_turn.target_id
	while active_turn.attack_index < _monster_actions.attack_limit(monster, definition, content.status_effects):
		if monster.current_health <= 0:
			return MONSTER_ATTACK_COMPLETED
		var attack_result := resolve_monster_attack_row(state, content, monster, definition, active_turn.attack_index, active_turn, rng, events)
		if attack_result != MONSTER_ATTACK_COMPLETED:
			return attack_result
	return MONSTER_ATTACK_COMPLETED


func _begin_monster_contact(state: GameState, content: RealmzContent, monster: MonsterState, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	var origin := state.combat.battlefield.actors.actor_position(monster.id)
	state.combat.pending_reaction = CombatReactionState.new(CombatReactionState.MONSTER_CONTACT, monster.id, origin, origin, 0)
	state.combat.pending_reaction.set_phase(CombatReactionState.GUARD_AFTER, _context.reactions().guarding_hostiles(state, monster.id, Vector2i(-1, -1), content.status_effects))
	return _context.reactions().continue_pending_reaction(state, content, rng, events)


func _refresh_monster_advance_target(state: GameState, monster: MonsterState, active_turn: CombatTurnState) -> bool:
	if not _monster_actions.target_is_available(state, monster, active_turn.target_id):
		active_turn.target_id = ""
		for character: CharacterState in state.party.characters():
			if _monster_actions.target_is_available(state, monster, character.id):
				active_turn.target_id = character.id
				break
		if active_turn.target_id.is_empty():
			for candidate: MonsterState in state.combat.roster.monsters():
				if _monster_actions.target_is_available(state, monster, candidate.id):
					active_turn.target_id = candidate.id
					break
	monster.target_id = active_turn.target_id
	return not active_turn.target_id.is_empty()


func _probe_monster_advance_step(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, terrain_set: BattleTerrainSetDefinition, active_turn: CombatTurnState, visited_anchors: Array[Vector2i]) -> BattlefieldStepResult:
	var route_targets: Array[String] = [active_turn.target_id]
	var pursuit_goals := CombatPursuitGoals.new(_context)
	var profiles := pursuit_goals.monster_profiles(state, content, monster, definition)
	var anchors := pursuit_goals.firing_anchors(state, content, monster.id, active_turn.target_id, profiles)
	if active_turn.attack_index < _monster_actions.attack_limit(monster, definition, content.status_effects) and anchors.has(state.combat.battlefield.actors.actor_position(monster.id)):
		anchors.clear()
	return _context.battlefield.probe_path_step_toward_actors(state.combat.battlefield, terrain_set, monster.id, route_targets, active_turn.movement_remaining, [], visited_anchors, anchors, active_turn.attack_index < _monster_actions.attack_limit(monster, definition, content.status_effects))


func process_monster_projectile(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	var result := _monster_actions.process_projectile(state, content, monster, definition, active_turn, rng, events)
	if result == MONSTER_ATTACK_FAILED:
		return _fail(&"combat_monster_projectile_failed", "Monster '%s' projectile item '%s' failed validation or resolution." % [monster.id, definition.item_id_at(1)])
	return result


func process_monster_retreat(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	var combat := state.combat
	var terrain_set := _monster_actions.battle_terrain_set(content, combat.battlefield)
	if terrain_set == null:
		events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "retreat", "reason": "missing-battle-terrain"}))
		active_turn.movement_remaining = 0
		return MONSTER_ATTACK_COMPLETED
	if not _monster_actions.target_is_available(state, monster, active_turn.target_id):
		active_turn.target_id = _monster_actions.select_visible_target(state, monster, terrain_set, rng)
		monster.target_id = active_turn.target_id
		if active_turn.target_id.is_empty():
			active_turn.movement_remaining = 0
			events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "retreat", "reason": "no-visible-opponent"}))
			return MONSTER_ATTACK_COMPLETED
	var operation_guard := 512
	while operation_guard > 0 and active_turn.movement_remaining > 0 and monster.current_health > 0:
		var origin := combat.battlefield.actors.actor_position(monster.id)
		var target_coordinate := combat.battlefield.actors.actor_position(active_turn.target_id)
		var probe := _context.battlefield.probe_monster_step_away(combat.battlefield, terrain_set, monster.id, target_coordinate, active_turn.movement_remaining, rng)
		if not probe.allowed:
			active_turn.movement_remaining = 0
			events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "retreat", "reason": String(probe.reason)}))
			return MONSTER_ATTACK_COMPLETED
		combat.pending_reaction = CombatReactionState.new(CombatReactionState.MONSTER_RETREAT, monster.id, origin, probe.destination, probe.movement_cost)
		combat.pending_reaction.set_origin_hostiles(hostile_adjacent_ids(state, monster.id))
		combat.pending_reaction.set_phase(CombatReactionState.WITHDRAWAL, _context.reactions().withdrawal_hostiles(state, combat.pending_reaction, content.status_effects))
		var reaction_result := _context.reactions().continue_pending_reaction(state, content, rng, events)
		if reaction_result == REACTION_WAITING:
			return MONSTER_ATTACK_WAITING
		if reaction_result == REACTION_DEATH_MACRO:
			return MONSTER_ATTACK_DEATH_MACRO
		if reaction_result == REACTION_MOVER_DEFEATED:
			return MONSTER_ATTACK_COMPLETED
		operation_guard -= 1
	if operation_guard == 0:
		active_turn.movement_remaining = 0
		events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": monster.id, "action": "retreat", "reason": "monster-movement-budget-exhausted"}))
	return MONSTER_ATTACK_COMPLETED


func retreating_monster_reached_edge(state: GameState, content: RealmzContent, monster_id: String, destination: Vector2i, events: Array[DomainEvent]) -> bool:
	return _monster_actions.retreat_reached_edge(state, content, monster_id, destination, events)


func resolve_monster_attack_row(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, attack_index: int, active_turn: CombatTurnState, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	var combat := state.combat
	_monster_actions.prepare_melee_weapon(monster, definition, content)
	if not _monster_actions.target_is_available(state, monster, active_turn.target_id) or not _context.battlefield.are_adjacent(combat.battlefield, monster.id, active_turn.target_id):
		active_turn.target_id = _monster_actions.select_adjacent_target(state, monster, rng)
		monster.target_id = active_turn.target_id
	if active_turn.target_id.is_empty():
		active_turn.attack_index = _monster_actions.attack_limit(monster, definition, content.status_effects)
		return MONSTER_ATTACK_COMPLETED
	active_turn.attack_index += 1
	active_turn.physical_action_committed = true
	active_turn.classic_physical_active = true
	combat.actor_statuses.set_guarding(monster.id, false)
	var character_target := state.party.character_by_id(active_turn.target_id)
	if character_target != null:
		return _resolve_attack_against_character(state, content, monster, definition, attack_index if attack_index < definition.attack_count else 0, active_turn, character_target, rng, events)
	var monster_target := combat.roster.monster_by_id(active_turn.target_id)
	if monster_target == null:
		active_turn.target_id = ""
		return MONSTER_ATTACK_COMPLETED
	return _resolve_attack_against_monster(state, content, monster, definition, attack_index if attack_index < definition.attack_count else 0, active_turn, monster_target, rng, events)


func _resolve_attack_against_character(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, attack_index: int, active_turn: CombatTurnState, target: CharacterState, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	var race := content.characters.race_by_id(target.race_id)
	var caste := content.characters.caste_by_id(target.caste_id)
	var equipment := _context.equipment.combat_equipment(target, content.items.definitions(), content.status_effects)
	var defender_luck := equipment.effective_luck if equipment.valid else ActorEffectiveState.character_stat(target, &"luck", content.status_effects)
	var weapon := content.items.item_by_id(monster.weapon_id) if not monster.weapon_id.is_empty() else null
	var defender_armor := equipment.effective_armor if equipment.valid else ActorEffectiveState.character_stat(target, &"armor", content.status_effects)
	var charm_bonus := 50 if state.party.conditions.is_active(ConditionRules.PARTY_CHARM_RESISTANCE) else 0
	var attack_context := MonsterAttackContext.new(weapon, state.clock.day(), false, defender_luck, state.party.conditions.is_active(ConditionRules.PARTY_DRAGON_HIDE), defender_armor)
	state.combat.classic_blank_rounds = 0
	var resolution := _context.combat.resolve_monster_attack(monster, definition, attack_index, target, race, caste, rng, charm_bonus, attack_context, true, content.status_effects, RuleHookContext.active(state, content, _context.hooks, events))
	if resolution.total_damage() > 0:
		state.combat.actor_statuses.mark_attacked(target.id)
	if resolution.fumbled:
		_context.actions().events().commit_monster_fumble(monster, events)
	if resolution.special_handled:
		_context.actions().events().append_monster_special_events(events, monster.id, target.id, &"character", resolution)
		if resolution.aging != null and resolution.aging.changed_group():
			var update := resolution.aging.update_body(target, race)
			state.combat.pending_operations.age_updates.append(update)
			events.append(DomainEvent.new(&"character_age_changed", update.to_data()))
			state.combat.pending_monster_attack = PendingMonsterAttack.new(monster.id, target.id, active_turn.action, resolution.damage, resolution.chance, resolution.roll, resolution.weapon_condition_index, resolution.weapon_condition_before, resolution.weapon_condition_after, resolution.physical_feedback_sound_id)
			return MONSTER_ATTACK_WAITING
	_context.actions().events().append_monster_physical_feedback(events, resolution.physical_feedback_sound_id)
	_context.actions().events().append_monster_attack_audio(events, monster, definition, attack_index, weapon, resolution, rng, target.id)
	var attack_event := DomainEvent.new(&"combat_attack_resolved", {"actorId": monster.id, "targetId": target.id, "action": String(active_turn.action), "attackIndex": attack_index, "hit": resolution.hit, "damage": resolution.total_damage(), "defeated": resolution.killed, "chance": resolution.chance, "roll": resolution.roll})
	CombatActionEvents.append_helpless_condition_state(attack_event.payload, resolution.weapon_condition_index, resolution.weapon_condition_before, resolution.weapon_condition_after)
	_context.actions().events().append_physical_result_effect(attack_event, resolution.hit, weapon != null)
	CombatElementalFeedback.append_attack(attack_event, resolution)
	events.append(attack_event)
	_context.actions().mark_character_bleeding(state, target, resolution.killed)
	remove_defeated_position(state.combat, target.id, resolution.killed)
	if resolution.killed:
		active_turn.target_id = ""
		monster.target_id = ""
	return MONSTER_ATTACK_COMPLETED


func _resolve_attack_against_monster(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, attack_index: int, active_turn: CombatTurnState, target: MonsterState, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	var target_definition := content.combat.monster_by_id(target.definition_id)
	var weapon := content.items.item_by_id(monster.weapon_id) if not monster.weapon_id.is_empty() else null
	var attack_context := MonsterAttackContext.new(weapon, state.clock.day())
	state.combat.classic_blank_rounds = 0
	var resolution := _context.combat.resolve_monster_attack_monster(monster, definition, attack_index, target, target_definition, rng, attack_context, true, content.status_effects, RuleHookContext.active(state, content, _context.hooks, events))
	if resolution.total_damage() > 0:
		state.combat.actor_statuses.mark_attacked(target.id)
	if resolution.fumbled:
		_context.actions().events().commit_monster_fumble(monster, events)
	if resolution.special_handled:
		_context.actions().events().append_monster_special_events(events, monster.id, target.id, &"monster", resolution)
	_context.actions().events().append_monster_attack_audio(events, monster, definition, attack_index, weapon, resolution, rng, target.id)
	var monster_attack_event := DomainEvent.new(&"combat_attack_resolved", {"actorId": monster.id, "targetId": target.id, "action": String(active_turn.action), "attackIndex": attack_index, "hit": resolution.hit, "damage": resolution.total_damage(), "defeated": resolution.killed, "chance": resolution.chance, "roll": resolution.roll})
	CombatActionEvents.append_helpless_condition_state(monster_attack_event.payload, resolution.weapon_condition_index, resolution.weapon_condition_before, resolution.weapon_condition_after)
	CombatActionEvents.append_weapon_requirement_block(monster_attack_event.payload, resolution)
	_context.actions().events().append_physical_result_effect(monster_attack_event, resolution.hit, weapon != null)
	CombatElementalFeedback.append_attack(monster_attack_event, resolution)
	events.append(monster_attack_event)
	CombatActionEvents.commit_creature_disarm(monster, resolution, events)
	if resolution.killed:
		active_turn.target_id = ""
		monster.target_id = ""
		var death_macro_requested := CombatDeathMacroOperations.request_immediate(state.combat, target, target_definition, events)
		remove_defeated_position(state.combat, target.id, not death_macro_requested)
		if death_macro_requested:
			if active_turn.attack_index >= _monster_actions.attack_limit(monster, definition):
				_context.rounds().advance_turn(state, content, rng, events)
			return MONSTER_ATTACK_DEATH_MACRO
	return MONSTER_ATTACK_COMPLETED


func hostile_adjacent_ids(state: GameState, actor_id: String, anchor_override: Vector2i = Vector2i(-1, -1)) -> Array[String]:
	return _occupancy.hostile_adjacent_ids(state, actor_id, anchor_override)


func hostile_contact_target_id(state: GameState, actor_id: String, destination_or_target: Variant) -> String:
	return _occupancy.hostile_contact_target_id(state, actor_id, destination_or_target)


static func remove_defeated_position(combat: CombatState, actor_id: String, defeated: bool) -> void:
	CombatOccupancyRules.remove_defeated_position(combat, actor_id, defeated)


static func remove_all_defeated_positions(state: GameState) -> void:
	CombatOccupancyRules.remove_all_defeated_positions(state)
