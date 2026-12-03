## Runs interactive Phase 3 spell-cast and item-use hooks with full .r2save continuation support.

class_name SessionSafeHookWorkflow
extends RefCounted


static func start_spell_cast(context: SessionContext, caster: CharacterState, spell: SpellDefinition, power: int, in_combat: bool, target_ids: Array[String], coordinate: Vector2i = CombatFlow.INVALID_COORDINATE, rotation: int = 0, target_coordinates: Array[Vector2i] = []) -> SessionCoordinatorResult:
	var action_id := _str(spell.script_hooks, "onCast")
	if action_id.is_empty() or context.content.scenario.action_by_id(action_id) == null:
		return SessionCoordinatorResult.failed(&"unknown_scenario_action", "Spell onCast hook '%s' is unavailable." % action_id)
	var spell_cost := absi(spell.cost * power)
	if caster.spell_points < spell_cost:
		return SessionCoordinatorResult.rejected(&"insufficient_spell_points", "The caster lacks the spell points for this power level.")
	var checkpoint := _capture_checkpoint(context)
	caster.spell_points -= spell_cost
	var body := _spell_body(context, caster, spell, action_id, power, in_combat, target_ids, coordinate, rotation, target_coordinates, spell_cost)
	var default_target := caster.id if target_ids.is_empty() and spell.target_type == 5 else ""
	var hook_fields: Dictionary = {
		"caster": "char:" + caster.id,
		"spellId": spell.id,
		"targets": _target_handles(context.state, target_ids, default_target),
		"powerLevel": power,
		"inCombat": in_combat,
	}
	_bind_target_coordinate(context, hook_fields, caster.id, coordinate, in_combat)
	var start_event := DomainEvent.new(&"spell_cast_hook_started", {"characterId": caster.id, "spellId": spell.id, "actionId": action_id, "power": power, "inCombat": in_combat})
	return _launch_hook(context, body, &"spell", hook_fields, start_event, checkpoint)


static func start_item_use(context: SessionContext, character: CharacterState, instance: ItemInstance, item: ItemDefinition, in_combat: bool, target_ids: Array[String], coordinate: Vector2i = CombatFlow.INVALID_COORDINATE, rotation: int = 0, target_coordinates: Array[Vector2i] = []) -> SessionCoordinatorResult:
	var action_id := _str(item.script_hooks, "onUse")
	if action_id.is_empty() or context.content.scenario.action_by_id(action_id) == null:
		return SessionCoordinatorResult.failed(&"unknown_scenario_action", "Item onUse hook '%s' is unavailable." % action_id)
	var checkpoint := _capture_checkpoint(context)
	var body := _item_body(context, character, instance, item, action_id, in_combat, target_ids, coordinate, rotation, target_coordinates)
	var hook_fields: Dictionary = {
		"actor": "char:" + character.id,
		"itemId": item.id,
		"targets": _target_handles(context.state, target_ids, ""),
		"inCombat": in_combat,
	}
	_bind_target_coordinate(context, hook_fields, character.id, coordinate, in_combat)
	var start_event := DomainEvent.new(&"item_use_hook_started", {"characterId": character.id, "instanceId": instance.id, "itemId": item.id, "actionId": action_id, "inCombat": in_combat})
	return _launch_hook(context, body, &"item", hook_fields, start_event, checkpoint)


static func complete(context: SessionContext, outcome: Variant, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	var body := context.session_continuation.safe_hook()
	if body == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The interactive hook continuation is unavailable.", events)
	context.session_continuation.clear()
	var outcome_dict: Dictionary = outcome if outcome is Dictionary else {}
	if body.hook_kind == &"spell-cast":
		return _complete_spell_cast(context, body, outcome_dict, events)
	if body.hook_kind == &"item-use":
		return _complete_item_use(context, body, outcome_dict, events)
	return SessionCoordinatorResult.failed(&"invalid_session_continuation", "Unknown interactive hook continuation kind.", events)


static func continuation_is_valid(content: RealmzContent, state: GameState, continuation: SessionContinuation, vm_interaction: InteractionRequest, session_interaction: InteractionRequest) -> bool:
	var body := continuation.safe_hook()
	if body == null or not content.has_rule_hooks_capability or vm_interaction == null or session_interaction != null:
		return false
	if content.scenario.action_by_id(body.action_id) == null or state.party.character_by_id(body.actor_id) == null:
		return false
	if body.in_combat:
		if state.combat == null or state.combat.completed or state.combat.battle_id != body.source_battle_id:
			return false
	elif not body.source_battle_id.is_empty():
		return false
	if body.hook_kind == &"spell-cast":
		var spell := content.magic.spell_by_id(body.spell_id)
		return spell != null and _str(spell.script_hooks, "onCast") == body.action_id and body.power >= 1 and body.power <= 7 and body.spell_points_spent >= 0
	if body.hook_kind == &"item-use":
		var item := content.items.item_by_id(body.item_id)
		return item != null and _str(item.script_hooks, "onUse") == body.action_id and not body.instance_id.is_empty()
	return false


static func _launch_hook(context: SessionContext, body: SafeHookContinuationBody, calling_context: StringName, hook_fields: Dictionary, start_event: DomainEvent, checkpoint: Dictionary) -> SessionCoordinatorResult:
	context.set_continuation(ScenarioContinuations.safe_hook(body))
	var exec_ctx := ScenarioExecutionContext.calling(calling_context)
	if body.in_combat and not body.source_battle_id.is_empty():
		exec_ctx.set_battle(body.source_battle_id)
	var started := context.scenario_vm.start_hook_action(body.action_id, calling_context, hook_fields, exec_ctx)
	if started.state == ScenarioVmResult.State.FAILED:
		_rollback(context, checkpoint)
		return SessionCoordinatorResult.failed(started.error_code, started.error_message)
	var result := context.scenario_vm.run(context.runtime_api)
	var events: Array[DomainEvent] = [start_event]
	events.append_array(result.events)
	if result.state == ScenarioVmResult.State.SUSPENDED:
		_rollback(context, checkpoint)
		return SessionCoordinatorResult.failed(&"unsupported_vm_handoff_owner", "An interactive hook cannot suspend for total-party defeat.", events)
	if result.state == ScenarioVmResult.State.FAILED:
		if not _rollback(context, checkpoint):
			return SessionCoordinatorResult.failed(&"safe_hook_rollback_failed", "The failed interactive hook could not restore its session checkpoint.", events)
		return SessionCoordinatorResult.failed(result.error_code, result.error_message, events)
	if result.state == ScenarioVmResult.State.WAITING:
		return SessionCoordinatorResult.waiting(result.interaction, events)
	return complete(context, result.outcome, events)


static func _complete_spell_cast(context: SessionContext, body: SafeHookContinuationBody, outcome: Dictionary, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	var caster := context.state.party.character_by_id(body.actor_id)
	var spell := context.content.magic.spell_by_id(body.spell_id)
	if caster == null or spell == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The spell-cast hook owner is unavailable.", events)
	var cancelled := _flag(outcome, "cancel", false)
	var refund_sp := _flag(outcome, "refundSp", cancelled)
	var skip_default := _flag(outcome, "skipDefaultEffect", false)
	if refund_sp and body.spell_points_spent > 0:
		caster.spell_points += body.spell_points_spent
	events.append(DomainEvent.new(&"spell_cast_hook_completed", {"characterId": caster.id, "spellId": spell.id, "actionId": body.action_id, "cancelled": cancelled, "refundSp": refund_sp, "skipDefaultEffect": skip_default}))
	if cancelled:
		return SessionCoordinatorResult.completed(events)
	if not body.in_combat:
		return _finish_field_spell(context, body, caster, spell, refund_sp, skip_default, events)
	return _finish_combat_spell(context, body, caster, spell, skip_default, events)


static func _finish_field_spell(context: SessionContext, body: SafeHookContinuationBody, caster: CharacterState, spell: SpellDefinition, refund_sp: bool, skip_default: bool, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	if not skip_default and ClassicSpellDispositionRules.field_character_disposition(spell) == ClassicSpellDispositionRules.DISPOSITION_EXECUTABLE:
		var wf_ctx := context.workflow_context(events)
		var include_allies := FieldMagicResolver.includes_allies(context.state.party, spell, body.power)
		var selected_val: Variant = FieldMagicResolver.selected_targets(context.state.party, body.target_ids, include_allies)
		if selected_val is Dictionary:
			var selected: Dictionary = selected_val
			var allow_empty := spell.target_type == 7 or absi(spell.special) == 68
			var resolution := FieldMagicResolver.resolve(wf_ctx, caster, selected, spell, body.power, false, allow_empty)
			if resolution != null and resolution.cast:
				events.append(DomainEvent.new(&"field_spell_cast", {"characterId": caster.id, "spellId": spell.id, "power": body.power, "cost": 0 if refund_sp else body.spell_points_spent, "source": "phase3-spell-hook"}))
				caster.lifetime_record.record_spell_cast()
				var updates := FieldMagicResolver.append_events(wf_ctx, events, caster, spell, body.power, resolution, &"classic-field-spell", &"classic", &"field_spell_resolved")
				return context.responses().finish_with_age_updates(events, updates, &"completed")
	caster.lifetime_record.record_spell_cast()
	events.append(DomainEvent.new(&"field_spell_cast", {"characterId": caster.id, "spellId": spell.id, "power": body.power, "cost": 0 if refund_sp else body.spell_points_spent, "source": "phase3-spell-hook"}))
	return SessionCoordinatorResult.completed(events)


static func _finish_combat_spell(context: SessionContext, body: SafeHookContinuationBody, caster: CharacterState, spell: SpellDefinition, skip_default: bool, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	if context.state.combat == null or context.state.combat.completed or context.state.combat.battle_id != body.source_battle_id:
		return SessionCoordinatorResult.completed(events)
	if not skip_default and ClassicSpellDispositionRules.combat_character_disposition(spell) == ClassicSpellDispositionRules.DISPOSITION_EXECUTABLE:
		var target_sp := caster.spell_points
		if caster.spell_points < body.spell_points_spent:
			caster.spell_points = body.spell_points_spent
		var single_target := body.target_ids[0] if body.target_ids.size() == 1 else ""
		var coord := body.target_coordinate if body.has_target_coordinate else CombatFlow.INVALID_COORDINATE
		var combat_res := context.rules.combat_flow.cast_spell(context.state, context.content, caster.id, single_target, spell.id, body.power, context.rng, coord, body.rotation, body.target_ids, body.target_coordinates)
		if combat_res.ok:
			caster.spell_points = target_sp
		return _finish_combat_hook(context, combat_res, events)
	return _finish_custom_combat_turn(context, caster, true, events)


static func _complete_item_use(context: SessionContext, body: SafeHookContinuationBody, outcome: Dictionary, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	var character := context.state.party.character_by_id(body.actor_id)
	var item := context.content.items.item_by_id(body.item_id)
	if character == null or item == null:
		return SessionCoordinatorResult.failed(&"invalid_session_continuation", "The item-use hook owner is unavailable.", events)
	var instance := context.item_instance(character, body.instance_id)
	var cancelled := _flag(outcome, "cancel", false)
	var consume_charge := _flag(outcome, "consumeCharge", not cancelled)
	var skip_default := _flag(outcome, "skipDefaultEffect", false)
	events.append(DomainEvent.new(&"item_use_hook_completed", {"characterId": character.id, "instanceId": body.instance_id, "itemId": item.id, "actionId": body.action_id, "cancelled": cancelled, "consumeCharge": consume_charge, "skipDefaultEffect": skip_default}))
	if cancelled:
		return SessionCoordinatorResult.completed(events)
	if not skip_default and instance != null and item.special_2 > 1100:
		var default_result := _run_default_item_effect(context, body, character, instance, item, consume_charge, events)
		if default_result != null:
			return default_result
	if consume_charge and instance != null and (item.initial_charges > 0 or instance.charges > 0):
		context.rules.inventory.use_charge(character, instance.id, item)
	var after_instance := context.item_instance(character, body.instance_id)
	var remaining := after_instance.charges if after_instance != null else -1
	events.append(DomainEvent.new(&"item_used", {"characterId": character.id, "instanceId": body.instance_id, "itemId": item.id, "chargesRemaining": remaining, "droppedOnEmpty": after_instance == null, "source": "phase3-item-hook"}))
	if body.in_combat and context.state.combat != null and not context.state.combat.completed and context.state.combat.battle_id == body.source_battle_id:
		return _finish_custom_combat_turn(context, character, false, events)
	return SessionCoordinatorResult.completed(events)


static func _run_default_item_effect(context: SessionContext, body: SafeHookContinuationBody, character: CharacterState, instance: ItemInstance, item: ItemDefinition, consume_charge: bool, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	var saved_instance := ItemInstance.from_data(instance.to_data()) if not consume_charge else null
	if not body.in_combat:
		var spell := context.content.magic.spell_by_classic_id(item.special_2)
		if spell == null:
			return null
		var wf_ctx := context.workflow_context(events)
		var power := absi(item.special_1)
		if power == 8:
			power = context.rng.draw(7, StringName("item.use.power.%s" % instance.id))
		var target_ids := FieldItemWorkflow.field_item_target_ids(wf_ctx, character, spell, body.target_ids, body.target_ids[0] if body.target_ids.size() == 1 else "")
		var committed := FieldItemWorkflow.commit_field_spell_item(wf_ctx, character.id, instance.id, spell.id, power, target_ids)
		if not committed.ok:
			return null
		if not consume_charge and saved_instance != null:
			_restore_item_instance(character, saved_instance)
		events.append_array(committed.events)
		return context.responses().finish_with_age_updates(events, committed.age_updates, &"completed")
	if context.state.combat == null or context.state.combat.completed or context.state.combat.battle_id != body.source_battle_id:
		return null
	var single_target := body.target_ids[0] if body.target_ids.size() == 1 else ""
	var coord := body.target_coordinate if body.has_target_coordinate else CombatFlow.INVALID_COORDINATE
	var combat_res := context.rules.combat_flow.use_spell_item(context.state, context.content, character.id, single_target, instance.id, context.rng, coord, body.rotation, body.target_ids, body.target_coordinates)
	if not combat_res.ok:
		return null
	if not consume_charge and saved_instance != null:
		_restore_item_instance(character, saved_instance)
	return _finish_combat_hook(context, combat_res, events)


static func _restore_item_instance(character: CharacterState, saved: ItemInstance) -> void:
	var items := character.inventory()
	for index: int in range(items.size()):
		if items[index].id == saved.id:
			items[index].charges = saved.charges
			return
	items.append(saved)
	character.set_inventory(items)


static func _finish_combat_hook(context: SessionContext, combat_res: CombatFlowResult, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	if combat_res == null or not combat_res.ok:
		return context.responses().finish_combat_result(combat_res) if combat_res != null else SessionCoordinatorResult.failed(&"invalid_combat_result", "The combat hook returned no result.", events)
	var combined: Array[DomainEvent] = []
	combined.assign(events)
	combined.append_array(combat_res.events)
	combat_res.events = combined
	return context.responses().finish_combat_result(combat_res)


static func _finish_custom_combat_turn(context: SessionContext, caster: CharacterState, is_spell: bool, events: Array[DomainEvent]) -> SessionCoordinatorResult:
	return context.responses().finish_combat_result(CombatHookedActionTurn.finish(context.state, context.content, context.rules.combat_flow, context.rng, caster, is_spell, events))


static func _spell_body(context: SessionContext, caster: CharacterState, spell: SpellDefinition, action_id: String, power: int, in_combat: bool, target_ids: Array[String], coordinate: Vector2i, rotation: int, target_coordinates: Array[Vector2i], spell_cost: int) -> SafeHookContinuationBody:
	var body := SafeHookContinuationBody.new()
	body.hook_kind = &"spell-cast"
	body.action_id = action_id
	body.actor_id = caster.id
	body.spell_id = spell.id
	body.power = power
	body.in_combat = in_combat
	body.target_ids = target_ids.duplicate()
	body.has_target_coordinate = coordinate != CombatFlow.INVALID_COORDINATE
	body.target_coordinate = coordinate
	body.rotation = rotation
	body.target_coordinates = target_coordinates.duplicate()
	body.spell_points_spent = spell_cost
	body.source_battle_id = context.state.combat.battle_id if in_combat and context.state.combat != null else ""
	return body


static func _item_body(context: SessionContext, character: CharacterState, instance: ItemInstance, item: ItemDefinition, action_id: String, in_combat: bool, target_ids: Array[String], coordinate: Vector2i, rotation: int, target_coordinates: Array[Vector2i]) -> SafeHookContinuationBody:
	var body := SafeHookContinuationBody.new()
	body.hook_kind = &"item-use"
	body.action_id = action_id
	body.actor_id = character.id
	body.instance_id = instance.id
	body.item_id = item.id
	body.in_combat = in_combat
	body.target_ids = target_ids.duplicate()
	body.has_target_coordinate = coordinate != CombatFlow.INVALID_COORDINATE
	body.target_coordinate = coordinate
	body.rotation = rotation
	body.target_coordinates = target_coordinates.duplicate()
	body.source_battle_id = context.state.combat.battle_id if in_combat and context.state.combat != null else ""
	return body


static func _bind_target_coordinate(context: SessionContext, hook_fields: Dictionary, actor_id: String, coordinate: Vector2i, in_combat: bool) -> void:
	var cell := CombatHookTargetCoordinate.resolve(context.state, context.content, context.rules, actor_id, coordinate) if in_combat else coordinate
	if cell != CombatFlow.INVALID_COORDINATE:
		hook_fields["targetCoord"] = {"x": cell.x, "y": cell.y}


static func _target_handles(state: GameState, target_ids: Array[String], default_id: String) -> Array[String]:
	var handles: Array[String] = []
	for id: String in target_ids:
		if id.is_empty():
			continue
		handles.append(_actor_handle(state, id))
	if handles.is_empty() and not default_id.is_empty():
		handles.append(_actor_handle(state, default_id))
	return handles


static func _actor_handle(state: GameState, id: String) -> String:
	if state != null and state.party.character_by_id(id) != null:
		return "char:" + id
	return "mon:" + id


static func _capture_checkpoint(context: SessionContext) -> Dictionary:
	return {
		"state": context.state.to_data(),
		"rng": context.rng.checkpoint(),
		"vm": context.scenario_vm.snapshot(),
		"action": context.scenario_action_state.to_data(),
		"native": context.classic_execution.to_data(),
	}


static func _rollback(context: SessionContext, checkpoint: Dictionary) -> bool:
	var restored_action := ScenarioActionState.from_data(checkpoint["action"])
	var restored_native := ClassicExecutionState.from_data(checkpoint["native"])
	var state_data: Dictionary = checkpoint["state"]
	var rng_data: Dictionary = checkpoint["rng"]
	var vm_snap: ScenarioVmSnapshot = checkpoint["vm"]
	if restored_action == null or restored_native == null or not context.state.restore_from_data(state_data) or not context.rng.rollback(rng_data) or not context.scenario_vm.restore(vm_snap):
		return false
	context.scenario_action_state = restored_action
	context.classic_execution = restored_native
	context.rebuild_runtime_api()
	context.session_continuation.clear()
	return true


static func _str(dict: Dictionary, key: String, fallback: String = "") -> String:
	var val: Variant = dict.get(key, fallback)
	return val if val is String else fallback


static func _flag(dict: Dictionary, key: String, fallback: bool = false) -> bool:
	var val: Variant = dict.get(key, fallback)
	return val if val is bool else fallback
