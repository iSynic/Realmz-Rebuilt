## Owns persistent companion summoning, dismissal, KO writeback, and battle-end sync.

class_name CombatCompanionLifecycle
extends RefCounted

var _context: CombatContext


func _init(context: CombatContext) -> void:
	_context = context


func summon_companion(state: GameState, content: RealmzContent, companion_id: String, coordinate: Vector2i, events: Array[DomainEvent]) -> bool:
	if state == null or content == null or not content.has_companions_capability:
		return false
	if state.combat == null or state.combat.completed or state.combat.battlefield == null:
		return false
	var companion := state.party.companion_by_id(companion_id)
	if companion == null or companion.fainted or companion.active_on_battlefield or companion.monster_state == null or companion.monster_state.current_health <= 0:
		return false
	if state.combat.roster.monsters().size() >= CombatFlowSummoning.MAX_MONSTERS:
		return false
	var definition := content.combat.monster_by_id(companion.monster_state.definition_id)
	var battlefield := state.combat.battlefield
	var map := content.world.map_by_id(battlefield.map_id)
	var terrain_set := content.world.battle_terrain_set_for_map(map, state.world) if map != null else null
	if definition == null or terrain_set == null:
		return false
	if not _context.battlefield.monster_footprint_is_open(battlefield, terrain_set, coordinate, definition.size):
		return false
	var instance := _build_battlefield_instance(state, content, companion)
	if instance == null:
		return false
	if not battlefield.actors.place_monster(instance.id, coordinate, definition.size):
		return false
	if not state.combat.roster.add_monster(instance):
		battlefield.actors.remove_monster(instance.id, false)
		return false
	state.combat.append_turn_actor(instance.id)
	state.combat.reconcile_classic_counters(state.party)
	companion.active_on_battlefield = true
	companion.battlefield_instance_id = instance.id
	events.append(DomainEvent.new(&"companion_summoned", {"companionId": companion.companion_id, "instanceId": instance.id, "definitionId": instance.definition_id, "x": coordinate.x, "y": coordinate.y}))
	return true


func dismiss_companion(state: GameState, content: RealmzContent, companion_id: String, rng: RealmzRng, events: Array[DomainEvent]) -> bool:
	if state == null or content == null or state.combat == null or state.combat.completed:
		return false
	var companion := state.party.companion_by_id(companion_id)
	if companion == null or not companion.active_on_battlefield:
		return false
	var live := state.combat.roster.monster_by_id(companion.battlefield_instance_id)
	if live == null:
		companion.active_on_battlefield = false
		companion.battlefield_instance_id = ""
		return false
	if live.current_health <= 0:
		_apply_ko_policy(state, content, companion, live, rng, events)
		return true
	if _context.status_effects != null:
		_context.status_effects.clear_combat_only_for_actor(state, content, "mon:" + live.id, live.active_effects, rng, events)
	_writeback_live_monster(companion, live, content.status_effects)
	state.combat.remove_companion_actor(live.id)
	companion.active_on_battlefield = false
	companion.battlefield_instance_id = ""
	events.append(DomainEvent.new(&"companion_dismissed", {"companionId": companion.companion_id, "currentHealth": companion.monster_state.current_health}))
	return true


func handle_defeated_companions(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent], skip_active_actor: bool = false) -> void:
	if state == null or content == null or state.combat == null:
		return
	var active_id := state.combat.turns.active_actor_id() if skip_active_actor else ""
	for companion: CompanionRecord in state.party.reserve_companions.duplicate():
		if not companion.active_on_battlefield:
			continue
		if not active_id.is_empty() and companion.battlefield_instance_id == active_id:
			continue
		var live := state.combat.roster.monster_by_id(companion.battlefield_instance_id)
		if live != null and live.current_health <= 0:
			_apply_ko_policy(state, content, companion, live, rng, events)


func writeback_all_battle_companions(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	if state == null or content == null or state.combat == null:
		return
	for companion: CompanionRecord in state.party.reserve_companions.duplicate():
		if not companion.active_on_battlefield:
			continue
		var live := state.combat.roster.monster_by_id(companion.battlefield_instance_id)
		if live == null:
			companion.active_on_battlefield = false
			companion.battlefield_instance_id = ""
			continue
		if live.current_health <= 0:
			_apply_ko_policy(state, content, companion, live, rng, events)
			continue
		if _context.status_effects != null:
			_context.status_effects.clear_combat_only_for_actor(state, content, "mon:" + live.id, live.active_effects, rng, events)
		_writeback_live_monster(companion, live, content.status_effects)
		state.combat.remove_companion_actor(live.id)
		companion.active_on_battlefield = false
		companion.battlefield_instance_id = ""
		events.append(DomainEvent.new(&"companion_returned_to_reserve", {"companionId": companion.companion_id, "currentHealth": companion.monster_state.current_health, "experience": companion.experience}))


func _apply_ko_policy(state: GameState, content: RealmzContent, companion: CompanionRecord, live: MonsterState, rng: RealmzRng, events: Array[DomainEvent]) -> void:
	StatusEffectRules.clear_on_death_effects(live.active_effects, content.status_effects)
	if _context.status_effects != null:
		_context.status_effects.clear_combat_only_for_actor(state, content, "mon:" + live.id, live.active_effects, rng, events)
	state.combat.remove_companion_actor(live.id)
	companion.active_on_battlefield = false
	companion.battlefield_instance_id = ""
	if companion.ko_policy == CompanionRecord.KO_PERMANENT_DEATH:
		state.party.reserve_companions.erase(companion)
		events.append(DomainEvent.new(&"companion_lost", {"companionId": companion.companion_id, "definitionId": live.definition_id, "name": companion.display_name()}))
		return
	live.current_health = 0
	_writeback_live_monster(companion, live, content.status_effects)
	companion.fainted = true
	events.append(DomainEvent.new(&"companion_fainted", {"companionId": companion.companion_id, "definitionId": live.definition_id, "name": companion.display_name()}))


static func _build_battlefield_instance(state: GameState, content: RealmzContent, companion: CompanionRecord) -> MonsterState:
	var instance := companion.monster_state.copy()
	if instance == null:
		return null
	instance.id = state.next_instance_id("combat.companion")
	instance.name = companion.display_name()
	instance.summoned = true
	instance.traitor = false
	instance.classic_traitor = 0
	instance.classic_route_id = 0
	instance.companion_id = companion.companion_id
	instance.target_id = ""
	_rebind_effect_definitions(instance.active_effects, content.status_effects)
	return instance


static func _writeback_live_monster(companion: CompanionRecord, live: MonsterState, definitions: Dictionary) -> void:
	var base_name := companion.monster_state.name if companion.monster_state != null else live.name
	var snapshot := live.copy()
	if snapshot == null:
		return
	snapshot.id = companion.companion_id
	snapshot.name = base_name
	snapshot.summoned = true
	snapshot.traitor = false
	snapshot.classic_traitor = 0
	snapshot.classic_route_id = 0
	snapshot.companion_id = companion.companion_id
	snapshot.target_id = ""
	_rebind_effect_definitions(snapshot.active_effects, definitions)
	companion.monster_state = snapshot


static func _rebind_effect_definitions(effects: Array[ActiveStatusEffect], definitions: Dictionary) -> void:
	for effect: ActiveStatusEffect in effects:
		if effect == null:
			continue
		var def_value: Variant = definitions.get(effect.definition_id)
		if def_value is StatusEffectDefinition:
			var resolved_def: StatusEffectDefinition = def_value
			effect.definition = resolved_def
