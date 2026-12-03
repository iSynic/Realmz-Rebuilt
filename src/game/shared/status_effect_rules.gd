## Owns deterministic status-effect application, stacking, dispel, decay, and cleanup.

class_name StatusEffectRules
extends RefCounted

var _hooks: RuleHookPort


func _init(hook_port: RuleHookPort = null) -> void:
	_hooks = hook_port if hook_port != null else RuleHookPort.new()


func set_hook_port(hook_port: RuleHookPort) -> void:
	_hooks = hook_port if hook_port != null else RuleHookPort.new()


func apply_effect(state: GameState, content: RealmzContent, actor_handle: String, effect_id: String, duration: int, intensity: int, source_actor_id: String, rng: RealmzRng, events: Array[DomainEvent]) -> ActiveStatusEffect:
	if state == null or content == null or not content.status_effects.has(effect_id):
		return null
	var effects_value: Variant = _actor_effects(state, actor_handle)
	if effects_value == null:
		return null
	var effects: Array[ActiveStatusEffect] = effects_value
	var definition: StatusEffectDefinition = content.status_effects[effect_id]
	var resolved_duration := maxi(0, duration if duration >= 0 else definition.default_duration)
	if definition.duration_unit == &"permanent":
		resolved_duration = 0
	var applied := _upsert_effect(state, effects, definition, resolved_duration, intensity, source_actor_id)
	if applied == null:
		return null
	events.append(DomainEvent.new(&"status_effect_applied", {"actor": actor_handle, "instanceId": applied.instance_id, "definitionId": definition.id, "stacks": applied.stacks, "intensity": applied.intensity, "remainingDuration": applied.remaining_duration}))
	if _hooks != null and _hooks.is_active():
		_hooks.on_effect_lifecycle(state, content, "onApply", actor_handle, applied, definition, rng, events)
	return applied


func remove_effect(state: GameState, content: RealmzContent, actor_handle: String, effect_id: String, reason: StringName, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	if state == null or content == null:
		return 0
	var effects_value: Variant = _actor_effects(state, actor_handle)
	if effects_value == null:
		return 0
	var effects: Array[ActiveStatusEffect] = effects_value
	var removed: Array[ActiveStatusEffect] = []
	var remaining: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect != null and effect.definition_id == effect_id:
			removed.append(effect)
		elif effect != null:
			remaining.append(effect)
	if removed.is_empty():
		return 0
	effects.assign(remaining)
	_finalize_removed(state, content, actor_handle, removed, reason, rng, events)
	return removed.size()


func dispel_by_tag(state: GameState, content: RealmzContent, actor_handle: String, tag: StringName, max_count: int, rng: RealmzRng, events: Array[DomainEvent]) -> int:
	if state == null or content == null or tag.is_empty():
		return 0
	var effects_value: Variant = _actor_effects(state, actor_handle)
	if effects_value == null:
		return 0
	var effects: Array[ActiveStatusEffect] = effects_value
	var ordered := _sorted_effects(effects)
	var limit := max_count if max_count > 0 else ordered.size()
	var remove_ids: Dictionary = {}
	var removed: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in ordered:
		if removed.size() >= limit:
			break
		var definition := _resolve_definition(effect, content.status_effects)
		if definition != null and definition.tags.has(tag):
			remove_ids[effect.instance_id] = true
			removed.append(effect)
	if removed.is_empty():
		return 0
	var remaining: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect != null and not remove_ids.has(effect.instance_id):
			remaining.append(effect)
	effects.assign(remaining)
	_finalize_removed(state, content, actor_handle, removed, &"dispel", rng, events)
	return removed.size()


func expire_instance(state: GameState, content: RealmzContent, instance_id: String, rng: RealmzRng, events: Array[DomainEvent]) -> bool:
	var owner := _find_owner(state, instance_id)
	if owner.is_empty():
		return false
	var effects: Array[ActiveStatusEffect] = owner["effects"]
	var target: ActiveStatusEffect = owner["effect"]
	var actor_handle: String = owner["actor"]
	effects.erase(target)
	_finalize_removed(state, content, actor_handle, [target], &"expire", rng, events)
	return true


func has_effect(state: GameState, actor_handle: String, effect_id: String) -> bool:
	var effects_value: Variant = _actor_effects(state, actor_handle)
	if effects_value == null:
		return false
	var effects: Array[ActiveStatusEffect] = effects_value
	for effect: ActiveStatusEffect in effects:
		if effect != null and effect.definition_id == effect_id:
			return true
	return false


func read_payload(state: GameState, instance_id: String, key: String, default_value: Variant = null) -> Variant:
	var owner := _find_owner(state, instance_id)
	if owner.is_empty():
		return default_value
	var effect: ActiveStatusEffect = owner["effect"]
	return effect.payload.get(key, default_value)


func write_payload(state: GameState, instance_id: String, key: String, value: Variant) -> bool:
	if key.is_empty():
		return false
	var owner := _find_owner(state, instance_id)
	if owner.is_empty():
		return false
	var effect: ActiveStatusEffect = owner["effect"]
	var candidate := effect.payload.duplicate(true)
	candidate[key] = value
	if not ActiveStatusEffect.payload_is_valid(candidate):
		return false
	effect.payload = candidate
	return true


static func clear_on_death_effects(effects: Array[ActiveStatusEffect], definitions: Dictionary) -> void:
	if effects.is_empty():
		return
	var kept: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect == null:
			continue
		var definition := _resolve_definition(effect, definitions)
		if definition != null and definition.clear_on_death:
			continue
		kept.append(effect)
	effects.assign(kept)


func clear_combat_only_for_actor(state: GameState, content: RealmzContent, actor_handle: String, effects: Array[ActiveStatusEffect], rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if state == null or content == null or effects == null:
		return
	_remove_combat_only(state, content, actor_handle, effects, rng, events)


func clear_combat_only_effects(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if state == null or content == null:
		return
	for character: CharacterState in state.party.characters():
		_remove_combat_only(state, content, "char:" + character.id, character.active_effects, rng, events)
	for ally: MonsterState in state.party.allies():
		_remove_combat_only(state, content, "mon:" + ally.id, ally.active_effects, rng, events)
	if state.combat != null:
		for monster: MonsterState in state.combat.roster.monsters():
			_remove_combat_only(state, content, "mon:" + monster.id, monster.active_effects, rng, events)


func tick_actor_turn_end(state: GameState, content: RealmzContent, actor_kind: StringName, actor_id: String, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if state == null or content == null or actor_id.is_empty():
		return
	var handle := ("char:" if actor_kind == &"character" else "mon:") + actor_id
	var effects_value: Variant = _actor_effects(state, handle)
	if effects_value == null:
		return
	var effects: Array[ActiveStatusEffect] = effects_value
	if effects.is_empty():
		return
	var expired: Array[ActiveStatusEffect] = []
	var remaining: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect == null:
			continue
		if effect.duration_unit == &"rounds":
			effect.remaining_duration -= 1
			if effect.remaining_duration <= 0:
				effect.remaining_duration = 0
				expired.append(effect)
				continue
		remaining.append(effect)
	if not expired.is_empty():
		effects.assign(remaining)
		_finalize_removed(state, content, handle, expired, &"expire", rng, events)


func tick_exploration_minutes(state: GameState, content: RealmzContent, elapsed_minutes: int, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if state == null or content == null or elapsed_minutes <= 0:
		return
	for character: CharacterState in state.party.characters():
		_tick_minutes_for_actor(state, content, "char:" + character.id, character.active_effects, elapsed_minutes, rng, events)
	for ally: MonsterState in state.party.allies():
		_tick_minutes_for_actor(state, content, "mon:" + ally.id, ally.active_effects, elapsed_minutes, rng, events)


func _tick_minutes_for_actor(state: GameState, content: RealmzContent, actor_handle: String, effects: Array[ActiveStatusEffect], elapsed_minutes: int, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if effects.is_empty():
		return
	var expired: Array[ActiveStatusEffect] = []
	var remaining: Array[ActiveStatusEffect] = []
	var ticked: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect == null:
			continue
		if effect.duration_unit == &"minutes":
			effect.remaining_duration -= elapsed_minutes
			if effect.remaining_duration <= 0:
				effect.remaining_duration = 0
				expired.append(effect)
				continue
			ticked.append(effect)
		remaining.append(effect)
	effects.assign(remaining)
	if _hooks != null and _hooks.is_active():
		for effect: ActiveStatusEffect in _sorted_effects(ticked):
			var definition := _resolve_definition(effect, content.status_effects)
			if definition != null:
				_hooks.on_effect_lifecycle(state, content, "onTimeTick", actor_handle, effect, definition, rng, events)
	if not expired.is_empty():
		_finalize_removed(state, content, actor_handle, expired, &"expire", rng, events)


func _remove_combat_only(state: GameState, content: RealmzContent, actor_handle: String, effects: Array[ActiveStatusEffect], rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if effects.is_empty():
		return
	var removed: Array[ActiveStatusEffect] = []
	var remaining: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect == null:
			continue
		var definition := _resolve_definition(effect, content.status_effects)
		if definition != null and definition.combat_only:
			removed.append(effect)
		else:
			remaining.append(effect)
	if not removed.is_empty():
		effects.assign(remaining)
		_finalize_removed(state, content, actor_handle, removed, &"expire", rng, events)


func _upsert_effect(state: GameState, effects: Array[ActiveStatusEffect], definition: StatusEffectDefinition, duration: int, intensity: int, source_actor_id: String) -> ActiveStatusEffect:
	var matching: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect != null and effect.definition_id == definition.id:
			matching.append(effect)
	if not matching.is_empty() and definition.stack_mode != &"independent":
		var existing: ActiveStatusEffect = matching[0]
		existing.remaining_duration = maxi(existing.remaining_duration, duration)
		existing.source_actor_id = source_actor_id
		existing.definition = definition
		if definition.stack_mode == &"add-stacks":
			existing.stacks = mini(definition.max_stacks, existing.stacks + 1)
			existing.intensity = maxi(existing.intensity, intensity)
		elif definition.stack_mode == &"max-intensity":
			existing.intensity = maxi(existing.intensity, intensity)
		else:
			existing.intensity = intensity
		return existing
	if definition.stack_mode == &"independent" and matching.size() >= definition.max_stacks:
		var oldest: ActiveStatusEffect = matching[0]
		oldest.remaining_duration = maxi(oldest.remaining_duration, duration)
		oldest.intensity = intensity
		oldest.source_actor_id = source_actor_id
		return oldest
	if effects.size() >= ActiveStatusEffect.MAX_ACTIVE_EFFECTS:
		return null
	var sequence := state.next_effect_sequence()
	var created := ActiveStatusEffect.new("eff:%d" % sequence, definition.id, sequence, duration, definition.duration_unit, definition)
	created.source_actor_id = source_actor_id
	created.stacks = 1
	created.intensity = intensity
	effects.append(created)
	return created


func _finalize_removed(state: GameState, content: RealmzContent, actor_handle: String, removed: Array[ActiveStatusEffect], reason: StringName, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	var hook_key := "onDispel" if reason == &"dispel" else "onExpire"
	var event_kind := &"status_effect_dispelled" if reason == &"dispel" else &"status_effect_expired"
	for effect: ActiveStatusEffect in _sorted_effects(removed):
		events.append(DomainEvent.new(event_kind, {"actor": actor_handle, "instanceId": effect.instance_id, "definitionId": effect.definition_id}))
		var definition := _resolve_definition(effect, content.status_effects)
		if definition != null and _hooks != null and _hooks.is_active():
			_hooks.on_effect_lifecycle(state, content, hook_key, actor_handle, effect, definition, rng, events)


static func _sorted_effects(effects: Array[ActiveStatusEffect]) -> Array[ActiveStatusEffect]:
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
	return ordered


static func _resolve_definition(effect: ActiveStatusEffect, definitions: Dictionary) -> StatusEffectDefinition:
	if effect == null:
		return null
	if effect.definition != null:
		return effect.definition
	var candidate: Variant = definitions.get(effect.definition_id)
	if candidate is StatusEffectDefinition:
		var resolved: StatusEffectDefinition = candidate
		return resolved
	return null


static func _actor_effects(state: GameState, actor_handle: String) -> Variant:
	if actor_handle.begins_with("character:") or actor_handle.begins_with("char:"):
		var char_id := actor_handle.trim_prefix("character:") if actor_handle.begins_with("character:") else actor_handle.trim_prefix("char:")
		var character := state.party.character_by_id(char_id)
		return character.active_effects if character != null else null
	if actor_handle.begins_with("mon:"):
		var monster_id := actor_handle.trim_prefix("mon:")
		if state.combat != null:
			var combat_monster := state.combat.roster.monster_by_id(monster_id)
			if combat_monster != null:
				return combat_monster.active_effects
		for ally: MonsterState in state.party.allies():
			if ally.id == monster_id:
				return ally.active_effects
	if actor_handle.begins_with("comp:"):
		var companion := state.party.companion_by_id(actor_handle)
		if companion == null or companion.monster_state == null:
			return null
		if companion.active_on_battlefield and state.combat != null:
			var live := state.combat.roster.monster_by_id(companion.battlefield_instance_id)
			if live != null:
				return live.active_effects
		return companion.monster_state.active_effects
	return null


static func _find_owner(state: GameState, instance_id: String) -> Dictionary:
	if state == null or instance_id.is_empty():
		return {}
	for character: CharacterState in state.party.characters():
		for effect: ActiveStatusEffect in character.active_effects:
			if effect != null and effect.instance_id == instance_id:
				return {"actor": "char:" + character.id, "effects": character.active_effects, "effect": effect}
	for ally: MonsterState in state.party.allies():
		for effect: ActiveStatusEffect in ally.active_effects:
			if effect != null and effect.instance_id == instance_id:
				return {"actor": "mon:" + ally.id, "effects": ally.active_effects, "effect": effect}
	if state.combat != null:
		for monster: MonsterState in state.combat.roster.monsters():
			for effect: ActiveStatusEffect in monster.active_effects:
				if effect != null and effect.instance_id == instance_id:
					return {"actor": "mon:" + monster.id, "effects": monster.active_effects, "effect": effect}
	for companion: CompanionRecord in state.party.reserve_companions:
		if companion == null or companion.active_on_battlefield or companion.monster_state == null:
			continue
		for effect: ActiveStatusEffect in companion.monster_state.active_effects:
			if effect != null and effect.instance_id == instance_id:
				return {"actor": companion.companion_id, "effects": companion.monster_state.active_effects, "effect": effect}
	return {}
