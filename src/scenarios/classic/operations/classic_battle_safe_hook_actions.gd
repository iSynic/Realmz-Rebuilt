## Runs spell onCast and item onUse Safe hooks for actions answered inside a scenario-owned battle.

class_name ClassicBattleSafeHookActions
extends RefCounted

## The scenario VM is suspended on the battle's own interaction here, so a hook cannot start as a
## VM action. It runs on the synchronous rule-hook path instead. A hook that fails rejects the
## action and restores the battle to its state before the response. A hook that asks the player
## something restores the battle the same way and leaves the request in `question`; the caller
## shows it and runs the action again with every answer gathered so far, so the script replays
## from identical state and random numbers until it runs to its end.

const HOOK_UNAVAILABLE := &"safe_hook_unavailable_in_battle"

var _content: RealmzContent
var _game_state: GameState
var _rng: RealmzRng
var _rules: RealmzRules
var _answers: Array[InteractionResponse] = []
var _question_request_id: String = ""

## Set by the last cast_spell or use_item call: the request its script stopped on, or the
## refusal of the newest answer.
var question: InteractionRequest
var answer_rejection: ScenarioRuntimeOperationResult


func _init(content: RealmzContent, game_state: GameState, rng: RealmzRng, rules: RealmzRules) -> void:
	_content = content
	_game_state = game_state
	_rng = rng
	_rules = rules


## Supplies the answers the next cast_spell or use_item call replays, and the request ID its
## next question carries.
func replay(answers: Array[InteractionResponse], question_request_id: String) -> void:
	_answers = answers
	_question_request_id = question_request_id
	question = null
	answer_rejection = null


## The waiting result that puts `question` to the player, holding `action` and the answers so far.
func ask(held: ScenarioCombatContinuationBody, action: InteractionResponse.CombatBody, answers: Array[InteractionResponse]) -> ScenarioRuntimeOperationResult:
	var continuation := ScenarioCombatContinuations.hook_question(held.source_kind, held.battle_id, held.caller, action, answers)
	return ScenarioRuntimeOperationResult.waiting(question, continuation)


## Replays the held action with one more answer. Returns the next question or the refusal of
## this answer as an operation result, and otherwise the action's combat result.
func answer(held: ScenarioCombatContinuationBody, response: InteractionResponse, request_id: String) -> Variant:
	if response == null or response.body == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "The script's question needs an answer.")
	var answers: Array[InteractionResponse] = held.hook_answers.duplicate()
	answers.append(InteractionResponse.new("", response.kind, response.body))
	replay(answers, request_id)
	var action := held.hook_action
	var result := cast_spell(action) if action.action == &"cast_spell" else use_item(action)
	if answer_rejection != null:
		return ScenarioRuntimeOperationResult.rejected(answer_rejection.error_code, answer_rejection.error_message)
	if asked(result) and answers.size() < ScenarioCombatContinuationBody.MAX_HOOK_ANSWERS:
		return ask(held, action, answers)
	return result if result != null else _unavailable("action")


## Whether `result` is a hooked action that stopped to ask the player something.
func asked(result: CombatFlowResult) -> bool:
	return result != null and not result.ok and result.error_code == HOOK_UNAVAILABLE and question != null


## Returns null when the spell has no onCast hook, so the caller keeps the Classic path.
func cast_spell(body: InteractionResponse.CombatBody) -> CombatFlowResult:
	var spell := _content.magic.spell_by_id(body.spell_id)
	if spell == null or not _hooked(spell.script_hooks, "onCast"):
		return null
	var checkpoint := _checkpoint()
	if CombatCastResources.pending(_game_state) != null:
		CombatCastResources.release(_game_state)
	var coordinate := body.target_coordinate if body.has_target_coordinate else CombatFlow.INVALID_COORDINATE
	var target_id := body.actor_id if spell.target_type == 5 else body.target_id
	var probe := _rules.combat_flow.magic.selection().probe_character_spell_cast(_game_state, _content, body.actor_id, target_id, spell.id, body.power, coordinate, body.rotation, body.target_ids, body.target_coordinates)
	if not probe.allowed:
		return _restored(checkpoint, probe.denial_result())
	var caster := _game_state.party.character_by_id(body.actor_id)
	var cost := absi(spell.cost * body.power)
	if caster.spell_points < cost:
		return _restored(checkpoint, CombatFlowResult.rejected(&"insufficient_spell_points", "The caster lacks the spell points for this power level."))
	caster.spell_points -= cost
	var action_id := _str(spell.script_hooks, "onCast")
	var fields := {"caster": "char:" + caster.id, "spellId": spell.id, "targets": _target_handles(body, target_id), "powerLevel": body.power, "inCombat": true}
	var events: Array[DomainEvent] = [DomainEvent.new(&"spell_cast_hook_started", {"characterId": caster.id, "spellId": spell.id, "actionId": action_id, "power": body.power, "inCombat": true})]
	var outcome: Variant = _run(action_id, &"spell", "onCast", fields, body, events)
	if outcome == null:
		return _restored(checkpoint, _unavailable("spell"))
	var hook: Dictionary = outcome
	var cancelled := _flag(hook, "cancel", false)
	var refund := _flag(hook, "refundSp", cancelled)
	var skip_default := _flag(hook, "skipDefaultEffect", false)
	if refund:
		caster.spell_points += cost
	events.append(DomainEvent.new(&"spell_cast_hook_completed", {"characterId": caster.id, "spellId": spell.id, "actionId": action_id, "cancelled": cancelled, "refundSp": refund, "skipDefaultEffect": skip_default}))
	if cancelled:
		return CombatFlowResult.from_combat(_game_state.combat, events)
	if skip_default or ClassicSpellDispositionRules.combat_character_disposition(spell) != ClassicSpellDispositionRules.DISPOSITION_EXECUTABLE:
		return CombatHookedActionTurn.finish(_game_state, _content, _rules.combat_flow, _rng, caster, true, events)
	# The Classic cast charges the spell again, so lend it the cost the hook already took.
	var points_after_hook := caster.spell_points
	caster.spell_points = maxi(caster.spell_points, cost)
	var cast := _rules.combat_flow.cast_spell(_game_state, _content, caster.id, body.target_id, spell.id, body.power, _rng, coordinate, body.rotation, body.target_ids, body.target_coordinates)
	if not cast.ok:
		return _restored(checkpoint, cast)
	caster.spell_points = points_after_hook
	return _with_events(events, cast)


## Returns null when the item has no onUse hook, so the caller keeps the Classic path.
func use_item(body: InteractionResponse.CombatBody) -> CombatFlowResult:
	var character := _game_state.party.character_by_id(body.actor_id)
	var instance := CombatFlowMagic.inventory_instance(character, body.item_instance_id)
	var item: ItemDefinition = null if instance == null else _content.items.item_by_id(instance.definition_id)
	if item == null or not _hooked(item.script_hooks, "onUse"):
		return null
	var checkpoint := _checkpoint()
	if CombatCastResources.pending(_game_state) != null:
		CombatCastResources.release(_game_state)
	var coordinate := body.target_coordinate if body.has_target_coordinate else CombatFlow.INVALID_COORDINATE
	var probe := _rules.combat_flow.magic.probe_character_item_spell(_game_state, _content, character.id, body.target_id, instance.id, coordinate, body.rotation, body.target_ids, body.target_coordinates)
	if not probe.allowed:
		return _restored(checkpoint, probe.denial_result())
	var action_id := _str(item.script_hooks, "onUse")
	var fields := {"actor": "char:" + character.id, "itemId": item.id, "targets": _target_handles(body, body.target_id), "inCombat": true}
	var events: Array[DomainEvent] = [DomainEvent.new(&"item_use_hook_started", {"characterId": character.id, "instanceId": instance.id, "itemId": item.id, "actionId": action_id, "inCombat": true})]
	var outcome: Variant = _run(action_id, &"item", "onUse", fields, body, events)
	if outcome == null:
		return _restored(checkpoint, _unavailable("item"))
	var hook: Dictionary = outcome
	var cancelled := _flag(hook, "cancel", false)
	var consume_charge := _flag(hook, "consumeCharge", not cancelled)
	var skip_default := _flag(hook, "skipDefaultEffect", false)
	events.append(DomainEvent.new(&"item_use_hook_completed", {"characterId": character.id, "instanceId": instance.id, "itemId": item.id, "actionId": action_id, "cancelled": cancelled, "consumeCharge": consume_charge, "skipDefaultEffect": skip_default}))
	if cancelled:
		return CombatFlowResult.from_combat(_game_state.combat, events)
	instance = CombatFlowMagic.inventory_instance(character, body.item_instance_id)
	if not skip_default and instance != null and _content.magic.spell_by_classic_id(item.special_2) != null:
		return _use_default_item_spell(body, character, instance, consume_charge, coordinate, checkpoint, events)
	if consume_charge and instance != null and (item.initial_charges > 0 or instance.charges > 0):
		_rules.inventory.use_charge(character, instance.id, item)
	var remaining_instance := CombatFlowMagic.inventory_instance(character, body.item_instance_id)
	events.append(DomainEvent.new(&"item_used", {"characterId": character.id, "instanceId": body.item_instance_id, "itemId": item.id, "chargesRemaining": remaining_instance.charges if remaining_instance != null else -1, "droppedOnEmpty": remaining_instance == null, "source": "phase3-item-hook"}))
	return CombatHookedActionTurn.finish(_game_state, _content, _rules.combat_flow, _rng, character, false, events)


func _use_default_item_spell(body: InteractionResponse.CombatBody, character: CharacterState, instance: ItemInstance, consume_charge: bool, coordinate: Vector2i, checkpoint: Dictionary, events: Array[DomainEvent]) -> CombatFlowResult:
	var charges_before := instance.charges
	var used := _rules.combat_flow.use_spell_item(_game_state, _content, character.id, body.target_id, instance.id, _rng, coordinate, body.rotation, body.target_ids, body.target_coordinates)
	if not used.ok:
		return _restored(checkpoint, used)
	var kept := CombatFlowMagic.inventory_instance(character, instance.id)
	if not consume_charge and kept != null:
		kept.charges = charges_before
	return _with_events(events, used)


## Returns the hook's outcome dictionary, or null when it could not run to completion.
func _run(action_id: String, calling_context: StringName, hook_name: String, fields: Dictionary, body: InteractionResponse.CombatBody, events: Array[DomainEvent]) -> Variant:
	var chosen := body.target_coordinate if body.has_target_coordinate else CombatFlow.INVALID_COORDINATE
	var hook_cell := CombatHookTargetCoordinate.resolve(_game_state, _content, _rules, body.actor_id, chosen)
	if hook_cell != CombatFlow.INVALID_COORDINATE:
		fields["targetCoord"] = {"x": hook_cell.x, "y": hook_cell.y}
	var run := _rules.hooks.run_interactive_action_hook(_game_state, _content, action_id, calling_context, hook_name, fields, _answers, _question_request_id, events)
	_answers = []
	_question_request_id = ""
	question = run.get("question")
	answer_rejection = run.get("rejection")
	if run.get("ok", false) != true:
		return null
	return run.get("outcome", {})


func _target_handles(body: InteractionResponse.CombatBody, fallback_id: String) -> Array[String]:
	var ids: Array[String] = body.target_ids.duplicate()
	if ids.is_empty() and not fallback_id.is_empty():
		ids.append(fallback_id)
	var handles: Array[String] = []
	for id: String in ids:
		if not id.is_empty():
			handles.append(("char:" if _game_state.party.character_by_id(id) != null else "mon:") + id)
	return handles


func _hooked(hooks: Dictionary, key: String) -> bool:
	return _content.has_rule_hooks_capability and _content.scenario != null and _content.scenario.action_by_id(_str(hooks, key)) != null


func _checkpoint() -> Dictionary:
	return {"state": _game_state.to_data(), "rng": _rng.checkpoint(), "script": _rules.hooks.script_state_checkpoint()}


func _restored(checkpoint: Dictionary, result: CombatFlowResult) -> CombatFlowResult:
	var state_data: Dictionary = checkpoint["state"]
	var rng_data: Dictionary = checkpoint["rng"]
	var script_data: Dictionary = checkpoint["script"]
	if not _game_state.restore_from_data(state_data) or not _rng.rollback(rng_data) or not _rules.hooks.restore_script_state(script_data):
		return CombatFlowResult.failed(&"safe_hook_rollback_failed", "The battle could not be restored after a rejected hooked action.")
	return result


static func _unavailable(owner: String) -> CombatFlowResult:
	return CombatFlowResult.rejected(HOOK_UNAVAILABLE, "This %s's scenario script could not finish inside this battle." % owner)


static func _with_events(events: Array[DomainEvent], result: CombatFlowResult) -> CombatFlowResult:
	var combined: Array[DomainEvent] = []
	combined.assign(events)
	combined.append_array(result.events)
	result.events = combined
	return result


static func _str(dict: Dictionary, key: String, fallback: String = "") -> String:
	var val: Variant = dict.get(key, fallback)
	return val if val is String else fallback


static func _flag(dict: Dictionary, key: String, fallback: bool) -> bool:
	var val: Variant = dict.get(key, fallback)
	return val if val is bool else fallback
