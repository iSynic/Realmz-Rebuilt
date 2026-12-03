## Implements Phase 2 Safe Exploration capabilities (`realmz.scenario.safe-exploration-v1`).

class_name ScenarioExplorationCapabilities
extends RefCounted

const CAPABILITIES: Array[String] = [
	"core.trigger.keep",
	"core.trigger.disable",
	"core.world.push-back",
	"core.world.teleport",
	"core.world.set-tile",
	"core.presentation.acknowledge",
	"core.presentation.sound",
	"core.presentation.picture",
	"core.party.pick-character",
	"core.input.ask-number",
	"core.party.members",
	"core.character.add-condition",
	"core.character.clear-condition",
	"core.inventory.has-item",
	"core.inventory.take-item",
	"core.rng.roll",
	"core.character.check-stat",
	"core.character.check-skill",
	"core.quest.read",
	"core.quest.write",
	"core.service.open-shop",
	"core.service.open-temple",
]

const CONDITION_SLUGS: Dictionary = {
	"in_retreat": 0, "is_helpless": 1, "helpless": 1, "entangled": 2, "cursed": 3,
	"magic_aura": 4, "stupid": 5, "moving_slowly": 6, "shielded_from_hits": 7,
	"missile_shield": 8, "poisoned": 9, "regenerating": 10, "fire_protection": 11,
	"cold_protection": 12, "electrical_protection": 13, "chemical_protection": 14,
	"psi_protection": 15, "protection_from_first_level": 16, "protection_from_second_level": 17,
	"protection_from_third_level": 18, "protection_from_fourth_level": 19,
	"protection_from_fifth_level": 20, "strong": 21, "protection_from_foe": 22,
	"speedy": 23, "invisible": 24, "animated": 25, "turned_to_stone": 26, "petrified": 26,
	"blind": 27, "is_diseased": 28, "diseased": 28, "confused": 29,
	"reflecting_spells": 30, "reflecting_attacks": 31, "bonus_damage": 32,
	"absorbing_energy": 33, "losing_energy": 34, "absorbing_spell_energy": 35,
	"hindered_attacks": 36, "hindered_defense": 37, "increased_defense": 38, "silenced": 39,
}

const SKILL_SLUGS: Dictionary = {
	"sneak_attack": 0, "hide_in_shadows": 1, "resurrection": 2, "major_wound": 3,
	"detect_secret": 4, "acrobatics": 5, "detect_trap": 6, "disable_trap": 7,
	"hear_noise": 8, "force_lock": 9, "move_silently": 10, "pick_lock": 11,
	"pick_pocket": 12, "turn_undead": 13,
}

var _content: RealmzContent
var _game_state: GameState
var _rng: RealmzRng
var _rules: RealmzRules
var _classic_execution: ClassicExecutionState
var _service_operations: ClassicServiceOperations
var _phase3: ScenarioPhase3Capabilities
var native_invocation: ScenarioClassicInvocationRecord


func _init(content: RealmzContent, game_state: GameState, rng: RealmzRng, rules: RealmzRules, classic_execution: ClassicExecutionState, service_operations: ClassicServiceOperations, phase3: ScenarioPhase3Capabilities) -> void:
	_content = content
	_game_state = game_state
	_rng = rng
	_rules = rules
	_classic_execution = classic_execution
	_service_operations = service_operations
	_phase3 = phase3


func handles(capability: String) -> bool:
	return CAPABILITIES.has(capability)


func execute(capability: String, arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	if _content == null or not _content.has_safe_exploration_capability:
		return ScenarioRuntimeOperationResult.failed(&"missing_capability", "Safe exploration capability '%s' requires realmz.scenario.safe-exploration-v1." % capability)
	if capability in ["core.trigger.keep", "core.trigger.disable", "core.world.push-back", "core.world.teleport", "core.world.set-tile"]:
		return _execute_world(capability, arguments)
	if capability in ["core.presentation.acknowledge", "core.presentation.sound", "core.presentation.picture", "core.party.pick-character", "core.input.ask-number"]:
		return _execute_presentation(capability, arguments, request_id)
	if capability in ["core.party.members", "core.character.add-condition", "core.character.clear-condition", "core.inventory.has-item", "core.inventory.take-item"]:
		return _execute_party_inventory(capability, arguments)
	return _execute_checks_quests_services(capability, arguments, request_id)


func resume(continuation: ScenarioRuntimeContinuation, response: InteractionResponse) -> ScenarioRuntimeOperationResult:
	match continuation.kind:
		ScenarioRuntimeContinuation.SAFE_ACKNOWLEDGE:
			if response.kind != InteractionRequest.ACKNOWLEDGE or not response.body is InteractionResponse.AcknowledgeBody:
				return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Safe acknowledgement response has the wrong kind.")
			return ScenarioRuntimeOperationResult.completed(null)
		ScenarioRuntimeContinuation.SAFE_CHARACTER_PICK:
			return _resume_character_pick(continuation, response)
		ScenarioRuntimeContinuation.SAFE_NUMBER_INPUT:
			return _resume_number_input(continuation, response)
	return ScenarioRuntimeOperationResult.failed(&"unknown_interaction_continuation", "Safe exploration continuation is unavailable.")


func _execute_world(capability: String, arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	match capability:
		"core.trigger.keep":
			return _trigger_keep()
		"core.trigger.disable":
			return _trigger_disable()
		"core.world.push-back":
			return _world_push_back()
		"core.world.teleport":
			return _world_teleport(arguments)
		"core.world.set-tile":
			return _world_set_tile(arguments)
	return ScenarioRuntimeOperationResult.failed(&"unknown_action_capability", "Safe exploration capability '%s' is unavailable." % capability)


func _execute_presentation(capability: String, arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	match capability:
		"core.presentation.acknowledge":
			return _presentation_acknowledge(arguments, request_id)
		"core.presentation.sound":
			return _presentation_sound(arguments)
		"core.presentation.picture":
			return _presentation_picture(arguments)
		"core.party.pick-character":
			return _party_pick_character(arguments, request_id)
		"core.input.ask-number":
			return _input_ask_number(arguments, request_id)
	return ScenarioRuntimeOperationResult.failed(&"unknown_action_capability", "Safe exploration capability '%s' is unavailable." % capability)


func _execute_party_inventory(capability: String, arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	match capability:
		"core.party.members":
			return _party_members()
		"core.character.add-condition":
			return _character_condition(arguments, false)
		"core.character.clear-condition":
			return _character_condition(arguments, true)
		"core.inventory.has-item":
			return _inventory_has_item(arguments)
		"core.inventory.take-item":
			return _inventory_take_item(arguments)
	return ScenarioRuntimeOperationResult.failed(&"unknown_action_capability", "Safe exploration capability '%s' is unavailable." % capability)


func _execute_checks_quests_services(capability: String, arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	match capability:
		"core.rng.roll":
			return _rng_roll(arguments)
		"core.character.check-stat":
			return _character_check_stat(arguments)
		"core.character.check-skill":
			return _character_check_skill(arguments)
		"core.quest.read":
			return _quest_read(arguments)
		"core.quest.write":
			return _quest_write(arguments)
		"core.service.open-shop":
			return _service_open_shop(arguments, request_id)
		"core.service.open-temple":
			return _service_open_temple(arguments, request_id)
	return ScenarioRuntimeOperationResult.failed(&"unknown_action_capability", "Safe exploration capability '%s' is unavailable." % capability)


func _trigger_keep() -> ScenarioRuntimeOperationResult:
	if native_invocation == null or native_invocation.mode != ScenarioClassicInvocationRecord.Mode.PLACED or native_invocation.placed_trigger_id.is_empty():
		return ScenarioRuntimeOperationResult.completed(false)
	native_invocation.keep_selected_ap = true
	return ScenarioRuntimeOperationResult.completed(true)


func _trigger_disable() -> ScenarioRuntimeOperationResult:
	if native_invocation != null:
		native_invocation.keep_selected_ap = false
	var trigger_id := _classic_execution.trigger_id
	if trigger_id.is_empty() or _game_state.world.triggers.trigger_is_disabled(trigger_id):
		return ScenarioRuntimeOperationResult.completed(false)
	_game_state.world.triggers.disable_trigger(trigger_id)
	return ScenarioRuntimeOperationResult.completed(true, [DomainEvent.new(&"trigger_disabled", {"triggerId": trigger_id, "source": "scenario-action"})])


func _world_push_back() -> ScenarioRuntimeOperationResult:
	if native_invocation != null and native_invocation.mode == ScenarioClassicInvocationRecord.Mode.PLACED and not native_invocation.placed_trigger_id.is_empty():
		native_invocation.keep_selected_ap = true
	var current_map := _content.world.map_by_id(_game_state.party.map_id)
	# Classic opcode 101 ignores dungeons; a Safe action backs the party out of a cell on any map.
	if current_map == null or _game_state.last_move_direction == Vector2i.ZERO:
		return ScenarioRuntimeOperationResult.completed(false)
	var source_coordinate := _game_state.party.coordinate
	var target := source_coordinate - _game_state.last_move_direction
	if current_map.topology.cell_at(target) == null:
		return ScenarioRuntimeOperationResult.completed(false)
	_game_state.party.coordinate = target
	_game_state.world.exploration.mark_visited(current_map.id, target)
	_classic_execution.set_destination(current_map.id, target)
	return ScenarioRuntimeOperationResult.completed(true, [DomainEvent.new(&"party_backed_up", {
		"mapId": current_map.id,
		"sourceX": source_coordinate.x,
		"sourceY": source_coordinate.y,
		"x": target.x,
		"y": target.y,
		"directionX": _game_state.last_move_direction.x,
		"directionY": _game_state.last_move_direction.y,
		"source": "scenario-action",
	})])


func _world_teleport(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var map_val: Variant = arguments.get("mapId")
	var x_val: Variant = arguments.get("x")
	var y_val: Variant = arguments.get("y")
	if not map_val is String or not _is_int(x_val) or not _is_int(y_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.world.teleport requires string mapId and integer x, y.")
	var map_id: String = map_val
	var target := Vector2i(_to_int(x_val), _to_int(y_val))
	var target_map := _content.world.map_by_id(map_id)
	if target_map == null or target_map.topology.cell_at(target) == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_teleport_destination", "Teleport destination '%s' (%d, %d) is unavailable." % [map_id, target.x, target.y])
	var source_map := _game_state.party.map_id
	var source_coord := _game_state.party.coordinate
	_game_state.party.map_id = target_map.id
	_game_state.party.coordinate = target
	_game_state.last_move_direction = Vector2i.ZERO
	_game_state.world.exploration.mark_visited(target_map.id, target)
	_classic_execution.set_destination(target_map.id, target)
	return ScenarioRuntimeOperationResult.completed(true, [
		DomainEvent.new(&"party_moved", {"fromMapId": source_map, "fromX": source_coord.x, "fromY": source_coord.y, "mapId": target_map.id, "x": target.x, "y": target.y, "source": "scenario-action"}),
		DomainEvent.new(&"world_projection_invalidated", {"mapId": target_map.id, "reason": "safe-teleport"}),
	])


func _world_set_tile(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var x_val: Variant = arguments.get("x")
	var y_val: Variant = arguments.get("y")
	var tile_val: Variant = arguments.get("tile")
	if not _is_int(x_val) or not _is_int(y_val) or not _is_int(tile_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.world.set-tile requires integer x, y, and tile.")
	var current_map := _content.world.map_by_id(_game_state.party.map_id)
	var coord := Vector2i(_to_int(x_val), _to_int(y_val))
	if current_map == null or current_map.topology.cell_at(coord) == null:
		return ScenarioRuntimeOperationResult.completed(false)
	var terrain_id := "classic.terrain.%d" % _to_int(tile_val)
	_game_state.world.topology.replace_terrain(current_map.id, coord, terrain_id)
	return ScenarioRuntimeOperationResult.completed(true, [
		DomainEvent.new(&"tile_replaced", {"mapId": current_map.id, "x": coord.x, "y": coord.y, "terrainId": terrain_id, "source": "scenario-action"}),
		DomainEvent.new(&"world_projection_invalidated", {"mapId": current_map.id, "reason": "safe-set-tile"}),
	])


func _presentation_acknowledge(arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	var text_val: Variant = arguments.get("text")
	if not text_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.presentation.acknowledge requires a string text argument.")
	var text: String = text_val
	var request := InteractionRequest.from_payload(request_id, InteractionRequest.ACKNOWLEDGE, {"prompt": text, "presentation": "scenario-action-modal"})
	return ScenarioRuntimeOperationResult.waiting(request, ScenarioInteractionContinuations.safe_acknowledge(), [DomainEvent.new(&"message_shown", {"text": text, "source": "scenario-action"})])


func _presentation_sound(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var sound_val: Variant = arguments.get("soundId")
	var wait_val: Variant = arguments.get("wait", false)
	if not _is_int(sound_val) or not wait_val is bool:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.presentation.sound requires integer soundId and optional bool wait.")
	var wait_flag: bool = wait_val
	return ScenarioRuntimeOperationResult.completed(null, [DomainEvent.new(&"sound_requested", {"soundId": absi(_to_int(sound_val)), "waitForCompletion": wait_flag, "source": "scenario-action"})])


func _presentation_picture(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var picture_val: Variant = arguments.get("pictureId")
	if not _is_int(picture_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.presentation.picture requires an integer pictureId.")
	return ScenarioRuntimeOperationResult.completed(null, [DomainEvent.new(&"picture_requested", {"pictureId": absi(_to_int(picture_val)), "source": "scenario-action"})])


func _party_pick_character(arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	var prompt_val: Variant = arguments.get("prompt")
	if not prompt_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.party.pick-character requires a string prompt.")
	var characters := _game_state.party.characters()
	if characters.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"empty_party", "Cannot pick a character from an empty party.")
	var character_ids: Array[String] = []
	var options: Array[Dictionary] = []
	for character: CharacterState in characters:
		character_ids.append(character.id)
		options.append({"id": "character:" + character.id, "label": character.name})
	var prompt_text: String = prompt_val
	var request := InteractionRequest.from_payload(request_id, InteractionRequest.INDEXED_CHOICE, {"prompt": prompt_text, "options": options})
	return ScenarioRuntimeOperationResult.waiting(request, ScenarioInteractionContinuations.safe_character_pick(character_ids))


func _input_ask_number(arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	var prompt_val: Variant = arguments.get("prompt")
	var low_val: Variant = arguments.get("low")
	var high_val: Variant = arguments.get("high")
	if not prompt_val is String or not _is_int(low_val) or not _is_int(high_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.input.ask-number requires string prompt and integer low, high.")
	var low := _to_int(low_val)
	var high := _to_int(high_val)
	if low > high:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.input.ask-number requires low <= high.")
	var prompt_text: String = prompt_val
	var request := InteractionRequest.from_payload(request_id, InteractionRequest.NUMBER_INPUT, {"prompt": prompt_text, "min": low, "max": high})
	return ScenarioRuntimeOperationResult.waiting(request, ScenarioInteractionContinuations.safe_number_input(low, high))


func _party_members() -> ScenarioRuntimeOperationResult:
	var handles: Array[String] = []
	for character: CharacterState in _game_state.party.characters():
		handles.append("character:" + character.id)
	return ScenarioRuntimeOperationResult.completed(handles)


func _character_condition(arguments: Dictionary, clear_mode: bool) -> ScenarioRuntimeOperationResult:
	var resolved := _phase3.resolve_actor(arguments.get("actor"))
	var cond_val: Variant = arguments.get("condition")
	if resolved.is_empty() or not cond_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "Condition operation requires a valid actor handle and condition string.")
	var cond_text: String = cond_val
	var slug := cond_text.strip_edges().to_lower()
	if not CONDITION_SLUGS.has(slug):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "Unknown Classic condition slug '%s'." % cond_text)
	var index: int = CONDITION_SLUGS[slug]
	var conditions: ConditionSet = null
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		conditions = character.conditions
	else:
		var monster: MonsterState = resolved["monster"]
		conditions = monster.conditions
	var actor_handle: String = resolved["handle"]
	if clear_mode:
		var was_active := conditions.value(index) != 0
		conditions.set_value(index, 0)
		var clear_events: Array[DomainEvent] = []
		if was_active:
			clear_events.append(DomainEvent.new(&"condition_changed", {"actor": actor_handle, "condition": slug, "index": index, "duration": 0, "source": "scenario-action"}))
		return ScenarioRuntimeOperationResult.completed(was_active, clear_events)
	var duration_val: Variant = arguments.get("duration", -1)
	if not _is_int(duration_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.character.add-condition duration must be an integer.")
	var raw_duration := _to_int(duration_val)
	var applied := clampi(raw_duration, CharacterEditLimits.CONDITION_RANGE.x, CharacterEditLimits.CONDITION_RANGE.y) if raw_duration >= 0 else maxi(raw_duration, -32_768)
	conditions.set_value(index, applied)
	return ScenarioRuntimeOperationResult.completed(true, [DomainEvent.new(&"condition_changed", {"actor": actor_handle, "condition": slug, "index": index, "duration": applied, "source": "scenario-action"})])


func _inventory_has_item(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var item_val: Variant = arguments.get("itemId")
	if not item_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.inventory.has-item requires a string itemId.")
	var item_id: String = item_val
	for character: CharacterState in _game_state.party.characters():
		for instance: ItemInstance in character.inventory():
			if instance.definition_id == item_id:
				return ScenarioRuntimeOperationResult.completed(true)
	return ScenarioRuntimeOperationResult.completed(false)


func _inventory_take_item(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var item_val: Variant = arguments.get("itemId")
	if not item_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.inventory.take-item requires a string itemId.")
	var item_id: String = item_val
	var target_character: CharacterState = null
	var target_instance: ItemInstance = null
	for equipped_pass: bool in [false, true]:
		for character: CharacterState in _game_state.party.characters():
			for instance: ItemInstance in character.inventory():
				if instance.definition_id == item_id and instance.equipped == equipped_pass:
					target_character = character
					target_instance = instance
					break
			if target_instance != null:
				break
		if target_instance != null:
			break
	if target_instance == null:
		return ScenarioRuntimeOperationResult.completed(false)
	var definition := _content.items.item_by_id(item_id)
	if target_instance.equipped and definition != null:
		if not _rules.equipment.force_unequip(target_character, target_instance, definition, _content.items.definitions(), _content.characters.race_by_id(target_character.race_id), _game_state.party.conditions):
			return ScenarioRuntimeOperationResult.failed(&"equipment_state_invalid", "The equipped item could not be removed safely.")
	if definition != null:
		if _rules.inventory.remove_item(target_character, target_instance.id, definition) == null:
			return ScenarioRuntimeOperationResult.failed(&"item_removal_failed", "The selected item could not be removed.")
	else:
		var retained: Array[ItemInstance] = []
		for existing: ItemInstance in target_character.inventory():
			if existing.id != target_instance.id:
				retained.append(existing)
		target_character.set_inventory(retained)
	return ScenarioRuntimeOperationResult.completed(true, [DomainEvent.new(&"item_taken", {"characterId": target_character.id, "itemId": item_id, "source": "scenario-action"})])


func _rng_roll(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var sides_val: Variant = arguments.get("sides")
	if not _is_int(sides_val) or _to_int(sides_val) < 1:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.rng.roll requires integer sides >= 1.")
	return ScenarioRuntimeOperationResult.completed(_rng.draw(_to_int(sides_val), &"safe.roll"))


func _character_check_stat(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := _phase3.resolve_actor(arguments.get("actor"))
	var stat_val: Variant = arguments.get("stat")
	var dc_val: Variant = arguments.get("dc")
	if resolved.is_empty() or not stat_val is String or not _is_int(dc_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.character.check-stat requires actor, string stat, and integer dc.")
	var stat_name: String = stat_val
	var stat_key: StringName = ScenarioPhase3Capabilities.STAT_ALIASES.get(stat_name, StringName(stat_name))
	var effective: int = 0
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		effective = ActorEffectiveState.character_stat(character, stat_key, _content.status_effects, _phase3.equipped_items(character))
	else:
		var monster: MonsterState = resolved["monster"]
		effective = ActorEffectiveState.monster_stat(monster, stat_key, _content.status_effects)
	var d20 := _rng.draw(20, &"safe.check-stat")
	return ScenarioRuntimeOperationResult.completed((effective + d20) >= _to_int(dc_val))


func _character_check_skill(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := _phase3.resolve_actor(arguments.get("actor"))
	var skill_val: Variant = arguments.get("skill")
	var dc_val: Variant = arguments.get("dc", 0)
	if resolved.is_empty() or not skill_val is String or not _is_int(dc_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.character.check-skill requires actor, string skill, and optional integer dc.")
	var skill_text: String = skill_val
	var slug := skill_text.strip_edges().to_lower()
	if not SKILL_SLUGS.has(slug):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "Unknown Classic skill slug '%s'." % skill_text)
	var index: int = SKILL_SLUGS[slug]
	var ability: int = 0
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		ability = character.ability_value(index)
	var pct := _rng.draw(100, &"safe.check-skill")
	return ScenarioRuntimeOperationResult.completed(pct <= clampi(ability - _to_int(dc_val), 0, 100))


func _quest_read(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var quest_id := _parse_quest_id(arguments.get("questId"))
	if quest_id < 0:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.quest.read requires questId in 'quest:<1..126>' format.")
	return ScenarioRuntimeOperationResult.completed(_game_state.scenario_progress.quest_value(quest_id))


func _quest_write(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var quest_id := _parse_quest_id(arguments.get("questId"))
	var value_val: Variant = arguments.get("value")
	if quest_id < 0 or not _is_int(value_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.quest.write requires questId in 'quest:<1..126>' format and integer value.")
	var clamped := clampi(_to_int(value_val), -32_768, 32_767)
	_game_state.scenario_progress.set_quest_value(quest_id, clamped)
	return ScenarioRuntimeOperationResult.completed(true, [DomainEvent.new(&"quest_changed", {"questId": quest_id, "value": clamped, "source": "scenario-action"})])


func _service_open_shop(arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	var shop_val: Variant = arguments.get("shopId")
	if not shop_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.service.open-shop requires a string shopId.")
	var shop_id: String = shop_val
	var shop := _content.economy.shop_by_id(shop_id)
	if shop == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_shop", "Shop '%s' is unavailable." % shop_id)
	return _service_operations.request_shop_definition(shop, request_id, [])


func _service_open_temple(arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	var cost_val: Variant = arguments.get("costPercent", 100)
	if not _is_int(cost_val) or _to_int(cost_val) < 0 or _to_int(cost_val) > 32_767:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.service.open-temple requires an optional non-negative integer costPercent.")
	return _service_operations.request_temple_definition(_to_int(cost_val), request_id)


func _resume_character_pick(continuation: ScenarioRuntimeContinuation, response: InteractionResponse) -> ScenarioRuntimeOperationResult:
	var body := continuation.body as ScenarioCharacterPickContinuationBody
	var choice := response.body as InteractionResponse.ChoiceBody
	if body == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_vm_continuation", "Safe character-picker continuation is malformed.")
	if response.kind != InteractionRequest.INDEXED_CHOICE or choice == null or choice.cancelled or choice.index < 0 or choice.index >= body.character_ids.size():
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Safe character-picker response must identify an available party member.")
	var selected_id := body.character_ids[choice.index]
	if _game_state.party.character_by_id(selected_id) == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_character", "Selected character '%s' is no longer in the party." % selected_id)
	return ScenarioRuntimeOperationResult.completed("character:" + selected_id)


func _resume_number_input(continuation: ScenarioRuntimeContinuation, response: InteractionResponse) -> ScenarioRuntimeOperationResult:
	var body := continuation.body as ScenarioNumberInputContinuationBody
	var number_body := response.body as InteractionResponse.NumberBody
	if body == null:
		return ScenarioRuntimeOperationResult.failed(&"invalid_vm_continuation", "Safe number-input continuation is malformed.")
	if response.kind != InteractionRequest.NUMBER_INPUT or number_body == null or number_body.value < body.minimum or number_body.value > body.maximum:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Safe number input must be between %d and %d." % [body.minimum, body.maximum])
	return ScenarioRuntimeOperationResult.completed(number_body.value)


static func _parse_quest_id(value: Variant) -> int:
	if not value is String:
		return -1
	var text: String = value
	if not text.begins_with("quest:"):
		return -1
	var suffix := text.trim_prefix("quest:")
	if suffix.is_empty() or not suffix.is_valid_int():
		return -1
	var quest_id := suffix.to_int()
	return quest_id if quest_id >= 1 and quest_id <= 126 else -1


static func _is_int(value: Variant) -> bool:
	if value is int:
		return true
	if value is float:
		var number: float = value
		return is_equal_approx(number, roundf(number))
	return false


static func _to_int(value: Variant) -> int:
	if value is int:
		var integer_val: int = value
		return integer_val
	if value is float:
		var number: float = value
		return int(number)
	return 0
