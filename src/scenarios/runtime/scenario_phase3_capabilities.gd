## Implements Stage C Phase 3 Safe Scenario Action capabilities for actors, status effects, and list pickers.

class_name ScenarioPhase3Capabilities
extends RefCounted

const CAPABILITIES: Array[String] = [
	"core.actor.name",
	"core.actor.stat",
	"core.actor.hp",
	"core.actor.max-hp",
	"core.actor.damage",
	"core.actor.heal",
	"core.actor.teach-spell",
	"core.effect.apply",
	"core.effect.remove",
	"core.effect.dispel-tag",
	"core.effect.has",
	"core.effect.expire",
	"core.effect.read-payload",
	"core.effect.write-payload",
	"core.ui.pick-list",
]

const STAT_ALIASES: Dictionary = {
	"maximumHealth": &"maximum_health",
	"maximumSpellPoints": &"maximum_spell_points",
	"damageBonus": &"damage_bonus",
	"toHit": &"to_hit",
	"twoHand": &"two_hand",
	"handToHand": &"hand_to_hand",
	"magicResistance": &"magic_resistance",
	"maximumMovement": &"maximum_movement",
	"normalAttacks": &"normal_attacks",
	"attackBonus": &"attack_bonus",
	"maximumSpellAttacks": &"maximum_spell_attacks",
	"hitDice": &"hit_dice",
}

var _content: RealmzContent
var _game_state: GameState
var _rng: RealmzRng
var _rules: RealmzRules
var _companions: ScenarioCompanionCapabilities


func _init(content: RealmzContent, game_state: GameState, rng: RealmzRng, rules: RealmzRules) -> void:
	_content = content
	_game_state = game_state
	_rng = rng
	_rules = rules
	_companions = ScenarioCompanionCapabilities.new(content, game_state, rng, rules)


func handles(capability: String) -> bool:
	return CAPABILITIES.has(capability) or _companions.handles(capability)


func execute(capability: String, arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	if _companions.handles(capability):
		return _companions.execute(capability, arguments, request_id)
	match capability:
		"core.actor.name":
			return _actor_name(arguments)
		"core.actor.stat":
			return _actor_stat(arguments)
		"core.actor.hp":
			return _actor_hp(arguments)
		"core.actor.max-hp":
			return _actor_max_hp(arguments)
		"core.actor.damage":
			return _actor_damage(arguments)
		"core.actor.heal":
			return _actor_heal(arguments)
		"core.actor.teach-spell":
			return _actor_teach_spell(arguments)
		"core.effect.apply":
			return _effect_apply(arguments)
		"core.effect.remove":
			return _effect_remove(arguments)
		"core.effect.dispel-tag":
			return _effect_dispel_tag(arguments)
		"core.effect.has":
			return _effect_has(arguments)
		"core.effect.expire":
			return _effect_expire(arguments)
		"core.effect.read-payload":
			return _effect_read_payload(arguments)
		"core.effect.write-payload":
			return _effect_write_payload(arguments)
		"core.ui.pick-list":
			return _pick_list(arguments, request_id)
	return ScenarioRuntimeOperationResult.failed(&"unknown_action_capability", "Phase 3 capability '%s' is unavailable." % capability)


func resume_companion_pick(continuation: ScenarioRuntimeContinuation, response: InteractionResponse) -> ScenarioRuntimeOperationResult:
	return _companions.resume_pick_companion(continuation, response)


func _actor_name(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := resolve_actor(arguments.get("actor"))
	if resolved.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"unknown_actor", "core.actor.name requires a valid actor handle.")
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		return ScenarioRuntimeOperationResult.completed(character.name)
	var monster: MonsterState = resolved["monster"]
	return ScenarioRuntimeOperationResult.completed(monster.name)


func _actor_stat(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := resolve_actor(arguments.get("actor"))
	var stat_value: Variant = arguments.get("stat")
	if resolved.is_empty() or not stat_value is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.actor.stat requires an actor handle and string stat.")
	var stat_name: String = stat_value
	var stat_key: StringName = STAT_ALIASES.get(stat_name, StringName(stat_name))
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		return ScenarioRuntimeOperationResult.completed(ActorEffectiveState.character_stat(character, stat_key, _content.status_effects, equipped_items(character)))
	var monster: MonsterState = resolved["monster"]
	return ScenarioRuntimeOperationResult.completed(ActorEffectiveState.monster_stat(monster, stat_key, _content.status_effects))


func _actor_hp(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := resolve_actor(arguments.get("actor"))
	if resolved.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"unknown_actor", "core.actor.hp requires a valid actor handle.")
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		return ScenarioRuntimeOperationResult.completed(character.current_health)
	var monster: MonsterState = resolved["monster"]
	return ScenarioRuntimeOperationResult.completed(monster.current_health)


func _actor_max_hp(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := resolve_actor(arguments.get("actor"))
	if resolved.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"unknown_actor", "core.actor.max-hp requires a valid actor handle.")
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		return ScenarioRuntimeOperationResult.completed(ActorEffectiveState.character_stat(character, &"maximum_health", _content.status_effects))
	var monster: MonsterState = resolved["monster"]
	return ScenarioRuntimeOperationResult.completed(ActorEffectiveState.monster_stat(monster, &"maximum_health", _content.status_effects))


func _actor_damage(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := resolve_actor(arguments.get("actor"))
	var amount_val: Variant = arguments.get("amount")
	if resolved.is_empty() or not _is_nonneg_int(amount_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.actor.damage requires an actor handle and non-negative integer amount.")
	var damage_type_val: Variant = arguments.get("damageType", "physical")
	var source_val: Variant = arguments.get("source", "")
	var is_spell_val: Variant = arguments.get("isSpell", false)
	if not damage_type_val is String or not source_val is String or not is_spell_val is bool:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.actor.damage optional fields must have valid types.")
	var actor_handle: String = resolved["handle"]
	var amount: int = _to_int(amount_val)
	var damage_type_text: String = damage_type_val
	var damage_type := StringName(damage_type_text)
	var source_handle: String = source_val
	var is_spell: bool = is_spell_val
	var events: Array[DomainEvent] = []
	if amount > 0 and _rules.hooks != null and _rules.hooks.is_active():
		amount = _rules.hooks.on_before_damage(_game_state, _content, source_handle, actor_handle, amount, damage_type, is_spell, _rng, events)
		amount = maxi(0, amount)
	var downed := _apply_damage_to_actor(resolved, amount, damage_type, source_handle, is_spell, events)
	if (amount > 0 or downed) and _rules.hooks != null and _rules.hooks.is_active():
		_rules.hooks.on_after_damage(_game_state, _content, source_handle, actor_handle, amount, damage_type, downed, _rng, events)
	if downed:
		_finalize_actor_downed(resolved, events)
	return ScenarioRuntimeOperationResult.completed(amount, events)


func _apply_damage_to_actor(resolved: Dictionary, amount: int, damage_type: StringName, source_handle: String, is_spell: bool, events: Array[DomainEvent]) -> bool:
	var actor_handle: String = resolved["handle"]
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		var was_alive := character.current_health > 0
		character.current_health -= amount
		var downed := was_alive and character.current_health <= 0
		events.append(DomainEvent.new(&"actor_damaged", {"actor": actor_handle, "source": source_handle, "amount": amount, "damageType": String(damage_type), "downed": downed, "health": character.current_health, "isSpell": is_spell}))
		return downed
	var monster: MonsterState = resolved["monster"]
	var was_alive := monster.current_health > 0
	monster.current_health -= amount
	var downed := was_alive and monster.current_health <= 0
	events.append(DomainEvent.new(&"actor_damaged", {"actor": actor_handle, "source": source_handle, "amount": amount, "damageType": String(damage_type), "downed": downed, "health": monster.current_health, "isSpell": is_spell}))
	return downed


func _finalize_actor_downed(resolved: Dictionary, events: Array[DomainEvent]) -> void:
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		if character.current_health > 0:
			return
		if _game_state.combat != null and not _game_state.combat.completed:
			CombatFlowActions.mark_character_bleeding(_game_state, character, true)
			CombatOccupancyRules.remove_defeated_position(_game_state.combat, character.id, true)
		else:
			ConditionRules.clear_on_death(character, _content.status_effects)
		return
	var monster: MonsterState = resolved["monster"]
	if monster.current_health > 0:
		return
	StatusEffectRules.clear_on_death_effects(monster.active_effects, _content.status_effects)
	if _game_state.combat != null and not _game_state.combat.completed:
		CombatOccupancyRules.remove_defeated_position(_game_state.combat, monster.id, true)
		if not monster.companion_id.is_empty():
			_rules.combat_flow.summoning.companions.handle_defeated_companions(_game_state, _content, _rng, events, true)


func _actor_heal(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := resolve_actor(arguments.get("actor"))
	var amount_val: Variant = arguments.get("amount")
	if resolved.is_empty() or not _is_nonneg_int(amount_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.actor.heal requires an actor handle and non-negative integer amount.")
	var amount: int = _to_int(amount_val)
	var actor_handle: String = resolved["handle"]
	if resolved["kind"] == &"character":
		var character: CharacterState = resolved["character"]
		var max_hp := ActorEffectiveState.character_stat(character, &"maximum_health", _content.status_effects)
		var applied := mini(amount, maxi(0, max_hp - character.current_health))
		character.current_health += applied
		return ScenarioRuntimeOperationResult.completed(applied, _healed_events(actor_handle, applied, character.current_health))
	var monster: MonsterState = resolved["monster"]
	var monster_max := ActorEffectiveState.monster_stat(monster, &"maximum_health", _content.status_effects)
	var monster_applied := mini(amount, maxi(0, monster_max - monster.current_health))
	monster.current_health += monster_applied
	return ScenarioRuntimeOperationResult.completed(monster_applied, _healed_events(actor_handle, monster_applied, monster.current_health))


## Adds a spell to a character's own spellbook. The scenario decides who may
## learn it, so caste and level limits do not apply. Monsters learn nothing.
func _actor_teach_spell(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var resolved := resolve_actor(arguments.get("actor"))
	var spell_val: Variant = arguments.get("spellId")
	if resolved.is_empty() or not spell_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.actor.teach-spell requires an actor handle and a Spell identity.")
	var spell_id: String = spell_val
	if _content.magic == null or _content.magic.spell_by_id(spell_id) == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_spell", "Spell '%s' is unavailable." % spell_id)
	if resolved["kind"] != &"character":
		return ScenarioRuntimeOperationResult.completed(false)
	var character: CharacterState = resolved["character"]
	var known := character.known_spells()
	if known.has(spell_id):
		return ScenarioRuntimeOperationResult.completed(false)
	known.append(spell_id)
	character.set_known_spells(known)
	var events: Array[DomainEvent] = [DomainEvent.new(&"spell_learned", {"actor": resolved["handle"], "characterId": character.id, "spellId": spell_id})]
	return ScenarioRuntimeOperationResult.completed(true, events)


## Typed so the result accepts it; a full-health heal reports nothing.
static func _healed_events(actor_handle: String, applied: int, health: int) -> Array[DomainEvent]:
	var events: Array[DomainEvent] = []
	if applied > 0:
		events.append(DomainEvent.new(&"actor_healed", {"actor": actor_handle, "amount": applied, "health": health}))
	return events


func _effect_apply(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var target_val: Variant = arguments.get("target")
	var effect_id_val: Variant = arguments.get("effectId")
	var duration_val: Variant = arguments.get("duration", -1)
	var intensity_val: Variant = arguments.get("intensity", 1)
	var source_val: Variant = arguments.get("source", "")
	if not target_val is String or not effect_id_val is String or not _is_int(duration_val) or not _is_int(intensity_val) or not source_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.effect.apply requires target, effectId, optional integer duration/intensity, and optional source.")
	var target_handle: String = target_val
	var effect_id: String = effect_id_val
	var source_handle: String = source_val
	if resolve_actor(target_handle).is_empty():
		return ScenarioRuntimeOperationResult.failed(&"unknown_actor", "StatusEffect target '%s' is unavailable." % target_handle)
	if not _content.has_status_effects_capability or not _content.status_effects.has(effect_id):
		return ScenarioRuntimeOperationResult.failed(&"unknown_status_effect", "StatusEffect '%s' is unavailable." % effect_id)
	var events: Array[DomainEvent] = []
	var applied := _rules.status_effects.apply_effect(_game_state, _content, target_handle, effect_id, _to_int(duration_val), _to_int(intensity_val), source_handle, _rng, events)
	if applied == null:
		return ScenarioRuntimeOperationResult.failed(&"status_effect_limit", "Actor '%s' cannot hold additional active status effects." % target_handle)
	return ScenarioRuntimeOperationResult.completed(applied.instance_id, events)


func _effect_remove(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var target_val: Variant = arguments.get("target")
	var effect_id_val: Variant = arguments.get("effectId")
	if not target_val is String or not effect_id_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.effect.remove requires target and effectId.")
	var target_handle: String = target_val
	var effect_id: String = effect_id_val
	if resolve_actor(target_handle).is_empty():
		return ScenarioRuntimeOperationResult.failed(&"unknown_actor", "StatusEffect target '%s' is unavailable." % target_handle)
	var events: Array[DomainEvent] = []
	var removed := _rules.status_effects.remove_effect(_game_state, _content, target_handle, effect_id, &"expire", _rng, events)
	return ScenarioRuntimeOperationResult.completed(removed, events)


func _effect_dispel_tag(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var target_val: Variant = arguments.get("target")
	var tag_val: Variant = arguments.get("tag")
	var max_val: Variant = arguments.get("maxCount", 0)
	if not target_val is String or not tag_val is String or not _is_nonneg_int(max_val):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.effect.dispel-tag requires target, tag, and optional non-negative maxCount.")
	var target_handle: String = target_val
	var tag_text: String = tag_val
	if resolve_actor(target_handle).is_empty():
		return ScenarioRuntimeOperationResult.failed(&"unknown_actor", "StatusEffect target '%s' is unavailable." % target_handle)
	var events: Array[DomainEvent] = []
	var dispelled := _rules.status_effects.dispel_by_tag(_game_state, _content, target_handle, StringName(tag_text), _to_int(max_val), _rng, events)
	return ScenarioRuntimeOperationResult.completed(dispelled, events)


func _effect_has(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var target_val: Variant = arguments.get("target")
	var effect_id_val: Variant = arguments.get("effectId")
	if not target_val is String or not effect_id_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.effect.has requires target and effectId.")
	var target_handle: String = target_val
	var effect_id: String = effect_id_val
	return ScenarioRuntimeOperationResult.completed(_rules.status_effects.has_effect(_game_state, target_handle, effect_id))


func _effect_expire(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var instance_val: Variant = arguments.get("instance")
	if not instance_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.effect.expire requires an effect instance handle.")
	var instance_id: String = instance_val
	var events: Array[DomainEvent] = []
	var expired := _rules.status_effects.expire_instance(_game_state, _content, instance_id, _rng, events)
	return ScenarioRuntimeOperationResult.completed(expired, events)


func _effect_read_payload(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var instance_val: Variant = arguments.get("instance")
	var key_val: Variant = arguments.get("key")
	if not instance_val is String or not key_val is String:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.effect.read-payload requires instance and key.")
	var instance_id: String = instance_val
	var key: String = key_val
	return ScenarioRuntimeOperationResult.completed(_rules.status_effects.read_payload(_game_state, instance_id, key, arguments.get("default")))


func _effect_write_payload(arguments: Dictionary) -> ScenarioRuntimeOperationResult:
	var instance_val: Variant = arguments.get("instance")
	var key_val: Variant = arguments.get("key")
	if not instance_val is String or not key_val is String or not arguments.has("value"):
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.effect.write-payload requires instance, key, and value.")
	var instance_id: String = instance_val
	var key: String = key_val
	if not _rules.status_effects.write_payload(_game_state, instance_id, key, arguments["value"]):
		return ScenarioRuntimeOperationResult.failed(&"status_effect_payload_limit", "StatusEffect payload rejected an unsafe, oversized, or missing instance write.")
	return ScenarioRuntimeOperationResult.completed(true)


func _pick_list(arguments: Dictionary, request_id: String) -> ScenarioRuntimeOperationResult:
	var prompt_val: Variant = arguments.get("prompt")
	var labels_val: Variant = arguments.get("labels", arguments.get("options"))
	if not prompt_val is String or not labels_val is Array:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.ui.pick-list requires a string prompt and labels array.")
	var labels: Array = labels_val
	if labels.is_empty() or labels.size() > 256:
		return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.ui.pick-list requires 1 to 256 labels.")
	var options: Array[Dictionary] = []
	for index: int in range(labels.size()):
		var label: Variant = labels[index]
		if not label is String:
			return ScenarioRuntimeOperationResult.failed(&"invalid_action_arguments", "core.ui.pick-list label %d must be a string." % index)
		options.append({"id": "choice:%d" % index, "label": label})
	var prompt_text: String = prompt_val
	var request := InteractionRequest.from_payload(request_id, &"scenario_choice", {"prompt": prompt_text, "options": options})
	return ScenarioRuntimeOperationResult.waiting(request, ScenarioInteractionContinuations.safe_choice(options.size()))


func resolve_actor(handle_value: Variant) -> Dictionary:
	if not handle_value is String:
		return {}
	var handle: String = handle_value
	if handle.begins_with("character:") or handle.begins_with("char:"):
		var char_id := handle.trim_prefix("character:") if handle.begins_with("character:") else handle.trim_prefix("char:")
		var character := _game_state.party.character_by_id(char_id)
		return {"kind": &"character", "character": character, "handle": handle} if character != null else {}
	if handle.begins_with("mon:"):
		var monster_id := handle.trim_prefix("mon:")
		if _game_state.combat != null:
			var monster := _game_state.combat.roster.monster_by_id(monster_id)
			if monster != null:
				return {"kind": &"monster", "monster": monster, "handle": handle}
		for ally: MonsterState in _game_state.party.allies():
			if ally.id == monster_id:
				return {"kind": &"monster", "monster": ally, "handle": handle}
	if handle.begins_with("comp:"):
		var companion := _game_state.party.companion_by_id(handle)
		if companion == null or companion.monster_state == null:
			return {}
		if companion.active_on_battlefield and _game_state.combat != null:
			var live := _game_state.combat.roster.monster_by_id(companion.battlefield_instance_id)
			if live != null:
				return {"kind": &"monster", "monster": live, "handle": "mon:" + live.id}
		return {"kind": &"monster", "monster": companion.monster_state, "handle": handle}
	return {}


func equipped_items(character: CharacterState) -> Array[ItemDefinition]:
	var result: Array[ItemDefinition] = []
	if character == null or _content == null or _content.items == null:
		return result
	for instance: ItemInstance in character.inventory():
		if not instance.equipped:
			continue
		var item := _content.items.item_by_id(instance.definition_id)
		if item != null:
			result.append(item)
	return result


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
