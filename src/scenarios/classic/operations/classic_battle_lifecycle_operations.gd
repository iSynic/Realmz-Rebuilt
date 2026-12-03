## Coordinates Classic battle lifecycle operations operations for the validated scenario runtime.

class_name ClassicBattleLifecycleOperations
extends RefCounted

## Adapts Classic battle opcodes and resumable combat requests to game rules.

var _content: RealmzContent
var _game_state: GameState
var _rng: RealmzRng
var _rules: RealmzRules
var _rewards: ClassicRewardOperations
var _request_builder: CombatInteractionRequestBuilder
var _macros: ScenarioMacroLifecycle
var _safe_hooks: ClassicBattleSafeHookActions


func _init(content: RealmzContent, game_state: GameState, rng: RealmzRng, rules: RealmzRules, rewards: RefCounted, macros: ScenarioMacroLifecycle) -> void:
	_content = content
	_game_state = game_state
	_rng = rng
	_rules = rules
	_rewards = rewards
	_macros = macros
	_request_builder = CombatInteractionRequestBuilder.new(content, game_state, rules, rng)
	_safe_hooks = ClassicBattleSafeHookActions.new(content, game_state, rng, rules)


func start_classic_battle(action: ClassicActionDefinition, request_id: String, context: ScenarioExecutionContext = null) -> ScenarioRuntimeOperationResult:
	return _start_classic_battle(action, request_id, context)


func resume_battle(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	match continuation.kind:
		ScenarioRuntimeContinuation.CLASSIC_COMBAT, ScenarioRuntimeContinuation.SAFE_COMBAT:
			return _resume_battle(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_BATTLE_PRELUDE:
			return _resume_battle_prelude(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_COMBAT_RETREAT, ScenarioRuntimeContinuation.SAFE_COMBAT_RETREAT:
			return _resume_battle_retreat(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_COMBAT_FRIENDLY_COLLISION, ScenarioRuntimeContinuation.SAFE_COMBAT_FRIENDLY_COLLISION:
			return _resume_friendly_collision(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_COMBAT_AGE, ScenarioRuntimeContinuation.SAFE_COMBAT_AGE:
			return _resume_combat_age_updates(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_COMBAT_ALLY, ScenarioRuntimeContinuation.SAFE_COMBAT_ALLY:
			return _resume_ally_selection(continuation, response)
		ScenarioRuntimeContinuation.CLASSIC_COMBAT_FUMBLE, ScenarioRuntimeContinuation.SAFE_COMBAT_FUMBLE:
			return _resume_fumble_recovery(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_COMBAT_HOOK, ScenarioRuntimeContinuation.SAFE_COMBAT_HOOK:
			return _resume_hook_question(continuation, response, request_id)
	return ScenarioRuntimeOperationResult.failed(&"unknown_interaction_continuation", "Battle continuation is unavailable.")


func active_combat_request(request_id: String) -> InteractionRequest:
	return _request_builder.build(request_id)


func complete_debug_victory(continuation: ScenarioRuntimeContinuation, request_id: String, events: Array[DomainEvent]) -> ScenarioRuntimeOperationResult:
	if continuation == null or continuation.kind not in [ScenarioRuntimeContinuation.CLASSIC_COMBAT, ScenarioRuntimeContinuation.SAFE_COMBAT]:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "Debug victory requires the active combat command continuation.")
	var combat_continuation := continuation.body as ScenarioCombatContinuationBody
	if combat_continuation == null or combat_continuation.caller == null or _game_state.combat == null or not _game_state.combat.completed or _game_state.combat.battle_id != combat_continuation.battle_id:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The completed debug battle does not match its issuing continuation.")
	return _finish_battle_with_allies(continuation.kind, combat_continuation.caller, request_id, events)

func _resume_battle_prelude(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var body := continuation.body as ScenarioBattlePreludeBody
	var acknowledgement := response.body as InteractionResponse.AcknowledgeBody
	if acknowledgement == null or response.kind != InteractionRequest.ACKNOWLEDGE:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "The message before a battle requires an acknowledgement.")
	if body == null or _game_state.combat != null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The message before a battle cannot resume.")
	var events: Array[DomainEvent] = []
	if not ClassicBattlePrelude.take_note(_game_state, acknowledgement, body.message_id, events):
		return ScenarioRuntimeOperationResult.rejected(&"journal_message_unrepresentable", "This message cannot be recorded in the journal.")
	var action := ClassicActionDefinition.new(0, body.opcode, body.opcode, 0, body.gosub, body.extra_code)
	return _enter_classic_battle(action, request_id, body.context, events, body.battle_number if body.stage == ScenarioBattlePreludeBody.BATTLE else null)


func _start_classic_battle(action: ClassicActionDefinition, request_id: String, context: ScenarioExecutionContext = null) -> ScenarioRuntimeOperationResult:
	var prelude: Array[DomainEvent] = []
	if not action.extra_code.is_empty():
		var sound_id := action.extra_code[3] if action.opcode == 56 else action.extra_code[2]
		var message_id := action.extra_code[4] if action.opcode == 56 else action.extra_code[3]
		if action.opcode == 2 and action.extra_code.size() == 5 and action.extra_code[1] == 0 and action.extra_code[2] == -1 and action.extra_code[3] >= 30000 and action.extra_code[3] <= 30005:
			sound_id = action.extra_code[3]
			message_id = 0
		if sound_id != 0:
			prelude.append(DomainEvent.new(&"sound_requested", {"soundId": sound_id, "source": "classic-battle"}))
		if message_id != 0:
			var message := _content.scenario_records.message_by_id(absi(message_id))
			if message == null and action.opcode != 2 and not ClassicCompatibility.source_unavailable(_content, "Data SD2", absi(message_id)):
				return ScenarioRuntimeOperationResult.failed(&"unknown_message", "Classic opcode %d references unavailable battle message %d." % [action.opcode, message_id])
			# textbox-time.c waits for a click on a positive message before the battle is chosen.
			if message != null and message_id > 0:
				return ClassicBattlePrelude.wait(ScenarioBattlePreludeBody.INSTRUCTION, message, action, 0, context, request_id, _game_state, prelude)
			if message != null:
				prelude.append(DomainEvent.new(&"message_shown", {"messageId": message.id, "text": message.text, "source": "classic-battle"}))
	return _enter_classic_battle(action, request_id, context, prelude)


## Chooses the battle and starts it. `chosen` is the battle whose before-message the
## player has already acknowledged; without it the battle is selected here and its
## before-message may suspend the instruction once more.
func _enter_classic_battle(action: ClassicActionDefinition, request_id: String, context: ScenarioExecutionContext, prelude: Array[DomainEvent], chosen: Variant = null) -> ScenarioRuntimeOperationResult:
	var battle_id: int = chosen if chosen != null else ClassicBattleSelection.select(action, _content.package_schema_version, _rng)
	var caller_mode := action.extra_code[4] if action.opcode in [2, 48] and action.extra_code.size() > 4 else 0
	# Opcode-2 mode 10 uses the same authored Extra Code word for its prelude
	# sound and for the XAP to run after a total-party loss. Retain that target
	# in the typed caller so a suspended battle can resume through the exact
	# post-loss program instead of losing the continuation at the battle edge.
	var caller_target := action.extra_code[4] if action.opcode == 107 and action.extra_code.size() > 4 else action.extra_code[2] if action.opcode == 56 and action.extra_code.size() > 2 else action.extra_code[2] if action.opcode == 2 and caller_mode == 10 and action.extra_code.size() > 2 else 0
	var caller := ScenarioBattleCaller.classic(action.opcode, action.gosub, caller_mode, caller_target)
	var battle := _content.combat.battle_by_classic_id(absi(battle_id))
	if battle == null:
		if ClassicCompatibility.source_unavailable(_content, "Data BD", absi(battle_id)):
			return ClassicCompatibility.cancel_interaction(&"battle", "Data BD", absi(battle_id), context)
		return ScenarioRuntimeOperationResult.failed(&"unknown_battle", "Classic opcode %d references unavailable battle %d." % [action.opcode, battle_id])
	if _content.classic_records != null:
		var unavailable := ClassicCompatibility.unsafe_battle(_content, _game_state, battle, context)
		if unavailable != null: return unavailable
	var participants: Array[String] = []
	if action.opcode == 48:
		participants = _game_state.scenario_progress.selected_character_ids()
		if participants.is_empty():
			return ScenarioRuntimeOperationResult.failed(&"no_selected_characters", "Classic opcode 48 requires at least one selected party member.")
	var before := ClassicBattlePrelude.before_message(_content, battle) if chosen == null else null
	if before != null:
		return ClassicBattlePrelude.wait(ScenarioBattlePreludeBody.BATTLE, before, action, battle_id, context, request_id, _game_state, prelude)
	var operation := start_battle_definition(battle, request_id, "classic", caller, participants, -1 if _content.package_schema_version >= 7 and battle_id < 0 else 0, chosen != null)
	if operation.state != ScenarioRuntimeOperationResult.State.FAILED:
		operation.events = prelude + operation.events
	return operation


static func party_defeat_handoff_is_valid(content: RealmzContent, state: GameState, handoff: ScenarioRuntimeHandoff) -> bool:
	if content == null or state == null or state.combat == null or handoff == null or handoff.caller == null:
		return false
	if handoff.kind != ScenarioRuntimeHandoff.PARTY_DEFEAT or handoff.battle_id != state.combat.battle_id or handoff.source_kind not in [ScenarioRuntimeHandoff.CLASSIC_COMBAT, ScenarioRuntimeHandoff.SAFE_COMBAT]:
		return false
	if not state.combat.completed or state.combat.outcome != &"defeat":
		return false
	var caller := handoff.caller
	if handoff.source_kind == ScenarioRuntimeHandoff.SAFE_COMBAT:
		return caller.kind == ScenarioBattleCaller.SAFE
	if caller.kind != ScenarioBattleCaller.CLASSIC:
		return false
	var opcode := caller.opcode
	if opcode == 2 and caller.mode == 10:
		return false
	var target := caller.branch_target
	if opcode == 107 or opcode == 56 and target >= 0:
		return content.scenario.program_by_id("xap:%d" % target) != null
	return true


func complete_party_defeat_handoff(handoff: ScenarioRuntimeHandoff) -> ScenarioRuntimeOperationResult:
	if not party_defeat_handoff_is_valid(_content, _game_state, handoff):
		return ScenarioRuntimeOperationResult.failed(&"invalid_party_defeat_handoff", "The suspended total-party defeat no longer matches its battle caller.")
	var caller := handoff.caller
	if caller.kind == ScenarioBattleCaller.CLASSIC and caller.opcode == 56 and caller.branch_target == -1:
		var current_map := _content.world.map_by_id(_game_state.party.map_id)
		if current_map == null:
			return ScenarioRuntimeOperationResult.failed(&"unknown_map", "Classic opcode 56 requires the party's current map for its defeat return.")
		var source_coordinate := _game_state.party.coordinate
		var target_coordinate := source_coordinate
		if current_map.level_type == &"land":
			if _game_state.last_move_direction == Vector2i.ZERO:
				return ScenarioRuntimeOperationResult.failed(&"missing_move_direction", "Classic opcode 56 requires a prior party movement direction for its defeat return.")
			target_coordinate -= _game_state.last_move_direction
			if current_map.topology.cell_at(target_coordinate) == null:
				return ScenarioRuntimeOperationResult.failed(&"backup_out_of_bounds", "Classic opcode 56 backs the party outside the current map.")
		for character: CharacterState in _game_state.party.characters():
			character.experience -= 2_000 * character.level
		_game_state.party.coordinate = target_coordinate
		if target_coordinate != source_coordinate:
			_game_state.world.exploration.mark_visited(current_map.id, target_coordinate)
		var battle_id := _game_state.combat.battle_id
		_game_state.combat.outcome = &"retreated"
		_game_state.last_battle_outcome = &"retreated"
		var return_events: Array[DomainEvent] = [
			DomainEvent.new(&"party_defeat_revived", {"battleId": battle_id, "source": "classic-party-death-hook", "callerOpcode": 56}),
			DomainEvent.new(&"classic_notification_requested", {"text": "Having fled the battle, the enemy remains to challange you another time.", "soundId": 6000, "source": "classic-opcode-56"}),
			DomainEvent.new(&"sound_requested", {"soundId": 26260, "source": "classic-opcode-56"}),
			DomainEvent.new(&"classic_notification_requested", {"text": "You all loose victory points for this cowardly display.", "soundId": 6000, "source": "classic-opcode-56"}),
		]
		if target_coordinate != source_coordinate:
			return_events.append(DomainEvent.new(&"party_backed_up", {"mapId": current_map.id, "sourceX": source_coordinate.x, "sourceY": source_coordinate.y, "x": target_coordinate.x, "y": target_coordinate.y, "directionX": _game_state.last_move_direction.x, "directionY": _game_state.last_move_direction.y, "source": "classic-opcode-56"}))
		else:
			return_events.append(DomainEvent.new(&"party_backup_ignored", {"reason": "dungeon", "source": "classic-opcode-56"}))
		return_events.append(DomainEvent.new(&"battle_returned", {"battleId": battle_id, "outcome": "retreated"}))
		_game_state.combat = null
		return ScenarioRuntimeOperationResult.completed(battle_id, return_events, ScenarioVmDirective.native_return(1,ScenarioNativeCompletion.Backout.BACKED_UP)).with_battle_return(BattleReturnResult.new(battle_id,&"retreated"))
	var combat := _game_state.combat
	var battle_id := combat.battle_id
	var directive: ScenarioVmDirective
	if caller.kind == ScenarioBattleCaller.CLASSIC:
		match caller.opcode:
			56:
				directive = ScenarioVmDirective.branch_xap(caller.branch_target, caller.gosub)
			107:
				directive = ScenarioVmDirective.branch_xap(caller.branch_target, false)
	combat.outcome = &"retreated"
	_game_state.last_battle_outcome = &"retreated"
	var events: Array[DomainEvent] = [
		DomainEvent.new(&"party_defeat_revived", {"battleId": battle_id, "source": "classic-party-death-hook", "callerOpcode": caller.opcode if caller.kind == ScenarioBattleCaller.CLASSIC else 0}),
		DomainEvent.new(&"battle_returned", {"battleId": battle_id, "outcome": "retreated"}),
	]
	_game_state.combat = null
	return ScenarioRuntimeOperationResult.completed(battle_id, events, directive).with_battle_return(BattleReturnResult.new(battle_id,&"retreated"))


func start_battle_definition(battle: BattleDefinition, request_id: String, source: String, caller: ScenarioBattleCaller, participant_character_ids: Array[String] = [], surprise: int = 0, before_shown: bool = false) -> ScenarioRuntimeOperationResult:
	var result := _rules.combat_flow.start_battle(_game_state, _content, battle, _rng, surprise, participant_character_ids)
	if not result.ok:
		return ScenarioRuntimeOperationResult.failed(result.error_code, result.error_message, result.events)
	var events: Array[DomainEvent] = []
	if battle.message_before_id != 0 and not before_shown:
		var before := _content.scenario_records.message_by_id(absi(battle.message_before_id))
		if before == null and not ClassicCompatibility.source_unavailable(_content, "Data SD2", absi(battle.message_before_id)):
			return ScenarioRuntimeOperationResult.failed(&"unknown_message", "Battle '%s' references unavailable before-message %d." % [battle.id, battle.message_before_id])
		if before != null:
			events.append(DomainEvent.new(&"message_shown", {"messageId": before.id, "text": before.text, "source": "classic-battle-definition"}))
	events.append_array(result.events)
	var continuation_kind := ScenarioRuntimeContinuation.SAFE_COMBAT if source == "scenario-action" else ScenarioRuntimeContinuation.CLASSIC_COMBAT
	if not result.age_updates.is_empty():
		return _wait_for_combat_age_updates(continuation_kind, caller, request_id, events, _game_state.combat.turns.round_number, result.age_updates).with_combat_entry()
	if result.death_macro != null:
		return _run_combat_death_macro(continuation_kind, caller, result.death_macro, events, request_id).with_combat_entry()
	if result.completed:
		return _finish_battle_with_allies(continuation_kind, caller, request_id, events).with_combat_entry()
	return _wait_for_active_battle(continuation_kind, caller, request_id, events).with_combat_entry()


func _resume_battle(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var body := response.body as InteractionResponse.CombatBody
	if response.kind != &"combat_action" or body == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Combat response requires actorId, action, and optional targetId strings.")
	var combat_continuation := continuation.body as ScenarioCombatContinuationBody
	if _game_state.combat == null or _game_state.combat.battle_id != combat_continuation.battle_id:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The pending battle is unavailable.")
	var caller := combat_continuation.caller
	if caller == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The pending battle lost its originating caller.")
	var previous_round := _game_state.combat.turns.round_number
	var dispatch: Variant = _dispatch_combat_response(body, continuation, request_id)
	if dispatch is ScenarioRuntimeOperationResult:
		return dispatch
	var result: CombatFlowResult = dispatch if dispatch is CombatFlowResult else null
	if _safe_hooks.asked(result):
		return _safe_hooks.ask(combat_continuation, body, [])
	return _continue_after_combat_result(result, body, continuation, caller, previous_round, request_id)


## Replays a hooked spell or item action with one more answer from the player.
func _resume_hook_question(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var held := continuation.combat()
	if held == null or held.hook_action == null or held.caller == null or _game_state.combat == null or _game_state.combat.battle_id != held.battle_id:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The pending battle is unavailable.")
	var battle := ScenarioCombatContinuations.battle(held.source_kind, held.battle_id, held.caller)
	var previous_round := _game_state.combat.turns.round_number
	var answered: Variant = _safe_hooks.answer(held, response, request_id)
	if answered is ScenarioRuntimeOperationResult:
		return answered
	var result: CombatFlowResult = answered
	if not result.ok and result.is_rejection:
		# The script could not finish, so the turn goes back to the player.
		var unavailable: Array[DomainEvent] = [DomainEvent.new(&"combat_action_unavailable", {"actorId": held.hook_action.actor_id, "action": String(held.hook_action.action), "reason": String(result.error_code), "message": result.error_message, "source": "scenario-hook"})]
		return ScenarioRuntimeOperationResult.waiting(_request_builder.build(request_id), battle, unavailable)
	return _continue_after_combat_result(result, held.hook_action, battle, held.caller, previous_round, request_id)


func _dispatch_combat_response(body: InteractionResponse.CombatBody, continuation: ScenarioRuntimeContinuation, request_id: String) -> Variant:
	var targeting_result := _rules.combat_flow.targeting.respond(_game_state, _content, body, _rng)
	if targeting_result != null: return targeting_result
	match body.action:
		&"set_auto":
			return _set_combat_auto(body, continuation, request_id)
		&"retreat":
			return _request_explicit_retreat(body.actor_id, continuation, request_id)
		&"retreat_edge":
			return _request_edge_retreat(body, continuation, request_id)
		_:
			return _execute_combat_action(body, request_id)


func _set_combat_auto(body: InteractionResponse.CombatBody, continuation: ScenarioRuntimeContinuation, request_id: String) -> Variant:
	if _game_state.party.character_by_id(body.actor_id) == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Persistent Auto requires a party character and an enabled boolean.")
	var state_checkpoint := _game_state.to_data()
	var rng_checkpoint := _rng.checkpoint()
	if not _game_state.set_combat_auto(body.actor_id, body.enabled):
		return ScenarioRuntimeOperationResult.rejected(&"invalid_combat_auto_character", "Persistent Auto could not be changed for this character.")
	var events: Array[DomainEvent] = [
		DomainEvent.new(&"sound_requested", {"soundId": 147 if body.enabled else 139, "waitForCompletion": false, "source": "classic-combat-auto-toggle"}),
		DomainEvent.new(&"combat_auto_changed", {"characterId": body.actor_id, "enabled": body.enabled, "source": "classic"}),
	]
	if not body.enabled or _game_state.combat.turns.active_actor_id() != body.actor_id:
		return ScenarioRuntimeOperationResult.waiting(_request_builder.build(request_id), continuation, events)
	events.append(DomainEvent.new(&"sound_requested", {"soundId": 141, "waitForCompletion": false, "source": "classic-combat-auto-button"}))
	var result := _rules.combat_flow.run_persistent_auto_characters(_game_state, _content, _rng)
	if not result.ok:
		if not _game_state.restore_from_data(state_checkpoint) or not _rng.rollback(rng_checkpoint):
			return ScenarioRuntimeOperationResult.failed(&"combat_auto_rollback_failed", "Persistent Auto failed and could not restore its toggle transaction.")
		return ScenarioRuntimeOperationResult.failed(result.error_code, result.error_message, result.events)
	var combined_events: Array[DomainEvent] = []
	combined_events.append_array(events)
	combined_events.append_array(result.events)
	result.events = combined_events
	return result


func _request_explicit_retreat(actor_id: String, continuation: ScenarioRuntimeContinuation, request_id: String) -> ScenarioRuntimeOperationResult:
	var probe: CombatRetreatProbe = _rules.combat_flow.reactions.probe_character_retreat(_game_state.combat, _game_state.party.characters(), actor_id)
	if not probe.allowed: return ScenarioRuntimeOperationResult.rejected(probe.reason, probe.reason_text)
	return _wait_for_battle_retreat(continuation, actor_id, &"explicit", CombatFlow.INVALID_COORDINATE, request_id)


func _request_edge_retreat(body: InteractionResponse.CombatBody, continuation: ScenarioRuntimeContinuation, request_id: String) -> Variant:
	var destination := body.destination if body.has_destination else CombatFlow.INVALID_COORDINATE
	var probe: CombatRetreatProbe = _rules.combat_flow.reactions.probe_edge_retreat(_game_state.combat, body.actor_id, destination)
	if not probe.allowed: return ScenarioRuntimeOperationResult.rejected(probe.reason, probe.reason_text)
	if not probe.forced:
		return _wait_for_battle_retreat(continuation, body.actor_id, &"edge", destination, request_id)
	return _rules.combat_flow.retreat_character(_game_state, _content, body.actor_id, &"edge", destination, _rng)


func _execute_combat_action(body: InteractionResponse.CombatBody, request_id: String) -> Variant:
	_safe_hooks.replay([], request_id)
	match body.action:
		&"move":
			if not body.has_destination:
				return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Combat movement requires a two-integer destination.")
			return _rules.combat_flow.move_character(_game_state, _content, body.actor_id, body.destination, _rng, body.auto_switch_to_melee)
		&"cast_spell":
			if body.spell_id.is_empty():
				return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Combat spell casting requires a spellId string and integer power.")
			var hooked_cast := _safe_hooks.cast_spell(body)
			if hooked_cast != null: return hooked_cast
			var target := body.target_coordinate if body.has_target_coordinate else CombatFlow.INVALID_COORDINATE
			return _rules.combat_flow.cast_spell(_game_state, _content, body.actor_id, body.target_id, body.spell_id, body.power, _rng, target, body.rotation, body.target_ids, body.target_coordinates)
		&"use_item":
			if body.item_instance_id.is_empty():
				return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Combat item use requires an itemInstanceId string.")
			var hooked_use := _safe_hooks.use_item(body)
			if hooked_use != null: return hooked_use
			var target := body.target_coordinate if body.has_target_coordinate else CombatFlow.INVALID_COORDINATE
			return _rules.combat_flow.use_spell_item(_game_state, _content, body.actor_id, body.target_id, body.item_instance_id, _rng, target, body.rotation, body.target_ids, body.target_coordinates)
		&"use_scenario_item":
			var hooked_item := _safe_hooks.use_item(body)
			return hooked_item if hooked_item != null else ScenarioRuntimeOperationResult.rejected(&"unknown_item_instance", "The selected character does not carry that scenario item.")
		&"use_scroll":
			if body.scroll_slot < 0:
				return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Combat scroll use requires an integer scrollSlot.")
			var target := body.target_coordinate if body.has_target_coordinate else CombatFlow.INVALID_COORDINATE
			return _rules.combat_flow.use_combat_scroll(_game_state, _content, body.actor_id, body.scroll_slot, body.target_id, _rng, target, body.rotation, body.target_ids, body.target_coordinates)
	return _rules.combat_flow.submit_action(_game_state, _content, body.actor_id, body.action, body.target_id, _rng)


func _continue_after_combat_result(result: CombatFlowResult, body: InteractionResponse.CombatBody, continuation: ScenarioRuntimeContinuation, caller: ScenarioBattleCaller, previous_round: int, request_id: String) -> ScenarioRuntimeOperationResult:
	if not result.ok:
		if result.is_rejection:
			return ScenarioRuntimeOperationResult.rejected(result.error_code, result.error_message)
		if body.action == &"move" and result.error_code == &"melee_weapon_mode_required":
			var warning_events: Array[DomainEvent] = [
				DomainEvent.new(&"sound_requested", {"soundId": 6000, "waitForCompletion": false, "source": "classic-auto-weapon-switch-warning"}),
				DomainEvent.new(&"combat_action_unavailable", {"actorId": body.actor_id, "action": "move", "reason": String(result.error_code), "message": result.error_message, "source": "classic"}),
			]
			return ScenarioRuntimeOperationResult.waiting(_request_builder.build(request_id), continuation, warning_events)
		return ScenarioRuntimeOperationResult.failed(result.error_code, result.error_message, result.events)
	# Dispatch committed required work before merging presentation history.
	if not result.age_updates.is_empty():
		return _wait_for_combat_age_updates(continuation.kind, caller, request_id, result.events, previous_round, result.age_updates)
	if result.death_macro != null:
		return _run_combat_death_macro(continuation.kind, caller, result.death_macro, result.events, request_id)
	if result.completed:
		var completed_events: Array[DomainEvent] = []
		completed_events.assign(result.events)
		return _finish_battle_with_allies(continuation.kind, caller, request_id, completed_events)
	if _game_state.combat.round_cursor != null and _game_state.combat.round_cursor.phase == &"battle-macro":
		return _run_battle_macro(continuation.kind, caller, result.events, request_id)
	return _wait_for_active_battle(continuation.kind, caller, request_id, result.events)


func _wait_for_active_battle(source_kind: StringName, caller: ScenarioBattleCaller, request_id: String, events: Array[DomainEvent]) -> ScenarioRuntimeOperationResult:
	var combat := _game_state.combat
	var pending := combat.pending_reaction
	if pending != null and pending.awaits_friendly_collision_choice():
		var collision := ScenarioCombatContinuations.friendly_collision(source_kind, combat.battle_id, caller, pending.mover_id, pending.destination)
		return ScenarioRuntimeOperationResult.waiting(CombatInteractionRequestBuilder.friendly_collision(request_id), collision, events)
	var active_id := combat.turns.active_actor_id()
	var battle := ScenarioCombatContinuations.battle(source_kind, combat.battle_id, caller)
	if CombatActivationConditions.awaits_flee_question(combat, active_id):
		# Castle forcemove canflee asks before an animated character's next step (FD-COMBAT-024).
		var question := _wait_for_battle_retreat(battle, active_id, &"edge", combat.battlefield.actors.actor_position(active_id), request_id)
		question.events = events
		return question
	return ScenarioRuntimeOperationResult.waiting(_request_builder.build(request_id), battle, events)


func _resume_friendly_collision(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var body := continuation.combat()
	var combat := _game_state.combat
	var reaction := combat.pending_reaction if combat != null else null
	if body == null or body.caller == null or body.mode != &"friendly" or combat == null or combat.completed or combat.battle_id != body.battle_id or combat.turns.active_actor_id() != body.actor_id:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The character awaiting the friendly-collision choice is unavailable.")
	if reaction == null or not reaction.awaits_friendly_collision_choice() or reaction.mover_id != body.actor_id or reaction.destination != body.destination or _rules.combat_flow.reactions.friendly_collision_target_id(_game_state, body.actor_id, body.destination) != reaction.friendly_collision_target_id:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The guarded friendly-collision choice no longer matches the adjacent ally.")
	var choice := response.body as InteractionResponse.ChoiceBody
	if response.kind != InteractionRequest.INDEXED_CHOICE or choice == null or choice.take_note or not choice.cancelled and choice.index not in [0, 1]:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Choose Swap Positions, Attack Friend, or Back out.")
	var action: StringName = &"cancel" if choice.cancelled else &"swap" if choice.index == 0 else &"attack"
	var previous_round := combat.turns.round_number
	var result := _rules.combat_flow.move_character(_game_state, _content, body.actor_id, body.destination, _rng, false, action)
	if not result.ok and result.error_code == &"melee_weapon_mode_required":
		var warning_events: Array[DomainEvent] = [
			DomainEvent.new(&"sound_requested", {"soundId": 6000, "waitForCompletion": false, "source": "classic-auto-weapon-switch-warning"}),
			DomainEvent.new(&"combat_action_unavailable", {"actorId": body.actor_id, "action": "move", "reason": String(result.error_code), "message": result.error_message, "source": "classic"}),
		]
		return ScenarioRuntimeOperationResult.waiting(CombatInteractionRequestBuilder.friendly_collision(request_id), continuation, warning_events)
	var command := InteractionResponse.CombatBody.new(&"move", body.actor_id)
	command.destination = body.destination
	command.has_destination = true
	return _continue_after_combat_result(result, command, ScenarioCombatContinuations.battle(body.source_kind, body.battle_id, body.caller), body.caller, previous_round, request_id)


func _wait_for_battle_retreat(continuation: ScenarioRuntimeContinuation, actor_id: String, mode: StringName, destination: Vector2i, request_id: String) -> ScenarioRuntimeOperationResult:
	var source_kind := continuation.kind
	var combat_continuation := continuation.body as ScenarioCombatContinuationBody
	var retreat_kind := ScenarioRuntimeContinuation.SAFE_COMBAT_RETREAT if source_kind == ScenarioRuntimeContinuation.SAFE_COMBAT else ScenarioRuntimeContinuation.CLASSIC_COMBAT_RETREAT
	var next_continuation := ScenarioCombatContinuations.retreat(retreat_kind, source_kind, _game_state.combat.battle_id, combat_continuation.caller, actor_id, mode, destination)
	var request := InteractionRequest.yes_no(request_id, "Will this character flee from battle?", "Embrace Cowardice", "Stay and Fight")
	return ScenarioRuntimeOperationResult.waiting(request, next_continuation)


func _resume_battle_retreat(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var body := response.body as InteractionResponse.YesNoBody
	if response.kind != InteractionRequest.YES_NO or body == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Escape confirmation requires a yes/no response.")
	var combat_continuation := continuation.body as ScenarioCombatContinuationBody
	if _game_state.combat == null or _game_state.combat.completed or _game_state.combat.battle_id != combat_continuation.battle_id or _game_state.combat.turns.active_actor_id() != combat_continuation.actor_id:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The character awaiting Escape confirmation is unavailable.")
	var source_kind := combat_continuation.source_kind
	var caller := combat_continuation.caller
	if caller == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The pending retreat lost its originating battle caller.")
	var mode := combat_continuation.mode
	var destination := combat_continuation.destination
	var probe: Variant = _rules.combat_flow.reactions.probe_character_retreat(_game_state.combat, _game_state.party.characters(), combat_continuation.actor_id) if mode == &"explicit" else _rules.combat_flow.reactions.probe_edge_retreat(_game_state.combat, combat_continuation.actor_id, destination) if mode == &"edge" else null
	if probe == null or not probe.allowed or probe.forced:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The saved Escape confirmation no longer represents a promptable Classic action.")
	var previous_round := _game_state.combat.turns.round_number
	if not body.accepted and CombatActivationConditions.awaits_flee_question(_game_state.combat, combat_continuation.actor_id):
		var stay := _rules.combat_flow.submit_action(_game_state, _content, combat_continuation.actor_id, &"stay_and_fight", "", _rng)
		var stay_command := InteractionResponse.CombatBody.new(&"stay_and_fight", combat_continuation.actor_id)
		return _continue_after_combat_result(stay, stay_command, ScenarioCombatContinuations.battle(source_kind, combat_continuation.battle_id, caller), caller, previous_round, request_id)
	if not body.accepted:
		return ScenarioRuntimeOperationResult.waiting(_request_builder.build(request_id), ScenarioCombatContinuations.battle(source_kind, combat_continuation.battle_id, caller), [DomainEvent.new(&"combat_retreat_declined", {"actorId": combat_continuation.actor_id, "mode": String(mode), "source": "classic"})])
	var result := _rules.combat_flow.retreat_character(_game_state, _content, combat_continuation.actor_id, mode, destination, _rng)
	if not result.ok:
		return ScenarioRuntimeOperationResult.failed(result.error_code, result.error_message, result.events)
	if not result.age_updates.is_empty():
		return _wait_for_combat_age_updates(source_kind, caller, request_id, result.events, previous_round, result.age_updates)
	if result.death_macro != null:
		return _run_combat_death_macro(source_kind, caller, result.death_macro, result.events, request_id)
	if result.completed:
		var completed_events: Array[DomainEvent] = []
		completed_events.assign(result.events)
		return _finish_battle_with_allies(source_kind, caller, request_id, completed_events)
	if _game_state.combat.round_cursor != null and _game_state.combat.round_cursor.phase == &"battle-macro":
		return _run_battle_macro(source_kind, caller, result.events, request_id)
	return _wait_for_active_battle(source_kind, caller, request_id, result.events)


func _finish_battle_with_allies(source_kind: StringName, caller: ScenarioBattleCaller, request_id: String, events: Array[DomainEvent]) -> ScenarioRuntimeOperationResult:
	var combat := _game_state.combat
	if combat == null or not combat.completed:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "Post-battle ally selection requires a completed battle.")
	if caller.kind == ScenarioBattleCaller.CLASSIC and caller.opcode == 2 and caller.mode == 10:
		var mode_ten: ScenarioRuntimeOperationResult = _rewards.begin_completed_battle_reward(request_id, caller)
		mode_ten.events = events + mode_ten.events
		return mode_ten
	if combat.outcome == &"defeat":
		if caller.kind == ScenarioBattleCaller.CLASSIC and caller.opcode == 48:
			var battle_id := combat.battle_id
			var participant_ids: Array[String] = []
			for actor_id: String in combat.turns.turn_order():
				if _game_state.party.character_by_id(actor_id) != null:
					participant_ids.append(actor_id)
			var defeat_events: Array[DomainEvent] = []
			defeat_events.assign(events)
			defeat_events.append(DomainEvent.new(&"classic_notification_requested", {"text": "There is nobody left to collect any treasure.", "soundId": 6000, "source": "classic-opcode-48"}))
			defeat_events.append(DomainEvent.new(&"battle_returned", {"battleId": battle_id, "outcome": "defeat", "participantCharacterIds": participant_ids}))
			_game_state.combat = null
			return ScenarioRuntimeOperationResult.completed(battle_id, defeat_events).with_battle_return(BattleReturnResult.new(battle_id,&"defeat"))
		return ScenarioRuntimeOperationResult.suspended(ScenarioRuntimeHandoff.party_defeat(combat.battle_id, source_kind, caller), events)
	var payload := _rules.combat_flow.rounds.ally_selection_payload(_game_state, _content)
	if not payload.is_empty():
		var ally_kind := ScenarioRuntimeContinuation.SAFE_COMBAT_ALLY if source_kind == ScenarioRuntimeContinuation.SAFE_COMBAT else ScenarioRuntimeContinuation.CLASSIC_COMBAT_ALLY
		return ScenarioRuntimeOperationResult.waiting(InteractionRequest.from_payload(request_id, &"ally_selection", payload), ScenarioCombatContinuations.terminal(ally_kind, source_kind, combat.battle_id, caller), events)
	return _finish_battle_with_fumbles(source_kind, caller, request_id, events)


func _finish_battle_with_fumbles(source_kind: StringName, caller: ScenarioBattleCaller, request_id: String, events: Array[DomainEvent]) -> ScenarioRuntimeOperationResult:
	var combat := _game_state.combat
	if combat == null or not combat.completed:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "Post-battle fumbled-weapon recovery requires a completed battle.")
	var reward: ScenarioRuntimeOperationResult = _rewards.begin_completed_battle_reward(request_id, caller)
	reward.events = events + reward.events
	return reward


func _resume_ally_selection(continuation: ScenarioRuntimeContinuation, response: InteractionResponse) -> ScenarioRuntimeOperationResult:
	var body := response.body as InteractionResponse.AllySelectionBody
	if response.kind != &"ally_selection" or body == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Ally selection requires selectedIds.")
	var combat_continuation := continuation.body as ScenarioCombatContinuationBody
	if _game_state.combat == null or not _game_state.combat.completed or _game_state.combat.battle_id != combat_continuation.battle_id:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The completed battle is unavailable for ally selection.")
	if _rules.combat_flow.rounds.ally_selection_payload(_game_state, _content).is_empty():
		return _finish_battle_with_fumbles(combat_continuation.source_kind, combat_continuation.caller, String(response.request_id), [])
	var selected := _rules.combat_flow.apply_ally_selection(_game_state, _content, body.selected_ids)
	if selected.is_rejection:
		return ScenarioRuntimeOperationResult.rejected(selected.error_code, selected.error_message)
	if not selected.ok:
		return ScenarioRuntimeOperationResult.failed(selected.error_code, selected.error_message)
	var events: Array[DomainEvent] = []
	events.assign(selected.events)
	return _finish_battle_with_fumbles(combat_continuation.source_kind, combat_continuation.caller, String(response.request_id), events)


func _resume_fumble_recovery(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var body := response.body as InteractionResponse.TreasureBody
	if response.kind != InteractionRequest.TREASURE_DISTRIBUTION or body == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Fumbled-weapon recovery requires a treasure-distribution response.")
	var combat_continuation := continuation.body as ScenarioCombatContinuationBody
	if _game_state.combat == null or not _game_state.combat.completed or _game_state.combat.battle_id != combat_continuation.battle_id:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The completed battle is unavailable for fumbled-weapon recovery.")
	var recovered := _rules.combat_flow.apply_fumble_recovery(_game_state, _content, body.action, body.instance_id, body.character_id)
	if recovered.is_rejection:
		return ScenarioRuntimeOperationResult.rejected(recovered.error_code, recovered.error_message)
	if not recovered.ok:
		return ScenarioRuntimeOperationResult.failed(recovered.error_code, recovered.error_message)
	var events: Array[DomainEvent] = []
	events.assign(recovered.events)
	return _finish_battle_with_fumbles(combat_continuation.source_kind, combat_continuation.caller, request_id, events)


func _run_battle_macro(source_kind: StringName, caller: ScenarioBattleCaller, preceding_events: Array[DomainEvent], request_id: String) -> ScenarioRuntimeOperationResult:
	var combat := _game_state.combat
	if combat == null or combat.completed or combat.macro_id >= 0:
		return _wait_for_active_battle(source_kind, caller, request_id, preceding_events)
	var call := _macro_call(source_kind, caller)
	call.program_id = "xap:%d" % absi(combat.macro_id)
	return _macros.begin(call, preceding_events)


func _run_combat_death_macro(source_kind: StringName, caller: ScenarioBattleCaller, request: CombatDeathMacroRequest, preceding_events: Array[DomainEvent], _request_id: String) -> ScenarioRuntimeOperationResult:
	if request == null or _game_state.combat == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_death_macro_request", "Monster death-macro execution requires an active combatant request.")
	var returning := ScenarioMacroCall.ReturnKind.SAFE if source_kind == ScenarioRuntimeContinuation.SAFE_COMBAT else ScenarioMacroCall.ReturnKind.CLASSIC
	return _macros.begin(ScenarioMacroCall.death(request,_game_state.combat.battle_id,returning,caller),preceding_events)


func _macro_call(source_kind: StringName, caller: ScenarioBattleCaller) -> ScenarioMacroCall:
	var call := ScenarioMacroCall.new()
	call.return_kind = ScenarioMacroCall.ReturnKind.SAFE if source_kind == ScenarioRuntimeContinuation.SAFE_COMBAT else ScenarioMacroCall.ReturnKind.CLASSIC
	call.battle_id = _game_state.combat.battle_id
	call.caller = caller.copy()
	return call


func complete_macro_call(call: ScenarioMacroCall, request_id: String) -> ScenarioRuntimeOperationResult:
	if not _macros.matches_battle(call) or call.return_kind not in [ScenarioMacroCall.ReturnKind.CLASSIC, ScenarioMacroCall.ReturnKind.SAFE]:
		return ScenarioRuntimeOperationResult.failed(&"invalid_macro_return", "The macro has no scenario battle return owner.")
	var previous_round := _game_state.combat.turns.round_number
	var result := _macros.complete(call)
	var continuation := ScenarioCombatContinuations.battle(call.source_kind(), call.battle_id, call.caller)
	return _continue_after_combat_result(result, InteractionResponse.CombatBody.new(&"finish", ""), continuation, call.caller, previous_round, request_id)


func _wait_for_combat_age_updates(source_kind: StringName, caller: ScenarioBattleCaller, request_id: String, events: Array[DomainEvent], round_before: int, updates: Array[AgeUpdateRequestBody]) -> ScenarioRuntimeOperationResult:
	if updates.is_empty() or _game_state.combat == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_combat_age_update", "Monster aging did not provide a valid combat continuation.")
	_game_state.combat.pending_operations.age_updates.clear()
	var age_kind := ScenarioRuntimeContinuation.SAFE_COMBAT_AGE if source_kind == ScenarioRuntimeContinuation.SAFE_COMBAT else ScenarioRuntimeContinuation.CLASSIC_COMBAT_AGE
	var continuation := ScenarioCombatContinuations.age_updates(age_kind, source_kind, _game_state.combat.battle_id, caller, updates, 1, round_before)
	var committed: Array[DomainEvent] = []
	committed.assign(events)
	committed.append(CharacterAgingResult.sound_event_for_update(updates[0]))
	return ScenarioRuntimeOperationResult.waiting(InteractionRequest.age_update_body(request_id, updates[0]), continuation, committed)


func _resume_combat_age_updates(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	if response.kind != InteractionRequest.AGE_UPDATE or response.body is not InteractionResponse.EmptyBody:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Classic combat age updates require an empty acknowledgement.")
	var combat_continuation := continuation.body as ScenarioCombatContinuationBody
	if _game_state.combat == null or _game_state.combat.battle_id != combat_continuation.battle_id or _game_state.combat.pending_monster_attack == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The monster age-update battle is unavailable.")
	var updates := combat_continuation.updates
	var index := combat_continuation.index
	if updates.is_empty() or index < 1 or index > updates.size():
		return ScenarioRuntimeOperationResult.failed(&"invalid_interaction_continuation", "The combat age-update queue is invalid.")
	var acknowledged: AgeUpdateRequestBody = updates[index - 1]
	var events: Array[DomainEvent] = [DomainEvent.new(&"character_age_update_acknowledged", {"characterId": acknowledged.character_id})]
	if index < updates.size():
		var next_payload: AgeUpdateRequestBody = updates[index]
		var next_continuation := ScenarioCombatContinuations.age_updates(continuation.kind, combat_continuation.source_kind, combat_continuation.battle_id, combat_continuation.caller, updates, index + 1, combat_continuation.round_before)
		events.append(CharacterAgingResult.sound_event_for_update(next_payload))
		return ScenarioRuntimeOperationResult.waiting(InteractionRequest.age_update_body(request_id, next_payload), next_continuation, events)
	var source_kind := combat_continuation.source_kind
	var caller := combat_continuation.caller
	if caller == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_battle_continuation", "The combat age update lost its originating battle caller.")
	var round_before := combat_continuation.round_before
	var continued := _rules.combat_flow.continue_after_age_update(_game_state, _content, _rng)
	if not continued.ok:
		return ScenarioRuntimeOperationResult.failed(continued.error_code, continued.error_message)
	events.append_array(continued.events)
	if not continued.age_updates.is_empty():
		return _wait_for_combat_age_updates(source_kind, caller, request_id, events, round_before, continued.age_updates)
	if continued.death_macro != null:
		return _run_combat_death_macro(source_kind, caller, continued.death_macro, events, request_id)
	if continued.completed:
		return _finish_battle_with_allies(source_kind, caller, request_id, events)
	if _game_state.combat.round_cursor != null and _game_state.combat.round_cursor.phase == &"battle-macro":
		return _run_battle_macro(source_kind, caller, events, request_id)
	return _wait_for_active_battle(source_kind, caller, request_id, events)
