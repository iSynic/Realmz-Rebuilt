## Defines the typed game session contract used by playthrough transactions.

class_name GameSession
extends RefCounted

const SessionNavigationQuery = preload("res://src/playthrough/session/session_navigation_queries.gd")

var _context: SessionContext = SessionContext.new()
var navigation: SessionNavigationQuery = SessionNavigationQuery.new(_context)
var _started: bool = false
var _view_projector := SessionViewProjector.new()
var _exploration_coordinator: SessionExplorationCoordinator
var _scenario_coordinator: SessionScenarioCoordinator
var _response_coordinator: SessionResponsesCoordinator
var _debug_coordinator: SessionDebugCoordinator
var _intent_coordinator: SessionIntentCoordinator
var _debug_operation_active: bool = false
var _living_party_ids: Dictionary[String, bool] = {}
var _battle_at_boundary: bool = false


func _ensure_coordinators() -> void:
	if _exploration_coordinator != null:
		return
	_exploration_coordinator = SessionExplorationCoordinator.new(_context)
	_scenario_coordinator = SessionScenarioCoordinator.new(_context)
	_response_coordinator = SessionResponsesCoordinator.new(_context)
	_context.bind_coordinators(_exploration_coordinator, _scenario_coordinator, _response_coordinator)
	_debug_coordinator = SessionDebugCoordinator.new(_context)
	_intent_coordinator = SessionIntentCoordinator.new(_context)


func _release_coordinators() -> void:
	_context.release_coordinators()
	_exploration_coordinator = null
	_scenario_coordinator = null
	_response_coordinator = null
	_debug_coordinator = null
	_intent_coordinator = null


func _commit_coordinator_result(result: SessionCoordinatorResult, setup_checkpoint: SessionRestoreCandidate = null) -> SessionStep:
	_release_coordinators()
	if result == null:
		return _finish_failed(&"invalid_coordinator_result", "The session coordinator returned no typed result.", [])
	if setup_checkpoint != null and result.state == SessionCoordinatorResult.State.FAILED and not result.commit_failure:
		_context.restore(_context.content, setup_checkpoint)
		_view_projector.clear()
	match result.state:
		SessionCoordinatorResult.State.COMPLETED:
			return _finish_completed(result.events)
		SessionCoordinatorResult.State.WAITING:
			return _finish_waiting(result.interaction, result.events)
		SessionCoordinatorResult.State.FAILED:
			var fault := _latch_deferred_reference_fault(result.error_code, result.error_message)
			if fault != null:
				var events: Array[DomainEvent] = []
				events.assign(result.events)
				events.append(DomainEvent.new(&"scenario_runtime_faulted", fault.to_data()))
				return _finish_failed(&"scenario_content_fault", fault.display_message(), events)
			return _finish_failed(result.error_code, result.error_message, result.events) if result.commit_failure else SessionStep.failed(_context.current_revision(), result.error_code, result.error_message)
		SessionCoordinatorResult.State.CLOSE:
			return _commit_close(result.events, result.close_reason)
	return _finish_failed(&"invalid_coordinator_result", "The session coordinator returned an unknown state.", [])


func start(content: RealmzContent, initial_seed: int) -> SessionStep:
	if _started:
		return SessionStep.failed(_context.current_revision(), &"session_already_started", "The session has already started.")
	if content == null or content.scenario == null:
		return SessionStep.failed(_context.current_revision(), &"invalid_content", "Validated Realmz content is required.")
	var start_map := content.world.map_by_id(content.start_map_id)
	if start_map == null or start_map.topology.cell_at(content.start_coordinate) == null:
		return SessionStep.failed(_context.current_revision(), &"invalid_start_location", "The package start location is unavailable.")
	_context.begin(content, initial_seed)
	_view_projector.clear()
	_started = true
	_record_current_visibility()
	_living_party_ids.clear()
	_settle_field_deaths()
	return SessionStep.completed(_context.current_revision(), [DomainEvent.new("session_started", {"campaignId": content.campaign_id})])


func prepare_party(catalog: ScenarioSetupCatalog, initial_seed: int) -> SessionStep:
	if _started or catalog == null or catalog.content == null:
		return SessionStep.failed(_context.current_revision(), &"invalid_party_preparation", "An unused session and validated setup catalog are required.")
	var preparation := PartyPreparationState.new()
	preparation.prepare(catalog, initial_seed)
	_context = preparation
	navigation = SessionNavigationQuery.new(_context)
	_started = true
	_view_projector.clear()
	return SessionStep.completed(_context.current_revision())


func is_preparing_party() -> bool:
	return _started and _context is PartyPreparationState and (_context as PartyPreparationState).awaiting_world


func activate_prepared_party(content: RealmzContent) -> SessionStep:
	if not is_preparing_party() or content == null or content.scenario == null or content.world == null:
		return SessionStep.failed(_context.current_revision(), &"invalid_party_preparation", "The complete validated scenario is required.")
	var start_map := content.world.map_by_id(content.start_map_id)
	if start_map == null or start_map.topology.cell_at(content.start_coordinate) == null:
		return SessionStep.failed(_context.current_revision(), &"invalid_start_location", "The package start location is unavailable.")
	if not (_context as PartyPreparationState).activate(content):
		return SessionStep.failed(_context.current_revision(), &"party_preparation_mismatch", "The prepared party does not match this scenario, or character creation is still active.")
	_view_projector.clear()
	return _finish_completed([])


func restore(content: RealmzContent, save_envelope: SessionSnapshot) -> SessionStep:
	var result := SessionRestoreValidator.validate(content, save_envelope)
	if not result.ok:
		return SessionStep.failed(_context.current_revision(), result.error_code, result.error_message)
	_context.restore(content, result.candidate)
	_view_projector.clear()
	_started = true
	_record_current_visibility()
	_living_party_ids.clear()
	_settle_field_deaths()
	return SessionStep.completed(_context.current_revision(), [DomainEvent.new("session_restored")])


func close() -> SessionStep:
	if not _started:
		return SessionStep.failed(_context.current_revision(), &"session_not_started", "There is no active session to close.")
	if is_preparing_party(): return _commit_close([], "party-preparation")
	if _context.runtime_fault != null:
		return _commit_close([], "scenario-content-fault")
	var pending := _pending_interaction()
	if (_context.scenario_vm.is_active() and pending == null) or (pending != null and pending.kind != InteractionRequest.COMBAT):
		return SessionStep.failed(_context.current_revision(), &"session_not_committed", "The session can close only at a committed boundary.")
	# Castle permits End Adventure during combat after confirmation. Abandon the
	# interrupted combat/VM interaction before the synchronous Global hooks run.
	if pending != null:
		_context.reset_scenario_execution()
	return _start_application_hook(ScenarioApplicationHooks.END_ADVENTURE, "end-adventure", "", [])


func _commit_close(events: Array[DomainEvent], reason: String) -> SessionStep:
	var campaign_id := _context.content.campaign_id
	_context.clear()
	_view_projector.clear()
	_started = false
	_context.set_revision(_context.next_revision())
	var completed_events: Array[DomainEvent] = []
	completed_events.assign(events)
	completed_events.append(DomainEvent.new(&"session_ended", {"campaignId": campaign_id, "reason": reason}))
	return SessionStep.completed(_context.current_revision(), completed_events)


func submit_intent(intent: PlayerIntent) -> SessionStep:
	if not _started:
		return SessionStep.failed(_context.current_revision(), &"session_not_started", "Start or restore the session first.")
	if _context.runtime_fault != null:
		return SessionStep.failed(_context.current_revision(), &"scenario_session_faulted", _context.runtime_fault.display_message())
	if intent == null:
		return SessionStep.failed(_context.current_revision(), &"invalid_intent", "A typed player intent is required.")
	if not intent.is_valid():
		return SessionStep.failed(_context.current_revision(), &"invalid_intent_payload", "The player intent payload does not match its kind.")
	if is_preparing_party() and intent.kind in [PlayerIntent.Kind.CREATE_PARTY, PlayerIntent.Kind.BEGIN_ADVENTURE]:
		return SessionStep.failed(_context.current_revision(), &"campaign_preparing", "The complete scenario must be ready before Play.")
	if not SessionCombatTargetingPolicy.pending_cast_allows_intent(_context.state, intent):
		return SessionStep.failed(_context.current_revision(), &"combat_cast_pending", "Finish or cancel the staged combat action before choosing another action.")
	if intent.kind == PlayerIntent.Kind.SET_COMBAT_AUTO:
		return _set_combat_auto(intent)
	if _pending_interaction() != null or _context.scenario_vm.is_active():
		return SessionStep.failed(_context.current_revision(), &"interaction_pending", "Respond to the pending interaction first.")
	if not _context.state.party_setup_completed and intent.kind not in [PlayerIntent.Kind.CREATE_PARTY, PlayerIntent.Kind.BEGIN_ADVENTURE, PlayerIntent.Kind.IMPORT_VAULT_CHARACTER, PlayerIntent.Kind.IMPORT_SAVED_PARTY, PlayerIntent.Kind.GENERATE_CHARACTER_DRAFT, PlayerIntent.Kind.CANCEL_CHARACTER_DRAFT, PlayerIntent.Kind.SET_CHARACTER_DRAFT_SPELLS, PlayerIntent.Kind.FINALIZE_CHARACTER, PlayerIntent.Kind.REMOVE_PARTY_MEMBER, PlayerIntent.Kind.SET_PARTY_SETUP_OPTIONS, PlayerIntent.Kind.SET_ADVENTURE_RULES]:
		return SessionStep.failed(_context.current_revision(), &"party_setup_incomplete", "Finish party setup before beginning the adventure.")
	if _context.state.combat != null and not _context.state.combat.completed and intent.kind not in [PlayerIntent.Kind.USE_ITEM, PlayerIntent.Kind.USE_ITEM_ON_TARGET, PlayerIntent.Kind.CAST_SPELL, PlayerIntent.Kind.CHOOSE_COMBAT_ACTION, PlayerIntent.Kind.COMBAT_MOVE, PlayerIntent.Kind.COMBAT_TARGETING, PlayerIntent.Kind.EQUIP_ITEM, PlayerIntent.Kind.UNEQUIP_ITEM, PlayerIntent.Kind.SPLIT_ITEM, PlayerIntent.Kind.JOIN_ITEM, PlayerIntent.Kind.DROP_ITEM]:
		return SessionStep.failed(_context.current_revision(), &"battle_in_progress", "Resolve the active battle before returning to exploration.")
	var setup_checkpoint := _setup_checkpoint()
	if _context.content.package_schema_version >= 7 and not _context.state.party_setup_completed and setup_checkpoint == null:
		return SessionStep.failed(_context.current_revision(), &"invalid_setup_checkpoint", "The creation state could not be safely detached.")
	_ensure_coordinators()
	return _commit_coordinator_result(_intent_coordinator.submit(intent), setup_checkpoint)


func _setup_checkpoint() -> SessionRestoreCandidate:
	return SessionRestoreCandidate.capture_setup(_context) if _context.content.package_schema_version >= 7 and not _context.state.party_setup_completed else null


func apply_debug_command(command: SessionDebugCommand) -> SessionStep:
	if not _started or is_preparing_party():
		return SessionStep.failed(_context.current_revision(), &"debug_command_unavailable", "Debug commands require a committed active adventure boundary.")
	if _context.runtime_fault != null:
		return SessionStep.failed(_context.current_revision(), &"scenario_session_faulted", _context.runtime_fault.display_message())
	_ensure_coordinators()
	var result: SessionCoordinatorResult = _debug_coordinator.run(command)
	if _debug_coordinator.started_ephemeral_operation:
		_debug_operation_active = true
	return _commit_coordinator_result(result)


func respond(response: InteractionResponse) -> SessionStep:
	if not _started:
		return SessionStep.failed(_context.current_revision(), &"session_not_started", "Start or restore the session first.")
	if _context.runtime_fault != null:
		return SessionStep.failed(_context.current_revision(), &"scenario_session_faulted", _context.runtime_fault.display_message())
	var pending := _pending_interaction()
	if pending == null:
		return SessionStep.failed(_context.current_revision(), &"no_interaction_pending", "There is no interaction to resume.")
	if response == null or response.request_id != pending.request_id:
		return SessionStep.failed(_context.current_revision(), &"interaction_mismatch", "The response does not match the pending request.")
	if not response.is_supported_kind():
		return SessionStep.failed(_context.current_revision(), &"invalid_interaction_response", "The response payload does not match its interaction kind.")
	var shop_body := response.body as InteractionResponse.ShopBody
	if pending.kind == InteractionRequest.SHOP and shop_body != null and shop_body.action in [&"trade", &"equip", &"unequip"]:
		return _respond_shop_trade(response, shop_body)
	var combat_body := response.body as InteractionResponse.CombatBody
	_ensure_coordinators()
	if pending.kind == InteractionRequest.COMBAT and combat_body != null and SessionIntentCoordinator.is_inventory_combat_action(combat_body.action) and not _intent_coordinator.is_hooked_scenario_item_use(combat_body):
		return _commit_coordinator_result(_intent_coordinator.submit_combat_inventory_response(combat_body))
	if _context.session_interaction != null:
		var session_result := _respond_session_interaction(response)
		if _debug_operation_active and _context.session_interaction == null:
			_debug_operation_active = false
		return session_result
	var result := _context.scenario_vm.resume(response, _context.runtime_api)
	if _debug_operation_active and not result.is_rejection and result.state != ScenarioVmResult.State.WAITING:
		_debug_operation_active = false
	var events: Array[DomainEvent] = []
	events.append_array(result.events)
	return _finish_resumed_vm_result(result, events)


func _respond_shop_trade(response: InteractionResponse, body: InteractionResponse.ShopBody) -> SessionStep:
	# Trade names a destination; equipping and unequipping at the counter must not.
	if body.character_id.is_empty() or body.instance_id.is_empty() or body.target_character_id.is_empty() == (body.action == &"trade") or not body.stock_key.is_empty() or not body.denomination.is_empty() or body.amount != 0:
		return SessionStep.failed(_context.current_revision(), &"invalid_interaction_response", "A Shop item change requires an item and its owner, and Trade a destination character.")
	# A Shop refresh preserves the service or VM continuation after custody changes.
	var refresh := InteractionResponse.new(response.request_id, response.kind, InteractionResponse.ShopBody.new(&"refresh"))
	if _context.session_interaction != null:
		var service := _context.session_continuation.service()
		if service == null or service.runtime_continuation == null:
			return SessionStep.failed(_context.current_revision(), &"invalid_session_continuation", "The pending Shop cannot be refreshed.")
	else:
		if _context.scenario_vm == null or _context.scenario_vm.pending_request() == null:
			return SessionStep.failed(_context.current_revision(), &"invalid_session_continuation", "The pending Shop cannot be refreshed.")
	# The custody change commits only together with a successful Shop refresh.
	var state_checkpoint := _context.state.to_data()
	var vm_checkpoint := _context.scenario_vm.snapshot() if _context.session_interaction == null else null
	var change := InventoryIntentPayloads.Action.new(body.instance_id, body.character_id, 1, body.target_character_id)
	var trade := InventoryWorkflow.trade_item(_context.workflow_context(), change) if body.action == &"trade" else InventoryWorkflow.equip_item(_context.workflow_context(), change) if body.action == &"equip" else InventoryWorkflow.unequip_item(_context.workflow_context(), change)
	if not trade.ok:
		return SessionStep.failed(_context.current_revision(), trade.error_code, trade.error_message)
	if _context.session_interaction != null:
		_ensure_coordinators()
		var service_result: SessionCoordinatorResult = _response_coordinator.respond_session_interaction(refresh)
		if service_result.state == SessionCoordinatorResult.State.FAILED and _context.state.restore_from_data(state_checkpoint):
			return SessionStep.failed(_context.current_revision(), service_result.error_code, service_result.error_message)
		service_result.events = trade.events + service_result.events
		return _commit_coordinator_result(service_result)
	var result := _context.scenario_vm.resume(refresh, _context.runtime_api)
	if result.state == ScenarioVmResult.State.FAILED and _context.state.restore_from_data(state_checkpoint) and (result.is_rejection or _context.scenario_vm.restore(vm_checkpoint)):
		return SessionStep.failed(_context.current_revision(), result.error_code, result.error_message)
	var events: Array[DomainEvent] = trade.events.duplicate()
	events.append_array(result.events)
	return _finish_resumed_vm_result(result, events)


func _finish_resumed_vm_result(result: ScenarioVmResult, events: Array[DomainEvent]) -> SessionStep:
	_ensure_coordinators()
	return _commit_coordinator_result(_scenario_coordinator.finish_resumed_vm_result(result, events))


func view(events: Array[DomainEvent] = []) -> GameView:
	if is_preparing_party():
		return _view_projector.project_party_preparation(_context.workflow_context(), _pending_interaction(), _context.current_revision())
	var result := _view_projector.project(_context.workflow_context(), _pending_interaction(), _context.current_revision(), _started, events)
	if result != null:
		result.runtime_fault = _context.runtime_fault.copy() if _context.runtime_fault != null else null
	if result != null and result.combat_action_request == null and result.pending_interaction == null and result.combat_view != null and result.combat_view.outcome == &"active":
		result.combat_action_request = _context.runtime_api.active_combat_request("session.combat-command:%d" % _context.current_revision())
	return result


func set_map_projection_size(requested_size: Vector2i) -> bool:
	return _view_projector.set_map_projection_size(requested_size)


func snapshot() -> SessionSnapshot:
	if not _started or _context.runtime_fault != null or _debug_operation_active or (_context.scenario_vm.is_active() and _context.scenario_vm.pending_request() == null):
		return null
	return _context.create_snapshot()


func rng_trace() -> Array[Dictionary]:
	return [] if _context.rng == null else _context.rng.trace()


func scenario_trace() -> Array[Dictionary]:
	return [] if _context.scenario_vm == null else _context.scenario_vm.trace()


func _set_combat_auto(intent: PlayerIntent) -> SessionStep:
	var payload := intent.payload as CombatIntentPayloads.Auto
	if _context.state == null or _context.state.combat == null or _context.state.combat.completed:
		return SessionStep.failed(_context.current_revision(), &"combat_auto_unavailable", "Persistent Auto can be changed only during an active battle.")
	var character := _context.state.party.character_by_id(payload.character_id)
	if character == null or character.current_health <= 0:
		return SessionStep.failed(_context.current_revision(), &"invalid_combat_auto_character", "Persistent Auto requires a living party character.")
	var pending := _pending_interaction()
	if pending != null:
		if pending.kind != InteractionRequest.COMBAT or _context.session_interaction != null:
			return SessionStep.failed(_context.current_revision(), &"interaction_pending", "Persistent Auto cannot replace this pending interaction.")
		if _context.scenario_vm != null and _context.scenario_vm.pending_request() == pending:
			var response_body := InteractionResponse.CombatBody.new(&"set_auto", payload.character_id)
			response_body.enabled = payload.enabled
			return respond(InteractionResponse.new(pending.request_id, pending.kind, response_body))
	var result := CombatCommandWorkflow.set_persistent_auto(_context.workflow_context(), payload)
	if not result.ok:
		return SessionStep.failed(_context.current_revision(), result.error_code, result.error_message)
	_ensure_coordinators()
	return _commit_coordinator_result(_response_coordinator.finish_combat_result(result))


func _continue_post_move(events: Array[DomainEvent]) -> SessionStep:
	_ensure_coordinators()
	return _commit_coordinator_result(_exploration_coordinator.continue_post_move(events))


func _start_application_hook(hook: StringName, resume_kind: StringName, service_id: String, preceding_events: Array[DomainEvent], suspended: ScenarioApplicationContinuationBody = null) -> SessionStep:
	_ensure_coordinators()
	return _commit_coordinator_result(_scenario_coordinator.start_application_hook(hook, resume_kind, service_id, preceding_events, suspended))


func _finish_completed(events: Array[DomainEvent]) -> SessionStep:
	_settle_field_deaths()
	_record_current_visibility()
	_context.set_revision(_context.next_revision())
	return SessionStep.completed(_context.current_revision(), events)


func _finish_waiting(request: InteractionRequest, events: Array[DomainEvent]) -> SessionStep:
	_settle_field_deaths()
	_record_current_visibility()
	_context.set_revision(_context.next_revision())
	return SessionStep.waiting(_context.current_revision(), request, events)


func _finish_failed(code: StringName, message: String, events: Array[DomainEvent]) -> SessionStep:
	_context.set_revision(_context.next_revision())
	return SessionStep.failed(_context.current_revision(), code, message, events)


func _latch_deferred_reference_fault(code: StringName, message: String) -> SessionRuntimeFault:
	if _context.content == null or not _context.content.requires_deferred_references:
		return null
	if _context.runtime_fault != null:
		return _context.runtime_fault
	var failure := _context.scenario_vm.diagnostics.failure_context() if _context.scenario_vm != null else {}
	if failure.is_empty() or failure.get("errorCode") != String(code) or failure.get("errorMessage") != message:
		return null
	var program_id: String = failure.get("programId", "")
	var slot: int = failure.get("slot", -1)
	var warning := _context.content.compatibility_warning_for(&"scenario-program", program_id, slot)
	if warning == null:
		for candidate: ScenarioCompatibilityWarning in _context.content.compatibility_warnings:
			if not candidate.target_id.is_empty() and message.contains(candidate.target_id):
				warning = candidate
				break
	var target_kind: StringName = warning.target_kind if warning != null else &"scenario-instruction"
	var target_id: String = warning.target_id if warning != null else "%s:%d" % [program_id, slot]
	var operands: Array[int] = []
	for value: Variant in failure.get("operands", []):
		if value is int:
			operands.append(value)
	var opcode: int = failure.get("opcode", 0)
	_context.runtime_fault = SessionRuntimeFault.new(_context.content.campaign_id, program_id, slot, opcode, operands, target_kind, target_id, code, message)
	return _context.runtime_fault


## FD-CHARACTER-006: a party member who falls outside combat loses Animated and
## every timed condition, as killbody.c does only in combat. Comparing committed
## boundaries catches every field damage source (traps, scenario damage, spells,
## items, condition ticks) without serializing anything; battle deaths are left
## to killbody's own clearing.
func _settle_field_deaths() -> void:
	if not _started or is_preparing_party() or _context.state == null:
		_living_party_ids.clear()
		return
	var combat := _context.state.combat
	var battle_now := combat != null and not combat.completed
	var living: Dictionary[String, bool] = {}
	for character: CharacterState in _context.state.party.characters():
		if character.current_health > 0:
			living[character.id] = true
		elif not _battle_at_boundary and not battle_now and _living_party_ids.has(character.id):
			var defs: Dictionary = _context.content.status_effects if _context.content != null else {}
			ConditionRules.clear_on_death(character, defs)
	_living_party_ids = living
	_battle_at_boundary = battle_now


func _record_current_visibility() -> void:
	if not _started or is_preparing_party() or _context.content == null or _context.state == null:
		return
	var map := _context.content.world.map_by_id(_context.state.party.map_id)
	if map == null or not map.uses_los:
		return
	var wizard_eye := _context.state.party.conditions.is_active(ConditionRules.PARTY_WIZARDS_EYE)
	var visible_coordinates := map.topology.exploration_visible_cells(_context.state.party.coordinate, _context.state.world, true, wizard_eye)
	_context.state.world.exploration.mark_seen_many(map.id, visible_coordinates)
	_view_projector.record_visibility(map.id, _context.state.party.coordinate, visible_coordinates, _context.state.world.topology.revision(), wizard_eye)


func _pending_interaction() -> InteractionRequest:
	if _context.session_interaction != null:
		return _context.session_interaction
	return _context.scenario_vm.pending_request() if _context.scenario_vm != null else null


func _respond_session_interaction(response: InteractionResponse) -> SessionStep:
	var setup_checkpoint := _setup_checkpoint()
	if _context.content.package_schema_version >= 7 and not _context.state.party_setup_completed and setup_checkpoint == null:
		return SessionStep.failed(_context.current_revision(), &"invalid_setup_checkpoint", "The creation state could not be safely detached.")
	_ensure_coordinators()
	return _commit_coordinator_result(_response_coordinator.respond_session_interaction(response), setup_checkpoint)
