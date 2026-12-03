## Dispatches synchronous Phase 3 rule hooks in deterministic listener order with bounded depth and instructions.

class_name ScenarioRuleHookDispatcher
extends RuleHookPort

const MAX_HOOK_DEPTH: int = 4
const MAX_SYNC_HOOK_INSTRUCTIONS: int = 1_024
const MAX_CALL_STACK: int = 32

var _runtime_ref: WeakRef
## The session's scenario script variables, shared with the runtime, so a hook can be undone.
var _action_state: ScenarioActionState
var _vm_ref: WeakRef
var _active: bool = false
var _fallback_depth: int = 0
## One interactive action hook at a time replays the player's answers through its yielding operations.
var _replaying: bool = false
var _answers: Array[InteractionResponse] = []
var _answer_index: int = 0
var _replay_depth: int = 0
var _question_request_id: String = ""
var _question: InteractionRequest
var _answer_rejection: ScenarioRuntimeOperationResult


func _init(content: RealmzContent, runtime_api: RealmzRuntimeApi, action_state: ScenarioActionState, vm: ScenarioVm = null) -> void:
	_active = content != null and content.has_rule_hooks_capability and runtime_api != null
	_runtime_ref = weakref(runtime_api) if runtime_api != null else null
	_action_state = action_state
	_vm_ref = weakref(vm) if vm != null else null


func is_active() -> bool:
	return _active and _runtime_ref != null and _runtime_ref.get_ref() != null


func on_battle_start(state: GameState, content: RealmzContent, _rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if not is_active() or state == null or state.combat == null or content == null:
		return
	var battle_id := state.combat.battle_id
	for handle: String in _battle_actor_handles(state):
		_run_actor_listeners(state, content, handle, "onBattleStart", &"rule-modifier", {"actor": handle, "battleId": battle_id}, events)


func on_battle_end(state: GameState, content: RealmzContent, outcome: StringName, _rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if not is_active() or state == null or state.combat == null or content == null:
		return
	var battle_id := state.combat.battle_id
	var outcome_text := "retreat" if outcome == &"retreated" else String(outcome)
	for handle: String in _battle_actor_handles(state):
		_run_actor_listeners(state, content, handle, "onBattleEnd", &"rule-modifier", {"actor": handle, "battleId": battle_id, "outcome": outcome_text}, events)


func on_turn_start(state: GameState, content: RealmzContent, actor_kind: StringName, actor_id: String, round_number: int, _rng: RealmzRng, events: Array[DomainEvent]) -> Dictionary:
	var result := {"skipTurn": false}
	if not is_active() or state == null or content == null or actor_id.is_empty():
		return result
	var handle := _actor_handle(actor_kind, actor_id)
	var listeners := _actor_listeners(state, content, handle, "onTurnStart")
	for listener: Dictionary in listeners:
		if not _actor_is_alive(state, handle):
			result["skipTurn"] = true
			break
		var fields := {"actor": handle, "round": round_number}
		_attach_effect_field(fields, listener)
		var outcome: Variant = _invoke_sync(content, _str(listener, "actionId"), &"rule-modifier", "onTurnStart", fields, events)
		if outcome is Dictionary:
			var outcome_dict: Dictionary = outcome
			if _flag(outcome_dict, "skipTurn", false):
				result["skipTurn"] = true
	if not _actor_is_alive(state, handle):
		result["skipTurn"] = true
	return result


func on_turn_end(state: GameState, content: RealmzContent, actor_kind: StringName, actor_id: String, round_number: int, _rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if not is_active() or state == null or content == null or actor_id.is_empty():
		return
	var handle := _actor_handle(actor_kind, actor_id)
	_run_actor_listeners(state, content, handle, "onTurnEnd", &"rule-modifier", {"actor": handle, "round": round_number}, events)


func on_before_attack(state: GameState, content: RealmzContent, attacker_handle: String, target_handle: String, weapon_id: String, is_missile: bool, to_hit_bonus: int, _rng: RealmzRng, events: Array[DomainEvent]) -> Dictionary:
	var total_delta := 0
	var current_bonus := to_hit_bonus
	if not is_active() or state == null or content == null:
		return {"toHitDelta": 0, "cancel": false}
	var listeners := _two_actor_listeners(state, content, attacker_handle, target_handle, "onBeforeAttack")
	for listener: Dictionary in listeners:
		var fields := {"attacker": attacker_handle, "target": target_handle, "weaponId": weapon_id, "isMissile": is_missile, "toHitBonus": current_bonus}
		_attach_effect_field(fields, listener)
		var outcome: Variant = _invoke_sync(content, _str(listener, "actionId"), &"rule-modifier", "onBeforeAttack", fields, events)
		if outcome is Dictionary:
			var outcome_dict: Dictionary = outcome
			var delta_val: Variant = outcome_dict.get("toHitDelta", 0)
			if delta_val is int:
				var delta_int: int = delta_val
				total_delta += delta_int
				current_bonus += delta_int
			if _flag(outcome_dict, "cancel", false):
				return {"toHitDelta": total_delta, "cancel": true}
	return {"toHitDelta": total_delta, "cancel": false}


func on_before_damage(state: GameState, content: RealmzContent, source_handle: String, target_handle: String, amount: int, damage_type: StringName, is_spell: bool, _rng: RealmzRng, events: Array[DomainEvent]) -> int:
	if not is_active() or state == null or content == null or amount <= 0:
		return amount
	var current := amount
	var listeners := _two_actor_listeners(state, content, source_handle, target_handle, "onBeforeDamage")
	for listener: Dictionary in listeners:
		var fields := {"source": source_handle, "target": target_handle, "amount": current, "damageType": String(damage_type), "isSpell": is_spell}
		_attach_effect_field(fields, listener)
		var outcome: Variant = _invoke_sync(content, _str(listener, "actionId"), &"rule-modifier", "onBeforeDamage", fields, events)
		if outcome is Dictionary:
			var outcome_dict: Dictionary = outcome
			current = _apply_damage_modifier(current, outcome_dict)
	return current


func on_after_damage(state: GameState, content: RealmzContent, source_handle: String, target_handle: String, amount_applied: int, damage_type: StringName, downed: bool, _rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if not is_active() or state == null or content == null:
		return
	var base_fields := {"source": source_handle, "target": target_handle, "amountApplied": amount_applied, "damageType": String(damage_type), "downed": downed}
	var listeners := _two_actor_listeners(state, content, source_handle, target_handle, "onAfterDamage")
	for listener: Dictionary in listeners:
		var fields := base_fields.duplicate()
		_attach_effect_field(fields, listener)
		_invoke_sync(content, _str(listener, "actionId"), &"rule-modifier", "onAfterDamage", fields, events)
	if downed and not target_handle.is_empty():
		var downed_listeners := _actor_listeners(state, content, target_handle, "onActorDowned")
		for listener: Dictionary in downed_listeners:
			var fields := base_fields.duplicate()
			fields["actor"] = target_handle
			_attach_effect_field(fields, listener)
			_invoke_sync(content, _str(listener, "actionId"), &"rule-modifier", "onActorDowned", fields, events)


func on_spell_validate(state: GameState, content: RealmzContent, caster_handle: String, spell: SpellDefinition, targets: Array[String], power_level: int, in_combat: bool, _rng: RealmzRng, events: Array[DomainEvent]) -> Dictionary:
	if not is_active() or state == null or content == null or spell == null or not spell.script_hooks.has("onValidate"):
		return {"allow": true, "reason": ""}
	var action_id := _str(spell.script_hooks, "onValidate")
	var fields := {"caster": caster_handle, "spellId": spell.id, "targets": targets.duplicate(), "powerLevel": power_level, "inCombat": in_combat}
	var outcome: Variant = _invoke_sync(content, action_id, &"spell", "onValidate", fields, events)
	if outcome is Dictionary:
		var outcome_dict: Dictionary = outcome
		return {"allow": _flag(outcome_dict, "allow", true), "reason": _str(outcome_dict, "reason")}
	return {"allow": true, "reason": ""}


func run_action_hook(state: GameState, content: RealmzContent, action_id: String, calling_context: StringName, hook_name: String, fields: Dictionary, events: Array[DomainEvent]) -> Dictionary:
	if not is_active() or state == null or content == null or content.scenario == null or content.scenario.action_by_id(action_id) == null:
		return {"ok": false, "outcome": {}}
	var first_new := events.size()
	var outcome: Variant = _invoke_sync(content, action_id, calling_context, hook_name, fields, events)
	for index: int in range(first_new, events.size()):
		if events[index].kind in [&"hook_execution_failed", &"hook_depth_capped"]:
			return {"ok": false, "outcome": {}}
	var outcome_dict: Dictionary = outcome if outcome is Dictionary else {}
	return {"ok": true, "outcome": outcome_dict}


func run_interactive_action_hook(state: GameState, content: RealmzContent, action_id: String, calling_context: StringName, hook_name: String, fields: Dictionary, answers: Array[InteractionResponse], question_request_id: String, events: Array[DomainEvent]) -> Dictionary:
	if _replaying:
		return {"ok": false, "outcome": {}, "question": null, "rejection": null}
	_replaying = true
	_answers = answers
	_answer_index = 0
	_replay_depth = _current_depth() + 1
	_question_request_id = question_request_id
	_question = null
	_answer_rejection = null
	var run := run_action_hook(state, content, action_id, calling_context, hook_name, fields, events)
	run["question"] = _question
	run["rejection"] = _answer_rejection
	_replaying = false
	_answers = []
	_question = null
	_answer_rejection = null
	return run


func script_state_checkpoint() -> Dictionary:
	return _action_state.to_data() if _action_state != null else {}


func restore_script_state(checkpoint: Dictionary) -> bool:
	return _action_state == null or _action_state.restore_from_data(checkpoint)


## Feeds stored answers to an operation that waits on the player. It stops at the first question
## with no answer left, recording it, or at a refused answer.
func _answer_waiting_operation(runtime: RealmzRuntimeApi, waiting: ScenarioRuntimeOperationResult, hook_name: String, events: Array[DomainEvent]) -> ScenarioRuntimeOperationResult:
	var op := waiting
	while op.state == ScenarioRuntimeOperationResult.State.WAITING:
		if _answer_index >= _answers.size():
			_question = op.interaction
			return op
		var stored := _answers[_answer_index]
		var newest := _answer_index == _answers.size() - 1
		_answer_index += 1
		events.append_array(op.events)
		var resumed := runtime.resume_safe(op.continuation, InteractionResponse.new(op.interaction.request_id, stored.kind, stored.body), _operation_request_id(hook_name))
		if resumed.is_rejection and newest:
			_answer_rejection = resumed
		op = resumed
	return op


func _operation_request_id(hook_name: String) -> String:
	return _question_request_id if _replaying and _answer_index >= _answers.size() and not _question_request_id.is_empty() else "sync-hook:%s" % hook_name


func on_equip_change(state: GameState, content: RealmzContent, hook_key: String, actor_handle: String, item: ItemDefinition, slot: StringName, _rng: RealmzRng, events: Array[DomainEvent]) -> Dictionary:
	if not is_active() or state == null or content == null or item == null or not item.script_hooks.has(hook_key):
		return {"cancel": false, "reason": ""}
	var action_id := _str(item.script_hooks, hook_key)
	var fields := {"actor": actor_handle, "itemId": item.id, "slot": String(slot)}
	var outcome: Variant = _invoke_sync(content, action_id, &"item", hook_key, fields, events)
	if outcome is Dictionary:
		var outcome_dict: Dictionary = outcome
		return {"cancel": _flag(outcome_dict, "cancel", false), "reason": _str(outcome_dict, "reason")}
	return {"cancel": false, "reason": ""}


func choose_ai_action(state: GameState, content: RealmzContent, monster: MonsterState, definition: MonsterDefinition, round_number: int, visible_enemies: Array[String], visible_allies: Array[String], hp_pct: int, _rng: RealmzRng, events: Array[DomainEvent]) -> Dictionary:
	if not is_active() or state == null or content == null or monster == null or definition == null or not definition.script_hooks.has("chooseAiAction"):
		return {"kind": "fallback"}
	var action_id := _str(definition.script_hooks, "chooseAiAction")
	var fields := {"actor": "mon:" + monster.id, "round": round_number, "visibleEnemies": visible_enemies.duplicate(), "visibleAllies": visible_allies.duplicate(), "hpPct": hp_pct}
	var outcome: Variant = _invoke_sync(content, action_id, &"monster-ai", "chooseAiAction", fields, events)
	if outcome is Dictionary:
		var outcome_dict: Dictionary = outcome
		if outcome_dict.get("kind") is String:
			return outcome_dict
	return {"kind": "fallback"}


func on_effect_lifecycle(state: GameState, content: RealmzContent, hook_key: String, actor_handle: String, effect: ActiveStatusEffect, definition: StatusEffectDefinition, _rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if not is_active() or state == null or content == null or effect == null or definition == null or not definition.hooks.has(hook_key):
		return
	var action_id := _str(definition.hooks, hook_key)
	var fields := {"actor": actor_handle, "effect": effect.instance_id, "effectId": definition.id, "stacks": effect.stacks, "intensity": effect.intensity, "remainingDuration": effect.remaining_duration}
	_invoke_sync(content, action_id, &"rule-modifier", hook_key, fields, events)


func _run_actor_listeners(state: GameState, content: RealmzContent, handle: String, hook_key: String, calling_context: StringName, base_fields: Dictionary, events: Array[DomainEvent]) -> void:
	for listener: Dictionary in _actor_listeners(state, content, handle, hook_key):
		var fields := base_fields.duplicate()
		_attach_effect_field(fields, listener)
		_invoke_sync(content, _str(listener, "actionId"), calling_context, hook_key, fields, events)


func _two_actor_listeners(state: GameState, content: RealmzContent, source_handle: String, target_handle: String, hook_key: String) -> Array[Dictionary]:
	var listeners: Array[Dictionary] = []
	if not source_handle.is_empty():
		listeners.append_array(_actor_listeners(state, content, source_handle, hook_key))
	if not target_handle.is_empty() and target_handle != source_handle:
		listeners.append_array(_actor_listeners(state, content, target_handle, hook_key))
	return listeners


## Every listener records the actor that carries it, so a hook that hears both sides of an attack
## can tell through `ctx.owner` whether its own actor struck or was struck.
func _actor_listeners(state: GameState, content: RealmzContent, handle: String, hook_key: String) -> Array[Dictionary]:
	var listeners := _collect_actor_listeners(state, content, handle, hook_key)
	for listener: Dictionary in listeners:
		listener["owner"] = handle
	return listeners


func _collect_actor_listeners(state: GameState, content: RealmzContent, handle: String, hook_key: String) -> Array[Dictionary]:
	var listeners: Array[Dictionary] = []
	if handle.begins_with("mon:"):
		var monster := _find_monster(state, handle.trim_prefix("mon:"))
		if monster == null:
			return listeners
		var monster_def := content.combat.monster_by_id(monster.definition_id)
		if monster_def != null and monster_def.script_hooks.has(hook_key):
			listeners.append({"actionId": _str(monster_def.script_hooks, hook_key), "effect": null})
		_append_effect_listeners(listeners, monster.active_effects, content.status_effects, hook_key)
		return listeners
	if handle.begins_with("character:") or handle.begins_with("char:"):
		var char_id := handle.trim_prefix("character:") if handle.begins_with("character:") else handle.trim_prefix("char:")
		var character := state.party.character_by_id(char_id)
		if character == null:
			return listeners
		if not ActorEffectiveState.is_character_equipment_suppressed(character, content.status_effects):
			_append_item_listeners(listeners, character, content, hook_key)
		_append_effect_listeners(listeners, character.active_effects, content.status_effects, hook_key)
	return listeners


func _append_item_listeners(listeners: Array[Dictionary], character: CharacterState, content: RealmzContent, hook_key: String) -> void:
	var by_id: Dictionary = {}
	for instance: ItemInstance in character.inventory():
		if instance.equipped:
			by_id[instance.id] = instance
	for instance_id: String in character.equipment_order.resolved(character.inventory()):
		if not by_id.has(instance_id):
			continue
		var instance: ItemInstance = by_id[instance_id]
		var item := content.items.item_by_id(instance.definition_id)
		if item != null and item.script_hooks.has(hook_key):
			listeners.append({"actionId": _str(item.script_hooks, hook_key), "effect": null})


func _append_effect_listeners(listeners: Array[Dictionary], effects: Array[ActiveStatusEffect], definitions: Dictionary, hook_key: String) -> void:
	var ordered: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect != null:
			ordered.append(effect)
	if ordered.size() > 1:
		ordered.sort_custom(func(left: ActiveStatusEffect, right: ActiveStatusEffect) -> bool:
			if left.applied_order != right.applied_order:
				return left.applied_order < right.applied_order
			return left.instance_id < right.instance_id
		)
	for effect: ActiveStatusEffect in ordered:
		var definition: StatusEffectDefinition = effect.definition
		if definition == null:
			var candidate: Variant = definitions.get(effect.definition_id)
			if candidate is StatusEffectDefinition:
				definition = candidate
		if definition != null and definition.hooks.has(hook_key):
			listeners.append({"actionId": _str(definition.hooks, hook_key), "effect": effect})


func _invoke_sync(content: RealmzContent, action_id: String, calling_context: StringName, hook_name: String, hook_fields: Dictionary, events: Array[DomainEvent]) -> Variant:
	var runtime_val: Variant = _runtime_ref.get_ref() if _runtime_ref != null else null
	if not (runtime_val is RealmzRuntimeApi) or content == null or content.scenario == null:
		return null
	var runtime: RealmzRuntimeApi = runtime_val
	var depth := _current_depth()
	if depth >= MAX_HOOK_DEPTH:
		events.append(DomainEvent.new(&"hook_depth_capped", {"hook": hook_name, "actionId": action_id, "depth": depth, "maxDepth": MAX_HOOK_DEPTH}))
		return null
	_set_depth(depth + 1)
	var outcome: Variant = _execute_sync_stack(content.scenario, runtime, action_id, calling_context, hook_name, hook_fields, events)
	_set_depth(depth)
	return outcome


func _execute_sync_stack(scenario: ScenarioDefinition, runtime: RealmzRuntimeApi, action_id: String, calling_context: StringName, hook_name: String, hook_fields: Dictionary, events: Array[DomainEvent]) -> Variant:
	var root := _build_record(scenario, action_id, calling_context, hook_fields, "")
	if root == null:
		events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": action_id, "reason": "invalid-hook-entry"}))
		return null
	var stack: Array[ScenarioSafeExecutionRecord] = [root]
	var remaining := MAX_SYNC_HOOK_INSTRUCTIONS
	var final_value: Variant = null
	while not stack.is_empty():
		if remaining <= 0:
			events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": action_id, "reason": "instruction-limit"}))
			return null
		remaining -= 1
		var top: ScenarioSafeExecutionRecord = stack.back()
		var action := scenario.action_by_id(top.scope.definition_id)
		if top.cursor >= action.program.instruction_count():
			if action.return_type != &"void":
				events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": action.id, "reason": "missing-return"}))
				return null
			final_value = _pop_frame(stack, null)
			continue
		var step_outcome := _step_sync_instruction(scenario, runtime, stack, top, action, hook_name, events)
		if step_outcome["failed"]:
			return null
		if step_outcome["returned"]:
			final_value = step_outcome["value"]
	return final_value


func _step_sync_instruction(scenario: ScenarioDefinition, runtime: RealmzRuntimeApi, stack: Array[ScenarioSafeExecutionRecord], top: ScenarioSafeExecutionRecord, action: ScenarioActionDefinition, hook_name: String, events: Array[DomainEvent]) -> Dictionary:
	var instruction := action.program.instruction_at(top.cursor)
	match instruction.kind:
		SafeInstructionDefinition.Kind.OPERATION:
			var arguments := SafeExpressionEvaluator.evaluate_instruction_arguments(instruction, top.scope, runtime)
			if not arguments["ok"]:
				events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": action.id, "reason": _str(arguments, "error", "expression-failed")}))
				return {"failed": true, "returned": false, "value": null}
			top.cursor += 1
			var op := runtime.execute_safe(instruction.capability, ScenarioVmActionRules.argument_values(arguments), _operation_request_id(hook_name))
			if _replaying and _current_depth() == _replay_depth:
				op = _answer_waiting_operation(runtime, op, hook_name, events)
			events.append_array(op.events)
			if op.state != ScenarioRuntimeOperationResult.State.COMPLETED:
				events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": action.id, "reason": String(op.error_code) if not op.error_code.is_empty() else "forbidden-sync-yield"}))
				return {"failed": true, "returned": false, "value": null}
			if not instruction.result_target.is_empty():
				top.scope.set_local(instruction.result_target, op.value)
			return {"failed": false, "returned": false, "value": null}
		SafeInstructionDefinition.Kind.CALL_ACTION:
			var arguments := SafeExpressionEvaluator.evaluate_instruction_arguments(instruction, top.scope, runtime)
			if not arguments["ok"] or stack.size() >= MAX_CALL_STACK:
				events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": action.id, "reason": "call-failed"}))
				return {"failed": true, "returned": false, "value": null}
			top.cursor += 1
			var child := _build_record(scenario, instruction.action_id, top.scope.context.calling_context, ScenarioVmActionRules.argument_values(arguments), instruction.result_target)
			if child == null:
				events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": instruction.action_id, "reason": "invalid-callee"}))
				return {"failed": true, "returned": false, "value": null}
			stack.append(child)
			return {"failed": false, "returned": false, "value": null}
		SafeInstructionDefinition.Kind.RETURN:
			var evaluated := {"ok": true, "value": null} if instruction.value == null else SafeExpressionEvaluator.evaluate(instruction.value, top.scope, runtime)
			if not evaluated["ok"] or not SafeExpressionEvaluator.value_matches_type(evaluated["value"], action.return_type):
				events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": action.id, "reason": "invalid-return"}))
				return {"failed": true, "returned": false, "value": null}
			return {"failed": false, "returned": true, "value": _pop_frame(stack, evaluated["value"])}
		SafeInstructionDefinition.Kind.HALT:
			stack.clear()
			return {"failed": false, "returned": true, "value": instruction.outcome}
	var stepped := ScenarioSafeExecutionRules.step(top, instruction, runtime)
	if stepped.state == ScenarioVmResult.State.FAILED:
		events.append(DomainEvent.new(&"hook_execution_failed", {"hook": hook_name, "actionId": action.id, "reason": String(stepped.error_code)}))
		return {"failed": true, "returned": false, "value": null}
	return {"failed": false, "returned": false, "value": null}


static func _build_record(scenario: ScenarioDefinition, action_id: String, calling_context: StringName, fields: Dictionary, return_target: String) -> ScenarioSafeExecutionRecord:
	var action := scenario.action_by_id(action_id)
	if action == null:
		return null
	var arguments: Dictionary = {}
	for parameter: ScenarioActionParameter in action.parameters():
		if fields.has(parameter.name):
			arguments[parameter.name] = fields[parameter.name]
	var validation := ScenarioSafeExecutionRules.validate_call(scenario, action_id, arguments, calling_context, false)
	if validation.state == ScenarioVmResult.State.FAILED:
		return null
	var record := ScenarioSafeExecutionRecord.new()
	record.scope = ScenarioExpressionScope.new(action_id)
	record.scope.parameters = arguments.duplicate(true)
	record.scope.hook_fields = fields.duplicate(true)
	record.scope.context = ScenarioExecutionContext.empty()
	record.scope.context.calling_context = calling_context
	record.return_target = return_target
	return record


static func _pop_frame(stack: Array[ScenarioSafeExecutionRecord], value: Variant) -> Variant:
	var completed: ScenarioSafeExecutionRecord = stack.pop_back()
	if not stack.is_empty() and not completed.return_target.is_empty():
		var parent: ScenarioSafeExecutionRecord = stack.back()
		parent.scope.set_local(completed.return_target, value)
	return value


static func _apply_damage_modifier(current: int, outcome: Dictionary) -> int:
	var adjusted := current
	var set_val: Variant = outcome.get("setAmount")
	if set_val is int:
		var set_int: int = set_val
		adjusted = set_int
	var delta_val: Variant = outcome.get("amountDelta")
	if delta_val is int:
		var delta_int: int = delta_val
		adjusted += delta_int
	var mult_val: Variant = outcome.get("amountMultiplierPct")
	if mult_val is int:
		var mult_int: int = mult_val
		adjusted = (adjusted * mult_int) / 100
	return maxi(0, adjusted)


static func _str(dict: Dictionary, key: String, fallback: String = "") -> String:
	var val: Variant = dict.get(key, fallback)
	return val if val is String else fallback


static func _flag(dict: Dictionary, key: String, fallback: bool = false) -> bool:
	var val: Variant = dict.get(key, fallback)
	return val if val is bool else fallback


static func _attach_effect_field(fields: Dictionary, listener: Dictionary) -> void:
	var owner := _str(listener, "owner")
	if not owner.is_empty():
		fields["owner"] = owner
	var effect_val: Variant = listener.get("effect")
	if effect_val is ActiveStatusEffect:
		var effect: ActiveStatusEffect = effect_val
		fields["effect"] = effect.instance_id


static func _battle_actor_handles(state: GameState) -> Array[String]:
	var handles: Array[String] = []
	for character: CharacterState in state.party.characters():
		if character.current_health > 0:
			handles.append("char:" + character.id)
	if state.combat != null:
		for monster: MonsterState in state.combat.roster.monsters():
			if monster.current_health > 0:
				handles.append("mon:" + monster.id)
	return handles


static func _actor_handle(actor_kind: StringName, actor_id: String) -> String:
	return ("char:" if actor_kind == &"character" else "mon:") + actor_id


static func _find_monster(state: GameState, monster_id: String) -> MonsterState:
	if state.combat != null:
		var combat_mon := state.combat.roster.monster_by_id(monster_id)
		if combat_mon != null:
			return combat_mon
	for ally: MonsterState in state.party.allies():
		if ally.id == monster_id:
			return ally
	return null


static func _actor_is_alive(state: GameState, handle: String) -> bool:
	if handle.begins_with("character:") or handle.begins_with("char:"):
		var char_id := handle.trim_prefix("character:") if handle.begins_with("character:") else handle.trim_prefix("char:")
		var character := state.party.character_by_id(char_id)
		return character != null and character.current_health > 0
	if handle.begins_with("mon:"):
		var monster := _find_monster(state, handle.trim_prefix("mon:"))
		return monster != null and monster.current_health > 0
	return false


func _current_depth() -> int:
	var vm_val: Variant = _vm_ref.get_ref() if _vm_ref != null else null
	if vm_val is ScenarioVm:
		var vm: ScenarioVm = vm_val
		return vm.execution_state().hook_depth
	return _fallback_depth


func _set_depth(value: int) -> void:
	var vm_val: Variant = _vm_ref.get_ref() if _vm_ref != null else null
	if vm_val is ScenarioVm:
		var vm: ScenarioVm = vm_val
		vm.execution_state().hook_depth = value
	else:
		_fallback_depth = value
