## Implements Stage D Safe Scenario Action capabilities for persistent companions and companion pickers.

class_name ScenarioCompanionCapabilities
extends RefCounted

const CAPABILITIES: Array[String] = [
	"core.companion.list",
	"core.companion.recruit",
	"core.companion.release",
	"core.companion.summon",
	"core.companion.dismiss",
	"core.companion.is-active",
	"core.companion.hp",
	"core.companion.heal",
	"core.companion.grant-xp",
	"core.companion.transform",
	"core.ui.pick-companion",
]

var _content: RealmzContent
var _game_state: GameState
var _rng: RealmzRng
var _rules: RealmzRules


func _init(content: RealmzContent, game_state: GameState, rng: RealmzRng, rules: RealmzRules) -> void:
	_content = content
	_game_state = game_state
	_rng = rng
	_rules = rules


func handles(capability: String) -> bool:
	return CAPABILITIES.has(capability)


func execute(capability: String, arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	if _content == null or not _content.has_companions_capability:
		return ScenarioRuntimeOperationResult.failed(&"missing_capability", "Companion capability '%s' requires realmz.scenario.companions-v1." % capability)
	match capability:
		"core.companion.list":
			return _list(arguments)
		"core.companion.recruit":
			return _recruit(arguments)
		"core.companion.release":
			return _release(arguments)
		"core.companion.summon":
			return _summon(arguments)
		"core.companion.dismiss":
			return _dismiss(arguments)
		"core.companion.is-active":
			return _is_active(arguments)
		"core.companion.hp":
			return _hp(arguments)
		"core.companion.heal":
			return _heal(arguments)
		"core.companion.grant-xp":
			return _grant_xp(arguments)
		"core.companion.transform":
			return _transform(arguments)
		"core.ui.pick-companion":
			return _pick_companion(arguments, request_id)
	return ScenarioRuntimeOperationResult.failed(&"unknown_action_capability", "Companion capability '%s' is unavailable." % capability)


func resume_pick_companion(continuation: ScenarioRuntimeContinuation, response: InteractionResponse) -> ScenarioRuntimeOperationResult:
	var body := continuation.body as ScenarioCompanionPickContinuationBody
	var choice := response.body as InteractionResponse.ChoiceBody
	if body == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_vm_continuation", "Companion picker continuation is malformed.")
	var option_count := body.companion_ids.size() + (1 if body.allow_cancel else 0)
	if response.kind != &"scenario_choice" or choice == null or choice.index < 0 or choice.index >= option_count:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Companion picker response must identify an available option.")
	if body.allow_cancel and choice.index == body.companion_ids.size():
		return ScenarioRuntimeOperationResult.completed("")
	var selected_id: String = body.companion_ids[choice.index]
	if _game_state.party.companion_by_id(selected_id) == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_companion", "Selected companion '%s' is no longer available." % selected_id)
	return ScenarioRuntimeOperationResult.completed(selected_id)


func _list(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var filter_val: Variant = arguments.get("filter", "all")
	if not filter_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.list filter must be a string.")
	var filter_text: String = filter_val
	var matched: Variant = _filtered_companions(filter_text)
	if matched == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.list filter '%s' is unrecognized." % filter_text)
	var records: Array[CompanionRecord] = matched
	var ids: Array[String] = []
	for record: CompanionRecord in records:
		ids.append(record.companion_id)
	return ScenarioRuntimeOperationResult.completed(ids)


func _recruit(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var monster_val: Variant = arguments.get("monster", arguments.get("monsterId"))
	var nickname_val: Variant = arguments.get("nickname", "")
	var ko_val: Variant = arguments.get("koPolicy", "fainted-in-reserve")
	var control_val: Variant = arguments.get("controlMode", "tactical-ai")
	var tags_val: Variant = arguments.get("bondTags", [])
	if not monster_val is String or not nickname_val is String or not ko_val is String or not control_val is String or not tags_val is Array:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.recruit requires a monster definition ID and valid optional fields.")
	var monster_id: String = monster_val
	var nickname: String = nickname_val
	var ko_policy: String = ko_val
	var control_mode: String = control_val
	var raw_tags: Array = tags_val
	var tags: Array[String] = []
	for entry: Variant in raw_tags:
		if not entry is String:
			return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.recruit bondTags must be strings.")
		var tag: String = entry
		tags.append(tag)
	var events: Array[DomainEvent] = []
	var record := _rules.companions.recruit_companion(_game_state, _content, monster_id, nickname, StringName(ko_policy), StringName(control_mode), tags, _rng, events)
	if record == null:
		return ScenarioRuntimeOperationResult.failed(&"companion_recruit_failed", "Failed to recruit companion '%s'." % monster_id)
	return ScenarioRuntimeOperationResult.completed(record.companion_id, events)


func _release(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var comp_id := _companion_id_arg(arguments)
	if comp_id.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.release requires a companion handle.")
	var events: Array[DomainEvent] = []
	var released := _rules.companions.release_companion(_game_state, comp_id, events)
	return ScenarioRuntimeOperationResult.completed(released, events)


func _summon(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var comp_id := _companion_id_arg(arguments)
	var coord_val: Variant = _coordinate_arg(arguments)
	if comp_id.is_empty() or coord_val == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.summon requires a companion handle and coord.")
	var coord: Vector2i = coord_val
	var events: Array[DomainEvent] = []
	var summoned := _rules.companions.summon_companion(_game_state, _content, comp_id, coord, events)
	return ScenarioRuntimeOperationResult.completed(summoned, events)


func _dismiss(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var comp_id := _companion_id_arg(arguments)
	if comp_id.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.dismiss requires a companion handle.")
	var events: Array[DomainEvent] = []
	var dismissed := _rules.companions.dismiss_companion(_game_state, _content, comp_id, _rng, events)
	return ScenarioRuntimeOperationResult.completed(dismissed, events)


func _is_active(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var comp_id := _companion_id_arg(arguments)
	if comp_id.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.is-active requires a companion handle.")
	var companion := _game_state.party.companion_by_id(comp_id)
	return ScenarioRuntimeOperationResult.completed(companion != null and companion.active_on_battlefield)


func _hp(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var comp_id := _companion_id_arg(arguments)
	if comp_id.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.hp requires a companion handle.")
	if _game_state.party.companion_by_id(comp_id) == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_companion", "Companion '%s' is unavailable." % comp_id)
	return ScenarioRuntimeOperationResult.completed(_rules.companions.companion_hp(_game_state, comp_id))


func _heal(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var comp_id := _companion_id_arg(arguments)
	var amount_val: Variant = arguments.get("amount")
	var revive_val: Variant = arguments.get("revive", false)
	if comp_id.is_empty() or not _is_nonneg_int(amount_val) or not revive_val is bool:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.heal requires companion, non-negative integer amount, and optional revive bool.")
	if _game_state.party.companion_by_id(comp_id) == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_companion", "Companion '%s' is unavailable." % comp_id)
	var revive_flag: bool = revive_val
	var events: Array[DomainEvent] = []
	var restored := _rules.companions.heal_companion(_game_state, comp_id, _to_int(amount_val), revive_flag, events)
	return ScenarioRuntimeOperationResult.completed(restored, events)


func _grant_xp(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var comp_id := _companion_id_arg(arguments)
	var xp_val: Variant = arguments.get("xp")
	if comp_id.is_empty() or not _is_nonneg_int(xp_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.grant-xp requires companion and non-negative integer xp.")
	if _game_state.party.companion_by_id(comp_id) == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_companion", "Companion '%s' is unavailable." % comp_id)
	var events: Array[DomainEvent] = []
	var total := _rules.companions.grant_companion_xp(_game_state, comp_id, _to_int(xp_val), events)
	return ScenarioRuntimeOperationResult.completed(total, events)


func _transform(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var comp_id := _companion_id_arg(arguments)
	var monster_val: Variant = arguments.get("monster", arguments.get("monsterId"))
	var keep_val: Variant = arguments.get("keepDamageRatio", true)
	if comp_id.is_empty() or not monster_val is String or not keep_val is bool:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.companion.transform requires companion, monster ID, and optional keepDamageRatio bool.")
	var target_monster_id: String = monster_val
	var keep_ratio: bool = keep_val
	var events: Array[DomainEvent] = []
	var transformed := _rules.companions.transform_companion(_game_state, _content, comp_id, target_monster_id, keep_ratio, _rng, events)
	return ScenarioRuntimeOperationResult.completed(transformed, events)


func _pick_companion(arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	var prompt_val: Variant = arguments.get("prompt")
	var filter_val: Variant = arguments.get("filter", "all")
	var cancel_val: Variant = arguments.get("allowCancel", false)
	if not prompt_val is String or not filter_val is String or not cancel_val is bool:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.ui.pick-companion requires a string prompt and valid optional filter/allowCancel.")
	var prompt_text: String = prompt_val
	var filter_text: String = filter_val
	var allow_cancel: bool = cancel_val
	var matched: Variant = _filtered_companions(filter_text)
	if matched == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.ui.pick-companion filter '%s' is unrecognized." % filter_text)
	var records: Array[CompanionRecord] = matched
	if records.is_empty():
		return ScenarioRuntimeOperationResult.completed("")
	var companion_ids: Array[String] = []
	var options: Array[Dictionary] = []
	for record: CompanionRecord in records:
		companion_ids.append(record.companion_id)
		options.append({"id": record.companion_id, "label": _choice_label(record)})
	if allow_cancel:
		options.append({"id": "cancel", "label": "Cancel"})
	var request := InteractionRequest.from_payload(request_id, &"scenario_choice", {"prompt": prompt_text, "options": options})
	return ScenarioRuntimeOperationResult.waiting(request, ScenarioInteractionContinuations.safe_companion_pick(companion_ids, allow_cancel))


func _filtered_companions(filter_text: String) -> Variant:
	var is_tag := filter_text.begins_with("tag:") and filter_text.length() > 4
	if not is_tag and filter_text not in ["all", "available", "ready", "active", "fainted"]:
		return null
	var tag := filter_text.trim_prefix("tag:") if is_tag else ""
	var result: Array[CompanionRecord] = []
	for record: CompanionRecord in _game_state.party.reserve_companions:
		if filter_text == "all":
			result.append(record)
		elif (filter_text == "available" or filter_text == "ready") and not record.fainted and not record.active_on_battlefield:
			result.append(record)
		elif filter_text == "active" and record.active_on_battlefield:
			result.append(record)
		elif filter_text == "fainted" and record.fainted:
			result.append(record)
		elif is_tag and record.bond_tags.has(tag):
			result.append(record)
	return result


func _choice_label(record: CompanionRecord) -> String:
	var current_hp := _rules.companions.companion_hp(_game_state, record.companion_id)
	var max_hp := record.monster_state.maximum_health if record.monster_state != null else 0
	if record.fainted:
		return "%s (Fainted)" % record.display_name()
	if record.active_on_battlefield:
		return "%s (Active, HP %d/%d)" % [record.display_name(), current_hp, max_hp]
	return "%s (HP %d/%d)" % [record.display_name(), current_hp, max_hp]


static func _companion_id_arg(arguments: Dictionary) -> String:
	var value: Variant = arguments.get("companion", arguments.get("companionId"))
	if value is String:
		var text: String = value
		return text
	return ""


static func _coordinate_arg(arguments: Dictionary) -> Variant:
	var coord_val: Variant = arguments.get("coord")
	if coord_val is Dictionary:
		var dict: Dictionary = coord_val
		if dict.size() == 2 and _is_int(dict.get("x")) and _is_int(dict.get("y")):
			return Vector2i(_to_int(dict["x"]), _to_int(dict["y"]))
		return null
	if _is_int(arguments.get("x")) and _is_int(arguments.get("y")):
		return Vector2i(_to_int(arguments["x"]), _to_int(arguments["y"]))
	return null


static func _is_int(value: Variant) -> bool:
	if value is int:
		return true
	if value is float:
		var number: float = value
		return is_equal_approx(number, roundf(number))
	return false


static func _is_nonneg_int(value: Variant) -> bool:
	return _is_int(value) and _to_int(value) >= 0


static func _to_int(value: Variant) -> int:
	if value is int:
		var integer_val: int = value
		return integer_val
	if value is float:
		var number: float = value
		return int(number)
	return 0
