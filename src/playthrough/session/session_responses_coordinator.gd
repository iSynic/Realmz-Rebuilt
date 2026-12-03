## Coordinates session responses coordinator responsibilities behind the public session boundary.

class_name SessionResponsesCoordinator
extends RefCounted

var _context: SessionContext


func _init(context: SessionContext) -> void:
	_context = context


static func _single_event(event: DomainEvent) -> Array[DomainEvent]:
	return [event]


static func _no_events() -> Array[DomainEvent]:
	return []

func respond_session_interaction(response: InteractionResponse) -> SessionCoordinatorResult:
	match _context.session_continuation.kind:
		&"boat-choice":
			return _respond_boat_choice(response)
		&"pooled-wealth-departure":
			return _respond_pooled_wealth_departure(response)
		&"service-interaction":
			return _respond_runtime_service(response)
		&"drop-item-confirmation":
			return _respond_drop_item(response)
		&"item-use-target-selection":
			return _respond_item_use_target(response)
		&"field-spell-target-selection":
			return _respond_field_spell_target(response)
		&"scroll-target-selection":
			return _respond_scroll_target(response)
		&"scroll-discard-confirmation":
			return _respond_scroll_discard(response)
		&"character-spell-confirmation":
			return _respond_character_spell_confirmation(response)
		&"character-vault-publication":
			return _respond_character_vault_publication(response)
		&"age-updates":
			return _respond_session_age_update(response)
		&"combat-ally-selection":
			return _respond_session_ally_selection(response)
		&"combat-fumble-recovery":
			return _respond_session_fumble_recovery(response)
		&"combat-reward":
			return _respond_session_battle_reward(response)
		&"combat-retreat-confirmation":
			return _respond_session_retreat(response)
		&"combat-friendly-collision":
			return _respond_session_friendly_collision(response)
	var exploration := _context.session_continuation.exploration()
	if exploration != null and RandomBattlePrelude.is_stage(exploration.random_battle_stage):
		return RandomBattlePrelude.respond(_context, response)
	return _respond_random_surprise_choice(response)


func _respond_random_surprise_choice(response: InteractionResponse) -> SessionCoordinatorResult:
	var surprise_body := response.body as InteractionResponse.YesNoBody
	if response.kind != &"yes_no" or surprise_body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "The random encounter response must be a yes/no choice.")
	var exploration := _context.session_continuation.exploration()
	if exploration == null or exploration.random_battle_stage != &"surprise-choice":
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The random encounter choice has no matching continuation.")
	var map := _context.content.world.map_by_id(exploration.map_id)
	var region_id := exploration.active_random_region_id
	var region: RandomEncounterRegion = null if map == null else map.random_region_by_id(region_id)
	if region == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The random encounter choice references unavailable content.")
	_context.session_interaction = null
	exploration.active_random_region_id = ""
	exploration.random_battle_stage = &""
	var events: Array[DomainEvent] = [DomainEvent.new(&"random_surprise_chosen", {"regionId": region.id, "accepted": surprise_body.accepted})]
	if surprise_body.accepted:
		return _context.exploration().start_random_battle(region, 1, events)
	exploration.random_region_index -= 1
	if region.only:
		if _context.session_continuation.kind == &"post-clock":
			return _context.exploration().complete_post_time(events)
		_context.session_continuation.clear()
		return SessionCoordinatorResult.completed(events)
	var next_step := _context.exploration().continue_random_regions(map, events)
	if next_step != null:
		return next_step
	if _context.session_continuation.kind == &"post-clock":
		return _context.exploration().complete_post_time(events)
	_context.session_continuation.clear()
	return SessionCoordinatorResult.completed(events)


func _respond_boat_choice(response: InteractionResponse) -> SessionCoordinatorResult:
	var choice := _context.session_continuation.boat()
	var answer := response.body as InteractionResponse.YesNoBody
	if choice == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The Classic boat movement choice is unavailable.")
	if response.kind != InteractionRequest.YES_NO or answer == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "The Classic boat movement choice requires a yes/no response.")
	if _context.state.party.map_id != choice.source_map_id or _context.state.party.coordinate != choice.source_coordinate:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The party moved before the Classic boat choice resumed.")
	var movement := _context.content.world.probe_movement(choice.source_map_id, choice.source_coordinate, choice.direction, _context.state.world, _context.state.party_in_boat)
	if movement.target_map == null or movement.target_map.id != choice.target_map_id or movement.target_coordinate != choice.target_coordinate:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The Classic boat choice destination is no longer available.")
	if choice.action == &"board" and (_context.state.party_in_boat or movement.reason != &"board_boat"):
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The boardable boat is no longer available.")
	if choice.action == &"disembark" and (not _context.state.party_in_boat or movement.reason != &"boat_shore"):
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The shore is no longer available for disembarking.")
	_context.session_interaction = null
	_context.session_continuation.clear()
	var events: Array[DomainEvent] = [DomainEvent.new(&"boat_choice_resolved", {"action": String(choice.action), "accepted": answer.accepted})]
	if choice.action == &"board" and answer.accepted:
		var boarded_movement := WorldMovementResult.permitted(movement.source_map, movement.target_map, movement.target_coordinate, movement.transition, TopologyMoveResult.permitted(movement.topology_result.target_cell))
		_context.state.world.topology.set_boat_present(choice.target_map_id, choice.target_coordinate, false)
		_context.state.party_in_boat = true
		events.append(DomainEvent.new(&"boat_boarded", {"mapId": choice.target_map_id, "x": choice.target_coordinate.x, "y": choice.target_coordinate.y}))
		return _context.exploration().finish_exploration_movement(ExplorationMovementWorkflow.commit_permitted(_context.workflow_context(), boarded_movement, choice.direction, events))
	if choice.action == &"disembark" and answer.accepted:
		_context.state.world.topology.set_boat_present(choice.source_map_id, choice.source_coordinate, true)
		_context.state.party_in_boat = false
		events.append(DomainEvent.new(&"boat_disembarked", {"mapId": choice.source_map_id, "x": choice.source_coordinate.x, "y": choice.source_coordinate.y}))
	return _context.exploration().finish_exploration_movement(ExplorationMovementWorkflow.commit_blocked(_context.workflow_context(), movement, events, false))


func _respond_pooled_wealth_departure(response: InteractionResponse) -> SessionCoordinatorResult:
	var service := _context.session_continuation.service()
	if service == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The pooled-wealth departure continuation is unavailable.")
	if service.stage == &"warning":
		return _respond_pooled_wealth_warning(response, service)
	if service.stage == &"distribution":
		return _respond_pooled_wealth_distribution(response, service)
	return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Pooled-wealth distribution requires a typed money action.")


func _respond_pooled_wealth_warning(response: InteractionResponse, service: ServiceContinuationBody) -> SessionCoordinatorResult:
	var warning_body := response.body as InteractionResponse.YesNoBody
	if response.kind != InteractionRequest.YES_NO or warning_body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Pooled-wealth departure requires a yes/no response.")
	if warning_body.accepted:
		service.stage = &"distribution"
		_context.session_interaction = _pooled_wealth_departure_distribution_request("pooled-wealth-departure:%d" % _context.next_revision())
		return SessionCoordinatorResult.waiting(_context.session_interaction, [
			DomainEvent.new(&"pooled_wealth_distribution_opened", {"wealth": _context.state.party.pooled_wealth.to_data()}),
			DomainEvent.new(&"sound_requested", {"soundId": 3003, "waitForCompletion": false, "stopExisting": true, "reducedSoundEligible": true, "source": "classic-pooled-wealth-departure"}),
		])
	return _leave_pooled_wealth_behind(service.direction, false)


func _respond_pooled_wealth_distribution(response: InteractionResponse, service: ServiceContinuationBody) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.BankBody
	if response.kind != InteractionRequest.POOLED_WEALTH_DEPARTURE or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Pooled-wealth distribution requires a typed money action.")
	var action := String(body.action)
	var selected_character_id := body.character_id
	if not selected_character_id.is_empty() and _context.state.party.character_by_id(selected_character_id) == null:
		return SessionCoordinatorResult.rejected(&"unknown_money_target", "The selected pooled-wealth character is unavailable.")
	match action:
		"leave":
			return _leave_pooled_wealth_behind(service.direction, true)
		"pool":
			return _pool_departure_wealth(selected_character_id)
		"share":
			return _share_departure_wealth(selected_character_id)
		"to-pool", "to-character":
			return _transfer_departure_wealth(body, action)
		_:
			return SessionCoordinatorResult.failed(&"unknown_money_action", "Pooled-wealth action '%s' is unavailable." % action)


func _leave_pooled_wealth_behind(direction: Vector2i, with_done_sound: bool) -> SessionCoordinatorResult:
	var discarded := _context.state.party.pooled_wealth.to_data()
	_context.state.party.pooled_wealth = WealthState.new()
	_context.session_interaction = null
	_context.session_continuation.clear()
	var events: Array[DomainEvent] = [DomainEvent.new(&"pooled_wealth_left_behind", {"wealth": discarded, "movementContinues": true})]
	if with_done_sound:
		events.append(DomainEvent.new(&"sound_requested", {"soundId": 141, "waitForCompletion": false, "source": "classic-pooled-wealth-departure-done"}))
	return _context.exploration().move_after_pooled_wealth(direction, events)


func _pool_departure_wealth(selected_character_id: String) -> SessionCoordinatorResult:
	var probe := _context.rules.economy.pool_probe(_context.state.party)
	if not probe.allowed:
		return SessionCoordinatorResult.rejected(&"money_action_unavailable", probe.reason)
	_context.rules.economy.pool_party_wealth(_context.state.party)
	_context.recalculate_party_movement()
	return _continue_pooled_wealth_distribution(selected_character_id, [
		DomainEvent.new(&"wealth_pooled", {"source": "classic-pooled-wealth-departure", "wealth": _context.state.party.pooled_wealth.to_data()}),
		DomainEvent.new(&"sound_requested", {"soundId": 128, "waitForCompletion": false, "source": "classic-pooled-wealth-departure-pool"}),
	])


func _share_departure_wealth(selected_character_id: String) -> SessionCoordinatorResult:
	var probe := _context.rules.economy.share_probe(_context.state.party)
	if not probe.allowed:
		return SessionCoordinatorResult.rejected(&"money_action_unavailable", probe.reason)
	_context.rules.economy.share_pooled_wealth(_context.state.party)
	_context.recalculate_party_movement()
	return _continue_pooled_wealth_distribution(selected_character_id, [
		DomainEvent.new(&"wealth_shared", {"source": "classic-pooled-wealth-departure", "remaining": _context.state.party.pooled_wealth.to_data()}),
		DomainEvent.new(&"sound_requested", {"soundId": 128, "waitForCompletion": false, "source": "classic-pooled-wealth-departure-share"}),
	])


func _transfer_departure_wealth(body: InteractionResponse.BankBody, action: String) -> SessionCoordinatorResult:
	if body.character_id.is_empty() or body.denomination.is_empty() or body.amount < 1:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Pooled-wealth Swap requires character, denomination, and amount.")
	var character := _context.state.party.character_by_id(body.character_id)
	var kind := _context.money_kind(body.denomination)
	var amount := body.amount
	if character == null or kind < 0:
		return SessionCoordinatorResult.rejected(&"unknown_money_target", "The selected pooled-wealth transfer is unavailable.")
	if amount != EconomyRules.transfer_step(kind as WealthState.Kind, _context.state.adventure_rules):
		return SessionCoordinatorResult.rejected(&"invalid_money_increment", "A Swap step moves the adventure's Money Transfer Speed multiple of five gold or one gem or jewelry.")
	var to_character := action == "to-character"
	var probe := _context.rules.economy.transfer_probe(_context.state.party, character, kind as WealthState.Kind, amount, to_character)
	if not probe.allowed:
		return SessionCoordinatorResult.rejected(&"money_action_unavailable", probe.reason)
	var transferred := _context.rules.economy.transfer_pool_to_character(_context.state.party, character, kind as WealthState.Kind, amount) if to_character else _context.rules.economy.transfer_character_to_pool(_context.state.party, character, kind as WealthState.Kind, amount)
	if transferred < 1:
		return SessionCoordinatorResult.failed(&"money_action_unavailable", "The selected pooled-wealth transfer is no longer available.")
	_context.recalculate_party_movement()
	return _continue_pooled_wealth_distribution(body.character_id, [
		DomainEvent.new(&"wealth_transferred", {"source": "classic-pooled-wealth-departure", "characterId": character.id, "direction": action, "kind": body.denomination, "amount": transferred}),
		DomainEvent.new(&"sound_requested", {"soundId": 10051 if to_character else 663, "waitForCompletion": false, "source": "classic-pooled-wealth-departure-swap"}),
	])


func _continue_pooled_wealth_distribution(selected_character_id: String, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	_context.session_interaction = _pooled_wealth_departure_distribution_request("pooled-wealth-departure:%d" % _context.next_revision(), selected_character_id)
	return SessionCoordinatorResult.waiting(_context.session_interaction, events)


func _pooled_wealth_departure_distribution_request(request_id: String, selected_character_id: String = "") -> InteractionRequest:
	return SessionInteractionFactory.pooled_wealth_departure_distribution(_context.state, request_id, selected_character_id)


func _respond_item_use_target(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.SelectionBody
	if response.kind != InteractionRequest.CHARACTER_SELECTION or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Item use requires an ordered characterIds array.")
	var target_ids := body.character_ids.duplicate()
	var targeting := _context.session_continuation.targeting()
	var saved_continuation := _context.session_continuation.copy()
	var saved_interaction := _context.session_interaction
	_context.session_continuation.clear()
	_context.session_interaction = null
	var completed := finish_magic_transition(FieldItemWorkflow.resume_field_spell_item(_context.workflow_context(), targeting, target_ids))
	if completed.state == SessionCoordinatorResult.State.FAILED and not completed.commit_failure:
		_context.set_continuation(saved_continuation)
		_context.session_interaction = saved_interaction
	return completed


func _respond_field_spell_target(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.SelectionBody
	if response.kind != InteractionRequest.CHARACTER_SELECTION or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Field casting requires an ordered characterIds array.")
	var target_ids := body.character_ids.duplicate()
	var targeting := _context.session_continuation.targeting()
	var saved_continuation := _context.session_continuation.copy()
	var saved_interaction := _context.session_interaction
	_context.session_continuation.clear()
	_context.session_interaction = null
	var spell := _context.content.magic.spell_by_id(targeting.spell_id) if targeting != null else null
	if _context.content.has_rule_hooks_capability and targeting != null and spell != null and spell.script_hooks.has("onCast"):
		var hook_result := _resume_hooked_field_spell(targeting, spell, target_ids)
		if hook_result.state == SessionCoordinatorResult.State.FAILED and not hook_result.commit_failure:
			_context.set_continuation(saved_continuation)
			_context.session_interaction = saved_interaction
		return hook_result
	var completed := finish_magic_transition(FieldMagicWorkflow.resume_field_spell(_context.workflow_context(), targeting, target_ids))
	if completed.state == SessionCoordinatorResult.State.FAILED and not completed.commit_failure:
		_context.set_continuation(saved_continuation)
		_context.session_interaction = saved_interaction
	return completed


func _resume_hooked_field_spell(targeting: TargetingContinuationBody, spell: SpellDefinition, target_ids: Array[String]) -> SessionCoordinatorResult:
	if target_ids.size() != targeting.target_count or FieldMagicResolver.selected_targets(_context.state.party, target_ids, false) == null:
		return SessionCoordinatorResult.rejected(&"invalid_field_spell_target", "The spell requires exactly %d target%s." % [targeting.target_count, "" if targeting.target_count == 1 else "s"])
	var caster := _context.state.party.character_by_id(targeting.character_id)
	if caster == null or caster.spell_points != targeting.starting_spell_points:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The field spell awaiting a target no longer matches its committed state.")
	var probe := FieldMagicWorkflow.field_spell_probe(_context.workflow_context(), caster, spell, targeting.power)
	if not probe.allowed:
		return SessionCoordinatorResult.rejected(&"field_spell_unavailable", probe.reason)
	var resolved := FieldMagicWorkflow.field_spell_target_ids(_context.workflow_context(), caster, spell, targeting.power, target_ids, "")
	return SessionSafeHookWorkflow.start_spell_cast(_context, caster, spell, targeting.power, false, resolved)


func _respond_scroll_target(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.SelectionBody
	if response.kind != InteractionRequest.CHARACTER_SELECTION or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Scroll use requires an ordered characterIds array.")
	var target_ids := body.character_ids.duplicate()
	var targeting := _context.session_continuation.targeting()
	var saved_continuation := _context.session_continuation.copy()
	var saved_interaction := _context.session_interaction
	_context.session_continuation.clear()
	_context.session_interaction = null
	var completed := finish_magic_transition(FieldMagicWorkflow.resume_field_scroll(_context.workflow_context(), targeting, target_ids))
	if completed.state == SessionCoordinatorResult.State.FAILED and not completed.commit_failure:
		_context.set_continuation(saved_continuation)
		_context.session_interaction = saved_interaction
	return completed


func _respond_scroll_discard(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.YesNoBody
	if response.kind != InteractionRequest.YES_NO or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Discarding a scroll requires a yes/no response.")
	var targeting := _context.session_continuation.targeting()
	var result := FieldMagicWorkflow.discard_field_scroll(_context.workflow_context(), targeting, body.accepted)
	if not result.ok:
		return SessionCoordinatorResult.failed(result.error_code, result.error_message, result.events)
	_context.session_interaction = null
	_context.session_continuation.clear()
	return SessionCoordinatorResult.completed(result.events)


func begin_runtime_service(service_id: String, operation: ScenarioRuntimeOperationResult) -> SessionCoordinatorResult:
	if operation == null:
		return SessionCoordinatorResult.failed(&"service_failed", "The selected service returned no operation result.", _no_events())
	if operation.state == ScenarioRuntimeOperationResult.State.FAILED:
		return SessionCoordinatorResult.failed(operation.error_code, operation.error_message, operation.events)
	if operation.state != ScenarioRuntimeOperationResult.State.WAITING or operation.interaction == null:
		return SessionCoordinatorResult.failed(&"service_failed", "The selected service did not produce its required interaction.", operation.events)
	_context.set_continuation(ServiceContinuations.interaction(service_id, operation.continuation))
	_context.session_interaction = operation.interaction
	return SessionCoordinatorResult.waiting(_context.session_interaction, operation.events)


func _respond_runtime_service(response: InteractionResponse) -> SessionCoordinatorResult:
	var service := _context.session_continuation.service()
	if service == null or service.runtime_continuation == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The pending service has no runtime continuation.")
	var result := _context.runtime_api.resume_classic(service.runtime_continuation, response, response.request_id)
	if result.is_rejection:
		return SessionCoordinatorResult.rejected(result.error_code, result.error_message)
	if result.state == ScenarioRuntimeOperationResult.State.FAILED:
		return SessionCoordinatorResult.failed(result.error_code, result.error_message, result.events)
	if result.state == ScenarioRuntimeOperationResult.State.WAITING:
		service.runtime_continuation = result.continuation.copy()
		_context.session_interaction = result.interaction
		return SessionCoordinatorResult.waiting(_context.session_interaction, result.events)
	_context.session_interaction = null
	_context.session_continuation.clear()
	return SessionCoordinatorResult.completed(result.events)


func _respond_drop_item(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.YesNoBody
	if response.kind != InteractionRequest.YES_NO or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Dropping an item requires a yes/no response.")
	var targeting := _context.session_continuation.targeting()
	if targeting == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The item awaiting drop confirmation is unavailable.")
	var character_id := targeting.character_id
	var instance_id := targeting.instance_id
	var character := _context.state.party.character_by_id(character_id)
	var instance := _context.item_instance(character, instance_id)
	var definition: ItemDefinition = null if instance == null else _context.content.items.item_by_id(instance.definition_id)
	if character == null or instance == null or definition == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The item awaiting drop confirmation is unavailable.")
	var probe := _context.rules.inventory.classic_drop_probe(character, instance)
	if not probe.allowed:
		return SessionCoordinatorResult.rejected(&"item_cannot_drop", probe.reason)
	_context.session_interaction = null
	_context.session_continuation.clear()
	if not body.accepted:
		return SessionCoordinatorResult.completed(_single_event(DomainEvent.new(&"item_drop_declined", {"characterId": character.id, "instanceId": instance.id})))
	var removed := _context.rules.inventory.remove_item(character, instance.id, definition)
	if removed == null:
		return SessionCoordinatorResult.failed(&"item_drop_failed", "The item could not be removed from inventory.")
	return SessionCoordinatorResult.completed([
		DomainEvent.new(&"item_dropped", {"characterId": character.id, "instanceId": instance.id, "itemId": definition.id}),
		DomainEvent.new(&"sound_requested", {"soundId": 655, "waitForCompletion": false, "source": "classic-item-drop"}),
	])


func _respond_character_spell_confirmation(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.YesNoBody
	if response.kind != InteractionRequest.YES_NO or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Starting-spell confirmation requires a yes/no response.")
	var application := _context.session_continuation.character_spell_confirmation()
	if application == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The character awaiting starting-spell confirmation is unavailable.")
	var character_id := application.character_id
	if _context.state.character_draft == null or _context.state.character_draft.generated_character == null or _context.state.character_draft.generated_character.id != character_id:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The character awaiting starting-spell confirmation is unavailable.")
	_context.session_interaction = null
	_context.session_continuation.clear()
	if not body.accepted:
		return SessionCoordinatorResult.completed(_single_event(DomainEvent.new(&"character_spell_confirmation_declined", {"characterId": character_id})))
	return _commit_character_draft(_single_event(DomainEvent.new(&"character_spell_confirmation_accepted", {"characterId": character_id})))


func _respond_character_vault_publication(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.YesNoBody
	if response.kind != InteractionRequest.YES_NO or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Character-vault publication requires a yes/no response.")
	var application := _context.session_continuation.character_vault_publication()
	if application == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The character awaiting vault publication is unavailable.")
	var character_id := application.character_id
	var character := _context.state.party.character_by_id(character_id)
	if _context.state.party_setup_completed or character == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The character awaiting vault publication is unavailable.")
	_context.session_interaction = null
	_context.session_continuation.clear()
	if body.accepted:
		return SessionCoordinatorResult.completed(_single_event(DomainEvent.new(&"character_publication_requested", {"characterId": character_id})))
	return SessionCoordinatorResult.completed(_single_event(DomainEvent.new(&"character_publication_declined", {"characterId": character_id})))


func _respond_session_retreat(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.YesNoBody
	if response.kind != InteractionRequest.YES_NO or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Escape confirmation requires a yes/no response.")
	var continuation := _context.session_continuation.combat()
	if continuation == null or _context.state.combat == null or _context.state.combat.completed or _context.state.combat.battle_id != continuation.battle_id or _context.state.combat.turns.active_actor_id() != continuation.actor_id:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The character awaiting Escape confirmation is unavailable.")
	var pending_interaction := _context.session_interaction
	var pending_continuation := _context.session_continuation.copy()
	_context.session_interaction = null
	_context.session_continuation.clear()
	if not body.accepted and CombatActivationConditions.awaits_flee_question(_context.state.combat, continuation.actor_id):
		return _finish_prompted_combat_result(_context.rules.combat_flow.submit_action(_context.state, _context.content, continuation.actor_id, &"stay_and_fight", "", _context.rng), pending_interaction, pending_continuation)
	if not body.accepted:
		return SessionCoordinatorResult.completed(_single_event(DomainEvent.new(&"combat_retreat_declined", {"actorId": continuation.actor_id, "mode": String(continuation.mode), "source": "classic"})))
	var result := _context.rules.combat_flow.retreat_character(_context.state, _context.content, continuation.actor_id, continuation.mode, continuation.destination, _context.rng)
	return _finish_prompted_combat_result(result, pending_interaction, pending_continuation)


func _respond_session_friendly_collision(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.ChoiceBody
	if response.kind != InteractionRequest.INDEXED_CHOICE or body == null or not body.cancelled and body.index not in [0, 1]:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "The Classic friendly-collision choice requires Swap Positions, Attack Friend, or Back out.")
	var continuation := _context.session_continuation.combat()
	if continuation == null or _context.state.combat == null or _context.state.combat.completed or _context.state.combat.battle_id != continuation.battle_id or _context.state.combat.turns.active_actor_id() != continuation.actor_id or _context.rules.combat_flow.reactions.friendly_collision_target_id(_context.state, continuation.actor_id, continuation.destination).is_empty():
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The adjacent ally awaiting a collision choice is unavailable.")
	var pending_interaction := _context.session_interaction
	var pending_continuation := _context.session_continuation.copy()
	_context.session_interaction = null
	_context.session_continuation.clear()
	var action := &"cancel" if body.cancelled else &"swap" if body.index == 0 else &"attack"
	var result := _context.rules.combat_flow.move_character(_context.state, _context.content, continuation.actor_id, continuation.destination, _context.rng, false, action)
	return _finish_prompted_combat_result(result, pending_interaction, pending_continuation)


## A rejected prompted combat action keeps its prompt so the player can choose again.
func _finish_prompted_combat_result(result: CombatFlowResult, pending_interaction: InteractionRequest, pending_continuation: SessionContinuation) -> SessionCoordinatorResult:
	if result.is_rejection:
		_context.session_interaction = pending_interaction
		_context.set_continuation(pending_continuation)
	return finish_combat_result(result)


func finish_with_age_updates(events: Array[DomainEvent], updates: Array[AgeUpdateRequestBody], resume_kind: StringName, resume_continuation: SessionContinuation = null) -> SessionCoordinatorResult:
	if resume_kind == &"combat-monster-turns" and _context.state.combat != null:
		_context.state.combat.pending_operations.age_updates.clear()
	if updates.is_empty():
		if resume_kind == &"post-move":
			_context.set_continuation(resume_continuation.copy())
			return _context.exploration().continue_post_move(events)
		if resume_kind == &"post-clock":
			_context.set_continuation(resume_continuation.copy())
			return _context.exploration().continue_post_time(events)
		if resume_kind == &"combat-monster-turns":
			return _continue_after_session_combat_age_update(events)
		return SessionCoordinatorResult.completed(events)
	var age := AgeContinuationBody.new()
	for update: AgeUpdateRequestBody in updates:
		age.updates.append(InteractionRequest.age_update_body("session.age-copy", update).body as AgeUpdateRequestBody)
	age.index = 1
	age.resume_kind = resume_kind
	age.resume_continuation = null if resume_continuation == null else resume_continuation.copy()
	_context.set_continuation(CharacterContinuations.age_updates(age))
	_context.session_interaction = InteractionRequest.age_update_body(_session_age_update_request_id(updates[0], 0), updates[0])
	events.append(CharacterAgingResult.sound_event_for_update(updates[0]))
	return SessionCoordinatorResult.waiting(_context.session_interaction, events)


func _respond_session_age_update(response: InteractionResponse) -> SessionCoordinatorResult:
	if response.kind != InteractionRequest.AGE_UPDATE or response.body is not InteractionResponse.EmptyBody:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Classic age updates require an empty age-update acknowledgement.")
	var age := _context.session_continuation.age()
	if age == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The age-update queue is unavailable.")
	var updates := age.updates
	var index := age.index
	if updates.is_empty() or index < 1 or index > updates.size():
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The age-update queue is unavailable.")
	var acknowledged: AgeUpdateRequestBody = updates[index - 1]
	var events: Array[DomainEvent] = [DomainEvent.new(&"character_age_update_acknowledged", {"characterId": acknowledged.character_id})]
	if index < updates.size():
		var next_payload: AgeUpdateRequestBody = updates[index]
		age.index = index + 1
		_context.session_interaction = InteractionRequest.age_update_body(_session_age_update_request_id(next_payload, index), next_payload)
		events.append(CharacterAgingResult.sound_event_for_update(next_payload))
		return SessionCoordinatorResult.waiting(_context.session_interaction, events)
	var resume_kind := age.resume_kind
	var resume_continuation := age.resume_continuation
	_context.session_interaction = null
	_context.session_continuation.clear()
	if resume_kind == &"post-move":
		_context.set_continuation(resume_continuation.copy())
		return _context.exploration().continue_post_move(events)
	if resume_kind == &"post-clock":
		_context.set_continuation(resume_continuation.copy())
		return _context.exploration().continue_post_time(events)
	if resume_kind == &"combat-monster-turns":
		return _continue_after_session_combat_age_update(events)
	if resume_kind == &"completed":
		return SessionCoordinatorResult.completed(events)
	return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The age-update queue has no valid completion path.", events)


func _continue_after_session_combat_age_update(events: Array[DomainEvent]) -> SessionCoordinatorResult:
	var continued := _context.rules.combat_flow.continue_after_age_update(_context.state, _context.content, _context.rng)
	if not continued.ok:
		return SessionCoordinatorResult.failed(continued.error_code, continued.error_message, events)
	events.append_array(continued.events)
	if not continued.age_updates.is_empty():
		return finish_with_age_updates(events, continued.age_updates, &"combat-monster-turns")
	if continued.death_macro != null:
		return _context.scenario().start_session_death_macro(continued.death_macro, events)
	if _context.state.combat.round_cursor != null and _context.state.combat.round_cursor.phase == &"battle-macro":
		return SessionBattleMacroWorkflow.start(_context, events)
	if continued.completed:
		return _context.scenario().finish_direct_battle(events)
	return SessionCoordinatorResult.completed(events)


func _session_age_update_request_id(update: AgeUpdateRequestBody, index: int) -> String:
	return "session.age-update:%s:%d:%d" % [update.character_id, _context.next_revision(), index]


func _respond_session_ally_selection(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.AllySelectionBody
	if response.kind != &"ally_selection" or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Ally selection requires selectedIds.")
	var continuation := _context.session_continuation.combat()
	if continuation == null or _context.state.combat == null or not _context.state.combat.completed or _context.state.combat.battle_id != continuation.battle_id:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The completed battle is unavailable for ally selection.")
	# Development saves from before the Castle body-count correction can retain an
	# impossible empty selection boundary. Re-evaluate the source-backed candidate
	# set and advance it exactly as a fresh terminal battle now does.
	if _context.rules.combat_flow.rounds.ally_selection_payload(_context.state, _context.content).is_empty():
		_context.session_interaction = null
		_context.session_continuation.clear()
		return _context.scenario().finish_direct_battle_recovery(_no_events())
	var result := _context.rules.combat_flow.apply_ally_selection(_context.state, _context.content, body.selected_ids)
	if result.is_rejection:
		return SessionCoordinatorResult.rejected(result.error_code, result.error_message)
	if not result.ok:
		return SessionCoordinatorResult.failed(result.error_code, result.error_message)
	_context.session_interaction = null
	_context.session_continuation.clear()
	var events: Array[DomainEvent] = []
	events.assign(result.events)
	return _context.scenario().finish_direct_battle_recovery(events)


func _respond_session_fumble_recovery(response: InteractionResponse) -> SessionCoordinatorResult:
	var body := response.body as InteractionResponse.TreasureBody
	if response.kind != InteractionRequest.TREASURE_DISTRIBUTION or body == null:
		return SessionCoordinatorResult.rejected(&"invalid_interaction_response", "Fumbled-weapon recovery requires a treasure-distribution response.")
	var continuation := _context.session_continuation.combat()
	if continuation == null or _context.state.combat == null or not _context.state.combat.completed or _context.state.combat.battle_id != continuation.battle_id:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The completed battle is unavailable for fumbled-weapon recovery.")
	var result := _context.rules.combat_flow.apply_fumble_recovery(_context.state, _context.content, body.action, body.instance_id, body.character_id)
	if result.is_rejection:
		return SessionCoordinatorResult.rejected(result.error_code, result.error_message)
	if not result.ok:
		return SessionCoordinatorResult.failed(result.error_code, result.error_message)
	_context.session_interaction = null
	_context.session_continuation.clear()
	var events: Array[DomainEvent] = []
	events.assign(result.events)
	return _context.scenario().finish_direct_battle_recovery(events)


func _respond_session_battle_reward(response: InteractionResponse) -> SessionCoordinatorResult:
	var continuation := _context.session_continuation.reward()
	if continuation == null or _context.state.combat == null or not _context.state.combat.completed or _context.state.combat.battle_id != continuation.battle_id:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The completed battle is unavailable for reward distribution.")
	if continuation.runtime_continuation == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The battle reward continuation is unavailable.")
	var return_continuation := _context.battle_return_continuation.copy()
	var result := _context.runtime_api.resume_classic(continuation.runtime_continuation, response, response.request_id)
	if result.is_rejection:
		return SessionCoordinatorResult.rejected(result.error_code, result.error_message)
	if result.state == ScenarioRuntimeOperationResult.State.FAILED:
		return SessionCoordinatorResult.failed(result.error_code, result.error_message, result.events)
	if result.state == ScenarioRuntimeOperationResult.State.WAITING:
		continuation.runtime_continuation = result.continuation.copy()
		_context.session_interaction = result.interaction
		return SessionCoordinatorResult.waiting(_context.session_interaction, result.events)
	_context.session_interaction = null
	_context.session_continuation.clear()
	return _context.scenario().finish_after_direct_battle(result.events, return_continuation, result.battle_return)


func finish_magic_transition(result: MagicTransitionResult) -> SessionCoordinatorResult:
	if result == null:
		return SessionCoordinatorResult.failed(&"invalid_workflow_result", "The magic workflow returned no result.")
	if not result.ok:
		return SessionCoordinatorResult.rejected(result.error_code, result.error_message) if result.is_rejection else SessionCoordinatorResult.failed(result.error_code, result.error_message, result.events)
	if result.completed:
		return finish_with_age_updates(result.events, result.age_updates, &"completed")
	if result.continuation == null or result.continuation.is_empty() or result.interaction == null:
		return SessionCoordinatorResult.failed(&"invalid_workflow_result", "The magic workflow returned an incomplete interaction transition.")
	_context.set_continuation(result.continuation)
	_context.session_interaction = result.interaction
	return SessionCoordinatorResult.waiting(_context.session_interaction, result.events)


func _commit_character_draft(events: Array[DomainEvent] = []) -> SessionCoordinatorResult:
	var result := LifecyclePartyWorkflow.commit_character_draft(_context.workflow_context())
	if not result.ok:
		return SessionCoordinatorResult.failed(result.error_code, result.error_message, events)
	events.append_array(result.events)
	var request_id := "character-vault:%s:%d" % [result.character_id, _context.next_revision()]
	_context.set_continuation(CharacterContinuations.vault_publication(result.character_id))
	_context.session_interaction = SessionInteractionFactory.character_vault_confirmation(request_id, result.character_name)
	events.append(DomainEvent.new(&"character_vault_confirmation_requested", {"characterId": result.character_id}))
	return SessionCoordinatorResult.waiting(_context.session_interaction, events)


func finish_combat_result(result: CombatFlowResult) -> SessionCoordinatorResult:
	if result.is_rejection:
		return SessionCoordinatorResult.rejected(result.error_code, result.error_message)
	if not result.ok:
		return SessionCoordinatorResult.failed(result.error_code, result.error_message)
	if not result.age_updates.is_empty():
		return finish_with_age_updates(result.events, result.age_updates, &"combat-monster-turns")
	if result.death_macro != null:
		return _context.scenario().start_session_death_macro(result.death_macro, result.events)
	if _context.state.combat != null and _context.state.combat.round_cursor != null and _context.state.combat.round_cursor.phase == &"battle-macro":
		return SessionBattleMacroWorkflow.start(_context, result.events)
	var pending := _context.state.combat.pending_reaction if _context.state.combat != null else null
	if pending != null and pending.awaits_friendly_collision_choice():
		var collision := CombatContinuationBody.new()
		collision.battle_id = _context.state.combat.battle_id
		collision.actor_id = pending.mover_id
		collision.mode = &"friendly"
		collision.destination = pending.destination
		_context.set_continuation(CombatContinuations.friendly_collision(collision))
		_context.session_interaction = CombatInteractionRequestBuilder.friendly_collision("session.combat-friendly-collision:%d" % _context.next_revision())
		return SessionCoordinatorResult.waiting(_context.session_interaction, result.events)
	var active_id := _context.state.combat.turns.active_actor_id() if _context.state.combat != null else ""
	if not result.completed and CombatActivationConditions.awaits_flee_question(_context.state.combat, active_id):
		# Castle forcemove canflee asks before an animated character's next step (FD-COMBAT-024).
		var question := CombatContinuationBody.new()
		question.battle_id = _context.state.combat.battle_id
		question.actor_id = active_id
		question.mode = &"edge"
		question.destination = _context.state.combat.battlefield.actors.actor_position(active_id)
		_context.set_continuation(CombatContinuations.retreat_confirmation(question))
		_context.session_interaction = SessionInteractionFactory.retreat_confirmation("session.combat-retreat:%d" % _context.next_revision())
		return SessionCoordinatorResult.waiting(_context.session_interaction, result.events)
	if result.completed:
		return _context.scenario().finish_direct_battle(result.events)
	return SessionCoordinatorResult.completed(result.events)


func open_contextual_service(service_id: String, preceding_events: Array[DomainEvent]) -> SessionCoordinatorResult:
	var request_id := "service:%s:%d" % [service_id, _context.current_revision()]
	var operation: ScenarioRuntimeOperationResult
	if service_id == "realmz.service.temple":
		operation = _context.runtime_api.request_available_temple(request_id)
	elif service_id == "realmz.service.bank":
		operation = _context.runtime_api.request_available_bank(request_id)
	elif service_id == _context.state.location_services.active_shop_id:
		operation = _context.runtime_api.request_available_shop(request_id)
	else:
		return SessionCoordinatorResult.failed(&"service_unavailable", "The selected service is not available at this location.", preceding_events)
	operation.events = preceding_events + operation.events
	return begin_runtime_service(service_id, operation)
