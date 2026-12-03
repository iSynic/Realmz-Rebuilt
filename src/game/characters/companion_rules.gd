## Owns persistent companion recruitment, release, healing, XP, and transformation rules.

class_name CompanionRules
extends RefCounted

var _monsters: MonsterRules
var _battlefield: BattlefieldRules
var _combat_lifecycle: CombatCompanionLifecycle


func _init(monster_rules: MonsterRules, battlefield_rules: BattlefieldRules, combat_lifecycle: CombatCompanionLifecycle) -> void:
	_monsters = monster_rules
	_battlefield = battlefield_rules
	_combat_lifecycle = combat_lifecycle


func recruit_companion(state: GameState, content: RealmzContent, monster_def_id: String, nickname: String = "", ko_policy: StringName = CompanionRecord.KO_FAINTED_IN_RESERVE, control_mode: StringName = CompanionRecord.CONTROL_TACTICAL_AI, bond_tags: Array[String] = [], rng: RealmzRng = null, events: Array[DomainEvent] = []) -> CompanionRecord:
	if state == null or content == null or not content.has_companions_capability:
		return null
	if state.party.reserve_companions.size() >= CompanionRecord.MAX_COMPANIONS:
		return null
	if nickname.length() > CompanionRecord.MAX_NICKNAME_LENGTH or not CompanionRecord.VALID_KO_POLICIES.has(String(ko_policy)) or not CompanionRecord.VALID_CONTROL_MODES.has(String(control_mode)):
		return null
	var validated_tags: Variant = _validate_bond_tags(bond_tags)
	if validated_tags == null:
		return null
	var definition := _resolve_monster_definition(content, state, monster_def_id)
	if definition == null:
		return null
	var companion_id := "comp:%d" % state.next_effect_sequence()
	var monster := _build_monster_state(definition, companion_id, state, rng)
	if monster == null:
		return null
	var tags: Array[String] = validated_tags
	var record := CompanionRecord.new(companion_id, monster, nickname, maxi(1, monster.hit_dice), 0, tags, {}, control_mode, ko_policy)
	if state.party.companion_by_id(companion_id) != null:
		return null
	state.party.reserve_companions.append(record)
	events.append(DomainEvent.new(&"companion_recruited", {"companionId": companion_id, "definitionId": definition.id, "name": record.display_name()}))
	return record


func release_companion(state: GameState, companion_id: String, events: Array[DomainEvent] = []) -> bool:
	if state == null:
		return false
	var companion := state.party.companion_by_id(companion_id)
	if companion == null or companion.active_on_battlefield:
		return false
	state.party.reserve_companions.erase(companion)
	events.append(DomainEvent.new(&"companion_released", {"companionId": companion_id}))
	return true


func summon_companion(state: GameState, content: RealmzContent, companion_id: String, coordinate: Vector2i, events: Array[DomainEvent] = []) -> bool:
	if _combat_lifecycle == null:
		return false
	return _combat_lifecycle.summon_companion(state, content, companion_id, coordinate, events)


func dismiss_companion(state: GameState, content: RealmzContent, companion_id: String, rng: RealmzRng = null, events: Array[DomainEvent] = []) -> bool:
	if _combat_lifecycle == null:
		return false
	return _combat_lifecycle.dismiss_companion(state, content, companion_id, rng, events)


func companion_hp(state: GameState, companion_id: String) -> int:
	if state == null:
		return -1
	var companion := state.party.companion_by_id(companion_id)
	if companion == null or companion.monster_state == null:
		return -1
	if companion.active_on_battlefield and state.combat != null:
		var live := state.combat.roster.monster_by_id(companion.battlefield_instance_id)
		if live != null:
			return live.current_health
	return companion.monster_state.current_health


func heal_companion(state: GameState, companion_id: String, amount: int, revive: bool = false, events: Array[DomainEvent] = []) -> int:
	if state == null or amount < 0:
		return 0
	var companion := state.party.companion_by_id(companion_id)
	if companion == null or companion.monster_state == null:
		return 0
	if companion.fainted:
		if not revive or amount <= 0:
			return 0
		companion.fainted = false
		var restored := mini(companion.monster_state.maximum_health, amount)
		companion.monster_state.current_health = restored
		events.append(DomainEvent.new(&"companion_revived", {"companionId": companion_id, "health": restored}))
		events.append(DomainEvent.new(&"companion_healed", {"companionId": companion_id, "amount": restored, "health": restored}))
		return restored
	var target := _active_or_reserve_monster(state, companion)
	var before := target.current_health
	target.current_health = mini(target.maximum_health, before + amount)
	var applied := maxi(0, target.current_health - before)
	events.append(DomainEvent.new(&"companion_healed", {"companionId": companion_id, "amount": applied, "health": target.current_health}))
	return applied


func grant_companion_xp(state: GameState, companion_id: String, xp: int, events: Array[DomainEvent] = []) -> int:
	if state == null or xp < 0:
		return -1
	var companion := state.party.companion_by_id(companion_id)
	if companion == null:
		return -1
	companion.experience += xp
	events.append(DomainEvent.new(&"companion_xp_granted", {"companionId": companion_id, "xp": xp, "totalExperience": companion.experience}))
	return companion.experience


func transform_companion(state: GameState, content: RealmzContent, companion_id: String, target_def_id: String, keep_damage_ratio: bool = true, rng: RealmzRng = null, events: Array[DomainEvent] = []) -> bool:
	if state == null or content == null or not content.has_companions_capability:
		return false
	var companion := state.party.companion_by_id(companion_id)
	var target_def := _resolve_monster_definition(content, state, target_def_id)
	if companion == null or companion.monster_state == null or target_def == null:
		return false
	var live: MonsterState = null
	if companion.active_on_battlefield:
		if state.combat == null or state.combat.completed or state.combat.battlefield == null:
			return false
		live = state.combat.roster.monster_by_id(companion.battlefield_instance_id)
		if live == null or not _active_footprint_fits(state, content, live, target_def):
			return false
	var rebuilt := _build_monster_state(target_def, companion.companion_id, state, rng)
	if rebuilt == null:
		return false
	var source := live if live != null else companion.monster_state
	rebuilt.current_health = _transformed_health(source, rebuilt.maximum_health, companion.fainted, keep_damage_ratio)
	rebuilt.conditions = ConditionSet.from_data(source.conditions.to_data(), ConditionSet.CHARACTER_COUNT)
	rebuilt.active_effects = _clone_effects(source.active_effects, content.status_effects)
	companion.monster_state = rebuilt
	if live != null:
		_apply_transform_to_battlefield_instance(state, companion, live, rebuilt, target_def)
	events.append(DomainEvent.new(&"companion_transformed", {"companionId": companion_id, "definitionId": target_def.id, "currentHealth": rebuilt.current_health, "maximumHealth": rebuilt.maximum_health}))
	return true


func _active_footprint_fits(state: GameState, content: RealmzContent, live: MonsterState, target_def: MonsterDefinition) -> bool:
	var battlefield := state.combat.battlefield
	var anchor := battlefield.actors.monster_position(live.id)
	if anchor.x < 0:
		return false
	if battlefield.actors.actor_size(live.id) == target_def.size:
		return true
	var map := content.world.map_by_id(battlefield.map_id)
	var terrain_set := content.world.battle_terrain_set_for_map(map, state.world) if map != null else null
	if terrain_set == null:
		return false
	var occupied: Dictionary = {}
	for actor_id: String in battlefield.actors.actor_ids():
		if actor_id == live.id:
			continue
		for cell: Vector2i in battlefield.actors.actor_footprint(actor_id):
			occupied[cell] = true
	return _battlefield.monster_footprint_is_open(battlefield, terrain_set, anchor, target_def.size, {}, occupied)


static func _apply_transform_to_battlefield_instance(state: GameState, companion: CompanionRecord, live: MonsterState, rebuilt: MonsterState, target_def: MonsterDefinition) -> void:
	live.definition_id = rebuilt.definition_id
	live.name = companion.display_name()
	live.hit_dice = rebuilt.hit_dice
	live.current_health = rebuilt.current_health
	live.maximum_health = rebuilt.maximum_health
	live.agility = rebuilt.agility
	live.armor = rebuilt.armor
	live.magic_resistance = rebuilt.magic_resistance
	live.spell_points = rebuilt.spell_points
	live.maximum_spell_points = rebuilt.maximum_spell_points
	live.icon_id = rebuilt.icon_id
	live.surrender_percent = rebuilt.surrender_percent
	live.weapon_id = rebuilt.weapon_id
	live.set_loot_item_ids(rebuilt.loot_item_ids())
	live.set_loot_magic_detected(rebuilt.loot_magic_detected())
	for index: int in 8:
		live.set_save_value(index, rebuilt.save_value(index))
	var battlefield := state.combat.battlefield
	if battlefield.actors.actor_size(live.id) != target_def.size:
		var anchor := battlefield.actors.monster_position(live.id)
		battlefield.actors.remove_monster(live.id, false)
		battlefield.actors.place_monster(live.id, anchor, target_def.size)


func _build_monster_state(definition: MonsterDefinition, companion_id: String, state: GameState, rng: RealmzRng) -> MonsterState:
	var monster: MonsterState = null
	if rng != null:
		monster = _monsters.build_monster(definition, companion_id, 0, state.difficulty, state.clock.day(), rng)
	else:
		var hp := maxi(1, definition.stamina_bonus + definition.hit_dice * 4)
		monster = MonsterState.new(companion_id, definition.id, definition.name, hp, hp, definition.hit_dice, maxi(1, definition.agility), definition.armor, maxi(0, definition.magic_resistance), definition.spell_points, false, 0)
		monster.icon_id = definition.icon_id
		monster.surrender_percent = definition.surrender_percent
		monster.weapon_id = definition.weapon_id
		for index: int in 8:
			monster.set_save_value(index, definition.save_value(index))
		monster.set_loot_item_ids(definition.item_ids())
	if monster == null:
		return null
	monster.summoned = true
	monster.traitor = false
	monster.classic_traitor = 0
	monster.classic_route_id = 0
	monster.companion_id = companion_id
	return monster


static func _transformed_health(source: MonsterState, new_max: int, fainted: bool, keep_damage_ratio: bool) -> int:
	if fainted:
		return 0
	if not keep_damage_ratio:
		return maxi(1, new_max)
	var old_hp := source.current_health
	if old_hp <= 0:
		return 0
	var scaled := (old_hp * maxi(1, new_max)) / maxi(1, source.maximum_health)
	return clampi(scaled, 1, maxi(1, new_max))


static func _active_or_reserve_monster(state: GameState, companion: CompanionRecord) -> MonsterState:
	if companion.active_on_battlefield and state.combat != null:
		var live := state.combat.roster.monster_by_id(companion.battlefield_instance_id)
		if live != null:
			return live
	return companion.monster_state


static func _resolve_monster_definition(content: RealmzContent, state: GameState, monster_def_id: String) -> MonsterDefinition:
	if monster_def_id.is_empty():
		return null
	var found := content.combat.monster_by_id_for_set(monster_def_id, state.monster_set)
	return found if found != null else content.combat.monster_by_id(monster_def_id)


static func _validate_bond_tags(tags: Array[String]) -> Variant:
	if tags.size() > CompanionRecord.MAX_BOND_TAGS:
		return null
	var result: Array[String] = []
	var seen: Dictionary = {}
	for tag: String in tags:
		if tag.is_empty() or tag.length() > CompanionRecord.MAX_TAG_LENGTH or seen.has(tag):
			return null
		seen[tag] = true
		result.append(tag)
	return result


static func _clone_effects(effects: Array[ActiveStatusEffect], definitions: Dictionary) -> Array[ActiveStatusEffect]:
	var result: Array[ActiveStatusEffect] = []
	for effect: ActiveStatusEffect in effects:
		if effect == null:
			continue
		var cloned := effect.copy()
		var def_value: Variant = definitions.get(cloned.definition_id)
		if def_value is StatusEffectDefinition:
			var resolved_def: StatusEffectDefinition = def_value
			cloned.definition = resolved_def
		result.append(cloned)
	return result
