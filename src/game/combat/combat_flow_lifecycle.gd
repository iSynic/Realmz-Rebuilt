## Implements deterministic combat flow lifecycle rules without presentation dependencies.

class_name CombatFlowLifecycle
extends RefCounted

## Owns battle setup, initiative changes, round effects, and battle completion.


const MONSTER_ATTACK_COMPLETED := 0
const MONSTER_ATTACK_WAITING := 1
const MONSTER_ATTACK_DEATH_MACRO := 2
const MONSTER_ATTACK_FALLBACK := 3
const REACTION_COMPLETED := 0
const REACTION_WAITING := 1
const REACTION_DEATH_MACRO := 2
const REACTION_MOVER_DEFEATED := 3
const MAX_AUTO_OPERATIONS: int = 256
const INVALID_COORDINATE := Vector2i(-100_000, -100_000)
const CHARACTER_FUMBLE_SOUNDS: Array[Dictionary] = [
	{"soundId": 10121, "waitForCompletion": true},
	{"soundId": 10123, "waitForCompletion": true},
	{"soundId": 655, "waitForCompletion": false},
]
const MONSTER_FUMBLE_SOUNDS: Array[Dictionary] = [
	{"soundId": 10121, "waitForCompletion": true},
	{"soundId": 655, "waitForCompletion": true},
]


class ResumedAgeAttack extends RefCounted:
	var combat: CombatState
	var pending: PendingMonsterAttack
	var defeated := false

var _context: CombatContext
var boundary: CombatRoundBoundary


func _init(context: CombatContext) -> void:
	_context = context
	boundary = CombatRoundBoundary.new(context)

func advance_turn(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if state == null or state.combat == null:
		return
	var ending_actor_id := state.combat.turns.active_actor_id()
	if not ending_actor_id.is_empty() and content != null:
		var ending_char := state.party.character_by_id(ending_actor_id)
		var ending_mon := state.combat.roster.monster_by_id(ending_actor_id) if ending_char == null else null
		var ending_alive := (ending_char != null and ending_char.current_health > 0) or (ending_mon != null and ending_mon.current_health > 0)
		if ending_alive:
			var actor_kind := &"character" if ending_char != null else &"monster"
			if _context.hooks != null and _context.hooks.is_active():
				_context.hooks.on_turn_end(state, content, actor_kind, ending_actor_id, state.combat.turns.round_number, rng, events)
			if _context.status_effects != null:
				_context.status_effects.tick_actor_turn_end(state, content, actor_kind, ending_actor_id, rng, events)
	var round_advanced := state.combat.advance_turn()
	after_turn_changed(state, content, rng, events, round_advanced)


func after_turn_changed(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent], round_advanced: bool) -> void:
	for field: RefCounted in state.combat.spell_runtime.decay_persistent_fields_for_phase(state.combat.turns.turn_index):
		events.append(DomainEvent.new(&"combat_persistent_field_expired", {"slot": field.slot, "spellId": field.spell_id, "center": [field.center.x, field.center.y], "shape": field.shape, "queueIcon": field.queue_icon, "source": "classic"}))
	if round_advanced:
		boundary.begin(state, content, rng, events)


func advance_turn_and_check_resolved(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent]) -> bool:
	advance_turn(state, content, rng, events)
	return finish_if_resolved(state, content, events)


func skip_incapacitated_actor(state: GameState, content: RealmzContent, actor_id: String, rng: RealmzRng, events: Array[DomainEvent]) -> bool:
	if state != null and state.combat != null and state.combat.battlefield != null and state.combat.battlefield.actors.has_actor(actor_id):
		_context.automation().remove_defeated_position(state.combat, actor_id, true)
	advance_turn(state, content, rng, events)
	return finish_if_resolved(state, content, events)


func process_bleeding_round(state: GameState, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	for character: CharacterState in state.party.characters():
		boundary.process_character_bleeding(state, character, rng, events)
	boundary.append_bleeding_warning(state, rng, events)


func continue_after_monster_death_macro(state: GameState, content: RealmzContent, rng: RealmzRng, completed_combatant_id: String = "") -> CombatFlowResult:
	if state == null or content == null or rng == null or state.combat == null:
		return CombatFlowResult.failed(&"invalid_death_macro_continuation", "Monster death-macro continuation requires an active battle.")
	completed_combatant_id = state.combat.pending_operations.finish_death_macro(completed_combatant_id)
	var events: Array[DomainEvent] = []
	# killbody clears physical after each direct or queued macro, not each turn.
	if state.combat.turns.active_turn != null:
		state.combat.turns.active_turn.classic_physical_active = false
	# killbody may append a different subject during an immediate macro. Only
	# emptyque's explicit sequence owner can consume the completed queue head.
	if not state.combat.death_macros.actor_id().is_empty():
		var expected_id := state.combat.death_macros.pending_id()
		if completed_combatant_id.is_empty():
			completed_combatant_id = expected_id
		if not state.combat.death_macros.complete(completed_combatant_id):
			return CombatFlowResult.failed(&"invalid_spell_death_macro_queue", "The completed spell death macro does not match the saved queue cursor.")
		if not state.combat.death_macros.ids().has(completed_combatant_id):
			CombatOccupancyRules.settle_death_macro_subject(state.combat, completed_combatant_id)
		if not state.combat.death_macros.pending_id().is_empty():
			if not CombatDeathMacroOperations.request_next(state.combat, content, events):
				return CombatFlowResult.failed(&"invalid_spell_death_macro_queue", "The next queued spell death macro references unavailable content.")
			return CombatFlowResult.from_combat(state.combat, events)
		var spell_actor_id := state.combat.death_macros.actor_id()
		var advances_turn := state.combat.death_macros.advances_turn()
		if state.combat.turns.active_turn != null:
			state.combat.turns.active_turn.classic_spell_active = false
		if advances_turn:
			if state.combat.turns.active_actor_id() != spell_actor_id:
				return CombatFlowResult.failed(&"invalid_spell_death_macro_queue", "The active caster changed before the queued spell action completed.")
		state.combat.death_macros.clear()
		if advances_turn:
			advance_turn(state, content, rng, events)
	elif not completed_combatant_id.is_empty():
		CombatOccupancyRules.settle_death_macro_subject(state.combat, completed_combatant_id)
	if state.combat.round_cursor != null:
		var cursor := state.combat.round_cursor
		if not cursor.waiting_monster_id.is_empty() and cursor.waiting_monster_id != completed_combatant_id:
			return CombatFlowResult.failed(&"invalid_round_continuation", "The completed death macro does not match the pending round effect.")
		cursor.waiting_monster_id = ""
		if cursor.phase == &"prior-death-macro":
			cursor.phase = &"battle-macro" if state.combat.macro_id < 0 else &"party"
		boundary.resume(state, content, rng, events)
		if state.combat.round_cursor != null:
			return CombatFlowResult.from_combat(state.combat, events)
	_context.automation().remove_all_defeated_positions(state)
	if state.combat.pending_reaction != null:
		var reaction := state.combat.pending_reaction
		var mover_id := reaction.mover_id
		if _context.reactions().combatant_is_alive(state, mover_id):
			reaction.mover_killed = false
			var reaction_result := _context.reactions().continue_pending_reaction(state, content, rng, events)
			if reaction_result == REACTION_WAITING or reaction_result == REACTION_DEATH_MACRO:
				return CombatFlowResult.from_combat(state.combat, events)
			if reaction_result == REACTION_COMPLETED:
				return _continue_after_macro_work(state, content, rng, events)
		else:
			state.combat.pending_reaction = null
		if state.combat.turns.active_actor_id() == mover_id:
			advance_turn(state, content, rng, events)
	return _continue_after_macro_work(state, content, rng, events)


func _continue_after_macro_work(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent]) -> CombatFlowResult:
	if state.combat.round_cursor != null or state.combat.pending_operations.death_macro != null:
		return CombatFlowResult.from_combat(state.combat, events)
	# The interrupted getup/reaction finishes before combat.c's emptyque call.
	if not state.combat.death_macros.pending_id().is_empty():
		if not CombatDeathMacroOperations.begin_pending(state.combat, content, events):
			return CombatFlowResult.failed(&"invalid_spell_death_macro_queue", "The captured death-macro queue could not begin its return sequence.")
		return CombatFlowResult.from_combat(state.combat, events)
	if state.combat.completed or finish_if_resolved(state, content, events):
		return CombatFlowResult.from_combat(state.combat, events, true)
	return _context.automation().process_monster_turns(state, content, rng, events)


func continue_after_battle_macro(state: GameState, content: RealmzContent, rng: RealmzRng) -> CombatFlowResult:
	if state.combat.completed:
		return CombatFlowResult.from_combat(state.combat, [], true)
	var cursor := state.combat.round_cursor
	# Older saves may already have processed fields before their suspended macro.
	if cursor == null:
		return _continue_after_macro_work(state, content, rng, [])
	if cursor.phase != &"battle-macro":
		return CombatFlowResult.failed(&"invalid_round_continuation", "The battle macro has no pending round boundary.")
	cursor.phase = &"party"
	var events: Array[DomainEvent] = []
	boundary.resume(state, content, rng, events)
	return _continue_after_macro_work(state, content, rng, events)


func finalize_scenario_monster_destruction(state: GameState, content: RealmzContent) -> CombatFlowResult:
	if state == null or content == null or state.combat == null:
		return CombatFlowResult.failed(&"no_active_battle", "Classic monster destruction requires an active battle.")
	var events: Array[DomainEvent] = []
	_context.automation().remove_all_defeated_positions(state)
	if not state.combat.completed:
		finish_if_resolved(state, content, events)
	return CombatFlowResult.from_combat(state.combat, events, state.combat.completed)


func continue_after_age_update(state: GameState, content: RealmzContent, rng: RealmzRng) -> CombatFlowResult:
	if state == null or content == null or rng == null or state.combat == null or state.combat.pending_monster_attack == null:
		return CombatFlowResult.failed(&"invalid_age_update_continuation", "Monster age-update continuation requires an active battle.")
	state.combat.pending_operations.age_updates.clear()
	var events: Array[DomainEvent] = []
	var resumed_value: Variant = _commit_resumed_age_attack(state, content, rng, events)
	if resumed_value is CombatFlowResult:
		return resumed_value
	var resumed: ResumedAgeAttack = resumed_value
	var combat := resumed.combat
	var pending := resumed.pending
	if combat.pending_reaction != null:
		return _continue_after_age_reaction(state, content, rng, events, resumed)
	if finish_if_resolved(state, content, events):
		return CombatFlowResult.from_combat(state.combat, events, true)
	var monster := combat.roster.monster_by_id(pending.actor_id)
	var definition := content.combat.monster_by_id(monster.definition_id) if monster != null else null
	if combat.turns.active_turn == null or combat.turns.active_turn.actor_id != pending.actor_id or pending.action != &"advance" or definition == null or combat.turns.active_turn.attack_index >= _context.automation().monster_actions().attack_limit(monster, definition):
		advance_turn(state, content, rng, events)
	elif resumed.defeated:
		combat.turns.active_turn.target_id = ""
	return _context.automation().process_monster_turns(state, content, rng, events)


func _commit_resumed_age_attack(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent]) -> Variant:
	var result := ResumedAgeAttack.new()
	result.combat = state.combat
	result.pending = result.combat.pending_monster_attack
	var target := state.party.character_by_id(result.pending.target_id)
	if target == null:
		return CombatFlowResult.failed(&"invalid_age_update_continuation", "The pending monster attack target is unavailable.")
	if result.pending.weapon_condition_index >= 0:
		if target.conditions.value(result.pending.weapon_condition_index) != result.pending.weapon_condition_before:
			return CombatFlowResult.failed(&"invalid_age_update_continuation", "The pending monster weapon condition no longer matches its saved boundary.")
		target.conditions.set_value(result.pending.weapon_condition_index, result.pending.weapon_condition_after)
	_context.actions().events().append_monster_physical_feedback(events, result.pending.physical_feedback_sound_id)
	var applied_damage := result.pending.damage
	if _context.hooks != null and _context.hooks.is_active() and applied_damage > 0:
		applied_damage = maxi(0, _context.hooks.on_before_damage(state, content, "mon:" + result.pending.actor_id, "char:" + target.id, applied_damage, &"physical", false, rng, events))
	target.current_health -= applied_damage
	if applied_damage > 0:
		result.combat.actor_statuses.mark_attacked(target.id)
	result.defeated = target.current_health <= 0
	if _context.hooks != null and _context.hooks.is_active() and (applied_damage > 0 or result.defeated):
		_context.hooks.on_after_damage(state, content, "mon:" + result.pending.actor_id, "char:" + target.id, applied_damage, &"physical", result.defeated, rng, events)
	_context.actions().mark_character_bleeding(state, target, result.defeated)
	_context.automation().remove_defeated_position(result.combat, target.id, result.defeated)
	var attack_index := maxi(0, result.combat.turns.active_turn.attack_index - 1) if result.combat.turns.active_turn != null and result.combat.pending_reaction == null else 0
	var attacker := result.combat.roster.monster_by_id(result.pending.actor_id)
	var definition := content.combat.monster_by_id(attacker.definition_id) if attacker != null else null
	var weapon := content.items.item_by_id(attacker.weapon_id) if attacker != null and not attacker.weapon_id.is_empty() else null
	result.combat.classic_blank_rounds = 0
	var resolution := AttackResolution.new(true, result.defeated, result.pending.chance, result.pending.roll, result.pending.damage)
	_context.actions().events().append_monster_attack_audio(events, attacker, definition, attack_index, weapon, resolution, rng, target.id)
	var event := DomainEvent.new(&"combat_attack_resolved", {"actorId": result.pending.actor_id, "targetId": result.pending.target_id, "action": String(result.pending.action), "attackIndex": attack_index, "hit": true, "damage": result.pending.damage, "defeated": result.defeated, "chance": result.pending.chance, "roll": result.pending.roll})
	CombatActionEvents.append_helpless_condition_state(event.payload, result.pending.weapon_condition_index, result.pending.weapon_condition_before, result.pending.weapon_condition_after)
	_context.actions().events().append_physical_result_effect(event, true, weapon != null)
	if result.combat.pending_reaction != null:
		_context.reactions().append_reaction_identity(event, result.pending.action, result.pending.action == &"withdrawal")
	events.append(event)
	result.combat.pending_monster_attack = null
	return result


func _continue_after_age_reaction(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent], resumed: ResumedAgeAttack) -> CombatFlowResult:
	var combat := resumed.combat
	var reaction_kind := combat.pending_reaction.kind
	var mover_id := combat.pending_reaction.mover_id
	if resumed.defeated:
		combat.pending_reaction.mover_killed = true
	var reaction_result := _context.reactions().continue_pending_reaction(state, content, rng, events)
	if reaction_result == REACTION_WAITING or reaction_result == REACTION_DEATH_MACRO:
		return CombatFlowResult.from_combat(state.combat, events)
	if reaction_result == REACTION_MOVER_DEFEATED:
		if combat.turns.active_actor_id() == mover_id:
			advance_turn(state, content, rng, events)
		if finish_if_resolved(state, content, events):
			return CombatFlowResult.from_combat(state.combat, events, true)
		return _context.automation().process_monster_turns(state, content, rng, events)
	if reaction_kind == CombatReactionState.CHARACTER_MOVE and not CombatActivationConditions.automates(combat, state.party.character_by_id(mover_id), content.status_effects):
		return CombatFlowResult.from_combat(state.combat, events)
	return _context.automation().process_monster_turns(state, content, rng, events)


func ally_selection_payload(state: GameState, content: RealmzContent) -> Dictionary:
	if state == null or content == null or state.combat == null or not state.combat.completed or state.allies_suspended:
		return {}
	var candidates: Array[Dictionary] = []
	for monster: MonsterState in state.combat.roster.monsters():
		if candidates.size() >= 32 or monster.current_health <= 0 or not monster.companion_id.is_empty():
			continue
		var definition := content.combat.monster_by_id(monster.definition_id)
		# Castle bodycount.c clears mandatory allies' hostility before selection.
		# Keep this probe read-only; apply_ally_selection commits their allegiance.
		if definition == null or definition.can_summon == 0 or monster.traitor and definition.can_summon > 0:
			continue
		candidates.append({
			"id": monster.id,
			"name": monster.name,
			"currentHealth": monster.current_health,
			"maximumHealth": monster.maximum_health,
			"classicMonsterId": definition.classic_id,
			"required": definition.can_summon < 0,
			"canSummon": definition.can_summon,
		})
	# Castle bodycount.c returns before creating Dialog 173 when count is zero.
	# An empty choice is not an interaction boundary and must not stall battle return.
	if candidates.is_empty():
		return {}
	# bodycount.c promotes mandatory allies and then orders optional survivors by stamina.
	for _pass: int in range(maxi(0, candidates.size() - 1)):
		for index: int in range(maxi(0, candidates.size() - 1)):
			var current: Dictionary = candidates[index]
			var following: Dictionary = candidates[index + 1]
			if int(current["currentHealth"]) < int(following["currentHealth"]) or int(following["canSummon"]) < 0:
				candidates[index] = following
				candidates[index + 1] = current
	var required_ids: Array[String] = []
	for candidate: Dictionary in candidates:
		if candidate["required"]:
			required_ids.append(candidate["id"])
	var maximum := mini(18, 4 + required_ids.size())
	var selected_ids: Array[String] = required_ids.duplicate()
	for index: int in range(mini(10, candidates.size())):
		var candidate_id: String = candidates[index]["id"]
		if selected_ids.size() < maximum and not selected_ids.has(candidate_id):
			selected_ids.append(candidate_id)
	return {
		"prompt": "Choose the allies who will continue with the party.",
		"candidates": candidates,
		"requiredIds": required_ids,
		"maximum": maximum,
		"selectedIds": selected_ids,
	}


func apply_ally_selection(state: GameState, content: RealmzContent, selected_value: Variant) -> CombatFlowResult:
	var payload := ally_selection_payload(state, content)
	if payload.is_empty():
		return CombatFlowResult.failed(&"invalid_ally_selection", "The post-battle ally selection is unavailable.")
	if not selected_value is Array:
		return CombatFlowResult.rejected(&"invalid_ally_selection", "Selected allies must be an array of stable IDs.")
	var selected_ids: Array[String] = []
	for value: Variant in selected_value:
		if not value is String or value.is_empty() or selected_ids.has(value):
			return CombatFlowResult.rejected(&"invalid_ally_selection", "Selected allies must be unique stable IDs.")
		selected_ids.append(value)
	if selected_ids.size() > int(payload["maximum"]):
		return CombatFlowResult.rejected(&"invalid_ally_selection", "The ally selection exceeds the Classic body-count limit.")
	var candidate_ids: Array[String] = []
	for candidate: Dictionary in payload["candidates"]:
		candidate_ids.append(candidate["id"])
	# Castle bodycount.c:136-152 lets the player un-tick a mandatory ally after
	# its "Leave behind at your own risk." warning, so requiredIds only preselect.
	for selected_id: String in selected_ids:
		if not candidate_ids.has(selected_id):
			return CombatFlowResult.rejected(&"invalid_ally_selection", "The ally selection contains an unavailable combatant.")
	# bodycount.c:17-19 clears every mandatory survivor's hostility whether or not
	# it is kept, so a left-behind one never counts as a hostile survivor.
	for monster: MonsterState in state.combat.roster.monsters():
		var definition := content.combat.monster_by_id(monster.definition_id)
		if definition != null and definition.can_summon < 0:
			monster.traitor = false
	var retained: Array[MonsterState] = []
	for selected_id: String in selected_ids:
		var monster := state.combat.roster.monster_by_id(selected_id)
		if monster == null:
			return CombatFlowResult.failed(&"invalid_ally_selection", "The selected combatant is unavailable.")
		monster.traitor = false
		var loot_item_ids := monster.loot_item_ids()
		var first_loot_item_id := loot_item_ids[0] if not loot_item_ids.is_empty() else ""
		var carried_weapon := content.items.item_by_id(first_loot_item_id) if not first_loot_item_id.is_empty() else null
		# Castle booty.c restores from items[0] when its native ID is below 200; an empty slot is native ID zero.
		if (carried_weapon == null and first_loot_item_id.is_empty()) or (carried_weapon != null and carried_weapon.classic_id < 200):
			monster.weapon_id = first_loot_item_id if carried_weapon != null else ""
		retained.append(monster)
	state.party.set_allies(retained)
	if state.combat.classic_post_battle_sentinel == 8:
		# Castle bodycount.c clears the remaining battle roster after retaining
		# allies; booty(5) then counts still-hostile survivors for experience.
		for monster: MonsterState in state.combat.roster.monsters():
			if monster.traitor:
				monster.current_health = 0
	return CombatFlowResult.from_combat(state.combat, [DomainEvent.new(&"allies_selected", {"battleId": state.combat.battle_id, "allyIds": selected_ids, "maximum": payload["maximum"]})], true)


func fumble_recovery_payload(state: GameState, content: RealmzContent) -> Dictionary:
	if state == null or content == null or state.combat == null or not state.combat.completed:
		return {}
	var queued := state.combat.dropped_items.items()
	if queued.is_empty():
		return {}
	var item: ItemInstance = queued[0]
	var definition := content.items.item_by_id(item.definition_id)
	if definition == null:
		return {}
	var candidates: Array[Dictionary] = []
	for character: CharacterState in state.party.characters():
		var enabled := _context.inventory.can_restore_item(character, item, definition)
		var reason := ""
		if character.inventory().size() >= InventoryRules.MAX_ITEMS:
			reason = "Inventory is full."
		elif character.carried_load + definition.instance_weight(item.charges) > character.maximum_load:
			reason = "The item would exceed maximum load."
		elif not enabled:
			reason = "This character cannot receive the item."
		candidates.append({
			"id": character.id,
			"name": character.name,
			"currentHealth": character.current_health,
			"maximumHealth": character.maximum_health,
			"enabled": enabled,
			"reason": reason,
		})
	return {
		"mode": "fumbled-item-recovery",
		"prompt": "Recover the fumbled weapon or leave it behind.",
		"battleId": state.combat.battle_id,
		"item": {
			"instanceId": item.id,
			"definitionId": item.definition_id,
			"name": definition.name,
			"charges": item.charges,
			"identified": true,
			"description": definition.description,
			"facts": _fumbled_item_facts(item, definition),
		},
		"characters": candidates,
		"remaining": queued.size(),
	}


static func _fumbled_item_facts(item: ItemInstance, definition: ItemDefinition) -> Array[Dictionary]:
	var facts: Array[Dictionary] = [{"label": "Weight", "value": str(definition.instance_weight(item.charges))}]
	if definition.hands != 0:
		facts.append({"label": "Hands", "value": str(definition.hands)})
	if definition.vs_small != 0:
		facts.append({"label": "Damage", "value": "%d–%d" % [1 + definition.damage_bonus, definition.damage_bonus + definition.vs_small]})
	if definition.vs_large != 0:
		facts.append({"label": "Large damage", "value": "%d–%d" % [1 + definition.damage_bonus, definition.damage_bonus + definition.vs_large]})
	if definition.armor_bonus != 0:
		facts.append({"label": "Armor", "value": "%+d" % definition.armor_bonus})
	_append_nonzero_fumble_fact(facts, "Damage bonus", definition.damage_bonus)
	_append_nonzero_fumble_fact(facts, "Strength", definition.strength_bonus)
	_append_nonzero_fumble_fact(facts, "Luck", definition.luck_bonus)
	_append_nonzero_fumble_fact(facts, "Movement", definition.movement_bonus)
	_append_nonzero_fumble_fact(facts, "Magic resistance", definition.magic_resistance_bonus)
	_append_nonzero_fumble_fact(facts, "Spell points", definition.spell_point_bonus)
	_append_nonzero_fumble_fact(facts, "Heat damage", definition.heat)
	_append_nonzero_fumble_fact(facts, "Cold damage", definition.cold)
	_append_nonzero_fumble_fact(facts, "Electrical damage", definition.electric)
	_append_nonzero_fumble_fact(facts, "Versus undead", definition.vs_undead)
	_append_nonzero_fumble_fact(facts, "Versus demons/devils", definition.vs_demon_devil)
	_append_nonzero_fumble_fact(facts, "Versus evil", definition.vs_evil)
	if item.charges > 0:
		facts.append({"label": "Charges", "value": str(item.charges)})
	return facts


static func _append_nonzero_fumble_fact(facts: Array[Dictionary], label: String, value: int) -> void:
	if value != 0:
		facts.append({"label": label, "value": "%+d" % value})


func apply_fumble_recovery(state: GameState, content: RealmzContent, action: StringName, instance_id: String, character_id: String = "") -> CombatFlowResult:
	var request_payload := fumble_recovery_payload(state, content)
	if request_payload.is_empty():
		return CombatFlowResult.failed(&"invalid_fumble_recovery", "Fumbled-weapon recovery is unavailable.")
	if instance_id != request_payload["item"]["instanceId"]:
		return CombatFlowResult.rejected(&"invalid_fumble_recovery", "Fumbled-weapon recovery must identify the pending item and action.")
	if action == &"discard":
		var discarded := state.combat.dropped_items.remove(instance_id)
		if discarded == null:
			return CombatFlowResult.failed(&"invalid_fumble_recovery", "The pending fumbled weapon is unavailable.")
		return CombatFlowResult.from_combat(state.combat, [DomainEvent.new(&"fumbled_item_left_behind", {"battleId": state.combat.battle_id, "instanceId": discarded.id, "itemId": discarded.definition_id})])
	if action != &"assign" or character_id.is_empty():
		return CombatFlowResult.rejected(&"invalid_fumble_recovery", "Fumbled-weapon recovery requires an available character or discard action.")
	var candidate: Dictionary = {}
	for entry: Dictionary in request_payload["characters"]:
		if entry["id"] == character_id:
			candidate = entry
			break
	if candidate.is_empty() or not candidate["enabled"]:
		return CombatFlowResult.rejected(&"invalid_fumble_recovery", "The selected character cannot receive the fumbled weapon.")
	var character := state.party.character_by_id(character_id)
	var queued: ItemInstance = state.combat.dropped_items.items()[0]
	var definition := content.items.item_by_id(queued.definition_id)
	if character == null or definition == null or not _context.inventory.can_restore_item(character, queued, definition):
		return CombatFlowResult.rejected(&"invalid_fumble_recovery", "The selected character can no longer receive the fumbled weapon.")
	var recovered := state.combat.dropped_items.remove(instance_id)
	if recovered == null or not _context.inventory.restore_item(character, recovered, definition):
		if recovered != null:
			state.combat.dropped_items.requeue_first(recovered)
		return CombatFlowResult.failed(&"invalid_fumble_recovery", "The fumbled weapon could not be restored atomically.")
	return CombatFlowResult.from_combat(state.combat, [DomainEvent.new(&"fumbled_item_recovered", {"battleId": state.combat.battle_id, "instanceId": recovered.id, "itemId": recovered.definition_id, "characterId": character.id})])


func finish_if_resolved(state: GameState, content: RealmzContent, events: Array[DomainEvent]) -> bool:
	state.prune_combat_auto_characters()
	var combat := state.combat
	if combat.completed:
		return true
	if _context.summoning() != null and content != null:
		_context.summoning().companions.handle_defeated_companions(state, content, null, events)
	combat.reconcile_classic_counters(state.party)
	if combat.pending_operations.death_macro != null or combat.round_cursor != null or not combat.death_macros.pending_id().is_empty() or not combat.death_macros.actor_id().is_empty():
		return false
	var enemies_alive := false
	for character: CharacterState in state.party.characters():
		if character.current_health > 0 and character.traitor and combat.battlefield != null and combat.battlefield.actors.has_actor(character.id):
			enemies_alive = true
			break
	for monster: MonsterState in combat.roster.monsters():
		if monster.current_health > 0 and monster.traitor and combat.battlefield != null and combat.battlefield.actors.has_actor(monster.id):
			enemies_alive = true
			break
	var party_alive := has_loyal_battlefield_character(state)
	if combat.classic_counters_available:
		enemies_alive = combat.classic_kill_count < combat.classic_enemy_count
	if enemies_alive and party_alive:
		return false
	var outcome: StringName = &"victory" if party_alive else &"retreated" if has_living_retreated_character(state) else &"defeat"
	complete_battle(state, content, outcome, events)
	return true


func finish_classic_macro_victory(state: GameState, content: RealmzContent) -> CombatFlowResult:
	if state == null or content == null or state.combat == null or state.combat.completed:
		return CombatFlowResult.failed(&"no_active_battle", "Classic opcode 100 requires an active battle macro.")
	# Castle newland.c case 100 changes killmon, not monster stamina. Survivors
	# must reach bodycount alive before its selection and reward cleanup.
	state.combat.classic_post_battle_sentinel = 8
	var events: Array[DomainEvent] = [DomainEvent.new(&"classic_battle_forced_victory", {"battleId": state.combat.battle_id, "monsterIds": [], "rewardMode": 5, "postBattleSentinel": 8})]
	complete_battle(state, content, &"victory", events)
	return CombatFlowResult.from_combat(state.combat, events, true)


func complete_battle(state: GameState, content: RealmzContent, outcome: StringName, events: Array[DomainEvent]) -> void:
	var combat := state.combat
	combat.round_cursor = null
	combat.completed = true
	combat.outcome = outcome
	combat.turns.clear_active_turn()
	state.last_battle_outcome = combat.outcome
	restore_party_allegiance(state, events)
	if _context.hooks != null and _context.hooks.is_active() and content != null:
		_context.hooks.on_battle_end(state, content, outcome, null, events)
	if _context.status_effects != null and content != null:
		_context.status_effects.clear_combat_only_effects(state, content, null, events)
	if _context.summoning() != null and content != null:
		_context.summoning().companions.writeback_all_battle_companions(state, content, null, events)
	events.append(DomainEvent.new(&"battle_completed", {"battleId": combat.battle_id, "outcome": String(combat.outcome)}))


static func has_loyal_battlefield_character(state: GameState) -> bool:
	if state.combat == null or state.combat.battlefield == null:
		return false
	for character: CharacterState in state.party.characters():
		if character.current_health > 0 and not character.traitor and state.combat.battlefield.actors.has_actor(character.id):
			return true
	return false


static func has_living_retreated_character(state: GameState) -> bool:
	if state.combat == null or state.combat.battlefield == null:
		return false
	for character: CharacterState in state.party.characters():
		if character.current_health > 0 and not character.traitor and state.combat.actor_statuses.has_character_retreated(character.id):
			return true
	return false


func restore_party_allegiance(state: GameState, events: Array[DomainEvent]) -> void:
	var restored_ids: Array[String] = []
	for character: CharacterState in state.party.characters():
		if character.traitor:
			character.traitor = false
			restored_ids.append(character.id)
	if not restored_ids.is_empty():
		events.append(DomainEvent.new(&"combat_allegiance_restored", {"characterIds": restored_ids}))
