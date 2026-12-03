## Validates detached game state before a restored playthrough can be committed.

class_name SessionRestoreStateValidator
extends RefCounted

static func selected_character_rules_are_valid(content: RealmzContent, state: GameState) -> bool:
	var characters := state.party.characters()
	if state.character_draft != null and state.character_draft.generated_character != null:
		characters.append(state.character_draft.generated_character)
	for character: CharacterState in characters:
		if content.characters.race_by_id(character.race_id) == null or content.characters.caste_by_id(character.caste_id) == null:
			return false
	return true


static func combat_macro_sources_are_valid(content: RealmzContent, state: GameState) -> bool:
	if state.combat == null: return true
	var combat := state.combat
	var requests := combat.death_macros.facts()
	var pending := combat.pending_operations.death_macro
	if pending != null: requests.append(pending)
	var monsters := combat.roster.monsters()
	for request: CombatDeathMacroRequest in requests:
		if request.macro_id == 0: continue
		var definition := content.combat.monster_by_id(request.definition_id)
		var source := request.source
		if definition == null or definition.classic_id != request.classic_monster_id or definition.death_macro != request.macro_id or definition.classic_name_id != source.native_name_id: return false
		if not source.available or source.monster_index >= monsters.size() or monsters[source.monster_index].id != request.combatant_id: return false
	return true


static func normalize_age_groups(state: GameState, content: RealmzContent, rules: RealmzRules) -> void:
	for character: CharacterState in state.party.characters():
		var race := content.characters.race_by_id(character.race_id)
		var caste := content.characters.caste_by_id(character.caste_id)
		if race != null and caste != null:
			rules.characters.ensure_age_group(character, race, caste)


static func party_inventory_is_valid(content: RealmzContent, state: GameState, rules: RealmzRules) -> bool:
	if content == null or state == null or rules == null:
		return false
	var definitions := content.items.definitions()
	for character: CharacterState in state.party.characters():
		if rules.inventory.calculated_load(character, definitions) != character.carried_load:
			return false
		for scroll: SpellScrollState in character.scroll_case():
			if not scroll.is_empty() and content.magic.spell_by_id(scroll.spell_id) == null:
				return false
	return true


static func combat_staged_item_is_valid(content: RealmzContent, state: GameState, rules: RealmzRules) -> bool:
	if not rules.combat_flow.targeting.commitment_is_valid(state, content): return false
	if CombatCastResources.pending(state) != null:
		var preview := CombatCastResources.preview(state)
		return preview != null and party_inventory_is_valid(content, preview, rules) and combat_staged_item_is_valid(content, preview, rules)
	if not _retained_item_powers_are_valid(content, state): return false
	if state.combat == null or state.combat.turns.staged_random_item_instance_id().is_empty():
		return true
	var actor_id := state.combat.turns.active_actor_id()
	var character := state.party.character_by_id(actor_id)
	var instance_id := state.combat.turns.staged_random_item_instance_id()
	if character == null or state.combat.completed or state.combat.turns.staged_random_item_power(actor_id, instance_id) not in range(1, 8):
		return false
	var instance: ItemInstance = null
	for candidate: ItemInstance in character.inventory():
		if candidate.id == instance_id:
			instance = candidate
			break
	var item := content.items.item_by_id(instance.definition_id) if instance != null else null
	var spell := content.magic.spell_by_classic_id(absi(item.special_2)) if item != null else null
	if item == null or spell == null or absi(item.special_1) != 8:
		return false
	var equipment := rules.equipment.combat_equipment(character, content.items.definitions(), content.status_effects)
	if equipment.valid:
		var projectile_instance_id := equipment.missile_weapon_instance_id
		if equipment.missile_ammunition != null and equipment.missile_ammunition.special_2 > 1100:
			projectile_instance_id = equipment.missile_ammunition_instance_id
		if projectile_instance_id == instance_id and state.combat.actor_statuses.character_weapon_mode(actor_id) == &"missile" and rules.combat_flow.actions.projectile_spell_unavailable_reason(spell).is_empty():
			return true
	var caste := content.characters.caste_by_id(character.caste_id)
	var use_probe := rules.inventory.classic_spell_item_probe(character, instance, item, spell, content.characters.race_by_id(character.race_id), caste, true, BardDaggersRule.category(state.adventure_rules, caste, content))
	if not use_probe.allowed or ClassicSpellDispositionRules.combat_item_disposition(spell) != ClassicSpellDispositionRules.DISPOSITION_EXECUTABLE:
		return false
	return true


static func _retained_item_powers_are_valid(content: RealmzContent, state: GameState) -> bool:
	if state.combat == null:
		return true
	var staged_instance := state.combat.turns.staged_random_item_instance_id()
	if state.combat.turns.retained_item_powers.is_empty():
		return not state.adventure_rules.free_targeting_cancellation or staged_instance.is_empty()
	var staged_found := staged_instance.is_empty()
	var character := state.party.character_by_id(state.combat.turns.active_actor_id())
	if not state.adventure_rules.free_targeting_cancellation or character == null or state.combat.completed or state.combat.turns.active_turn == null:
		return false
	var instances := character.inventory()
	instances.append_array(state.combat.dropped_items.items())
	for roll: CombatItemPowerRoll in state.combat.turns.retained_item_powers:
		var item := content.items.item_by_id(roll.definition_id)
		var spell := content.magic.spell_by_classic_id(absi(item.special_2)) if item != null else null
		if item == null or absi(item.special_1) != 8 or spell == null:
			return false
		# A later committed action may destroy/drop the source. Its spent draw
		# remains a tombstone until activation end, never a fabricated item.
		for instance: ItemInstance in instances:
			if instance.id == roll.instance_id and instance.definition_id != roll.definition_id:
				return false
		if staged_instance == roll.instance_id:
			staged_found = true
			if state.combat.turns.active_turn.staged_item_power != roll.power:
				return false
	return staged_found


static func combat_vm_request_is_valid(content: RealmzContent, state: GameState, rng: RealmzRng, rules: RealmzRules, action_state: ScenarioActionState, request: InteractionRequest) -> bool:
	if request == null or request.kind != InteractionRequest.COMBAT:
		return true
	if state.combat == null or state.combat.completed:
		return false
	var expected := RealmzRuntimeApi.new(content, state, rng, action_state, rules).active_combat_request(request.request_id)
	return expected != null and expected.to_data() == request.to_data()


static func party_fast_spells_are_valid(content: RealmzContent, state: GameState) -> bool:
	if content == null or state == null:
		return false
	for character: CharacterState in state.party.characters():
		for binding: FastSpellBindingState in character.fast_spells():
			if binding.is_empty():
				continue
			var spell := content.magic.spell_by_id(binding.spell_id)
			if spell == null or not character.known_spells().has(binding.spell_id) or binding.power < 1 or binding.power > 7 or spell.cost < 0 and binding.power != 1:
				return false
	return true


static func party_appearance_is_valid(content: RealmzContent, state: GameState) -> bool:
	if content == null or state == null:
		return false
	if not content.characters.has_complete_appearance_catalog():
		return true
	for character: CharacterState in state.party.characters():
		if not character.portrait_id.is_empty():
			if not content.characters.appearance_is_available(character.portrait_id, CharacterAppearanceDefinition.PORTRAIT):
				return false
		if not character.combat_icon_id.is_empty():
			if not content.characters.appearance_is_available(character.combat_icon_id, CharacterAppearanceDefinition.COMBAT_ICON):
				return false
	return true


static func shop_state_is_valid(content: RealmzContent, state: GameState) -> bool:
	if content == null or state == null:
		return false
	if not state.location_services.active_shop_id.is_empty() and content.economy.shop_by_id(state.location_services.active_shop_id) == null:
		return false
	for shop_id: Variant in state.location_services.shop_buyback_overrides():
		var shop := content.economy.shop_by_id(str(shop_id))
		if shop == null:
			return false
		var occupied_slots: Dictionary = {}
		for index: int in shop.item_ids().size():
			if state.location_services.shop_quantity(shop, index) > 0: occupied_slots[shop.stock_slot(index)] = true
		for item_id: Variant in state.location_services.shop_buyback_overrides()[shop_id]:
			var item := content.items.item_by_id(str(item_id))
			var slot := state.location_services.shop_buyback_slot(str(shop_id), str(item_id))
			if item == null or slot < 0 or slot > 999 or slot / 200 != item.classic_id / 200 or occupied_slots.has(slot):
				return false
			occupied_slots[slot] = true
	return true


static func location_notes_are_valid(content: RealmzContent, state: GameState) -> bool:
	if content == null or state == null:
		return false
	var counts: Dictionary = {}
	var ordinals: Dictionary = {}
	for note: LocationNoteState in state.world.exploration.location_notes():
		var map := content.world.map_by_id(note.map_id)
		if map == null or map.level_type != note.map_kind or map.level_index != note.level_index or note.native_location_id != LocationNoteState.native_id_for(map.level_index, note.coordinate) or map.topology.cell_at(note.coordinate) == null or note.text.is_empty() or not LocationNoteState.text_is_valid(note.text):
			return false
		var previous_count: int = counts.get(note.map_kind, 0)
		counts[note.map_kind] = previous_count + 1
		var ordinal_key := "%s:%d" % [String(note.map_kind), note.record_ordinal]
		if ordinals.has(ordinal_key):
			return false
		ordinals[ordinal_key] = true
		var note_count: int = counts[note.map_kind]
		if note_count > LocationNoteState.MAX_NOTES_PER_MAP_KIND:
			return false
	return true


static func boat_overlays_are_valid(content: RealmzContent, state: GameState) -> bool:
	if content == null or state == null:
		return false
	for key_value: Variant in state.world.topology.boat_presence_overrides().keys():
		var key := str(key_value)
		var separator := key.rfind(":")
		if separator <= 0:
			return false
		var map := content.world.map_by_id(key.left(separator))
		var components := key.substr(separator + 1).split(",", false, 1)
		if map == null or map.level_type != &"land" or components.size() != 2 or not components[0].is_valid_int() or not components[1].is_valid_int() or map.topology.cell_at(Vector2i(int(components[0]), int(components[1]))) == null:
			return false
	return true


static func journal_messages_are_valid(content: RealmzContent, state: GameState) -> bool:
	for message_id: int in state.scenario_progress.journal_message_ids():
		if not ScenarioProgressState.journal_message_id_is_valid(message_id) or content.scenario_records.message_by_id(message_id) == null:
			return false
	return true


static func acquired_player_maps_are_valid(content: RealmzContent, state: GameState) -> bool:
	if content == null or state == null:
		return false
	for player_map_id: String in state.world.exploration.acquired_map_ids():
		if content.world.player_map_by_id(player_map_id) == null:
			if content.classic_records == null or not player_map_id.begins_with("classic.player-map."): return false
			var native_id := player_map_id.trim_prefix("classic.player-map.")
			if not native_id.is_valid_int() or int(native_id) not in range(20) or str(int(native_id)) != native_id: return false
	return true


static func active_effects_are_valid(content: RealmzContent, state: GameState) -> bool:
	if content == null or state == null:
		return false
	var seen_owners: Dictionary = {}
	for character: CharacterState in state.party.characters():
		if not _bind_actor_effects(content, "char:" + character.id, character.active_effects, seen_owners):
			return false
	if state.character_draft != null and state.character_draft.generated_character != null:
		var draft := state.character_draft.generated_character
		if not _bind_actor_effects(content, "draft:" + draft.id, draft.active_effects, seen_owners):
			return false
	for ally: MonsterState in state.party.allies():
		if not _bind_actor_effects(content, "mon:" + ally.id, ally.active_effects, seen_owners):
			return false
	for companion: CompanionRecord in state.party.reserve_companions:
		if companion != null and companion.monster_state != null and not _bind_actor_effects(content, "comp:" + companion.companion_id, companion.monster_state.active_effects, seen_owners):
			return false
	if state.combat != null:
		for monster: MonsterState in state.combat.roster.monsters():
			var owner_key := ("comp:" + monster.companion_id) if not monster.companion_id.is_empty() else ("mon:" + monster.id)
			if not _bind_actor_effects(content, owner_key, monster.active_effects, seen_owners):
				return false
	return true


static func companions_are_valid(content: RealmzContent, state: GameState) -> bool:
	if content == null or state == null:
		return false
	for ally: MonsterState in state.party.allies():
		if not ally.companion_id.is_empty():
			return false
	var companions := state.party.reserve_companions
	if not companions.is_empty() and not content.has_companions_capability:
		return false
	if companions.size() > CompanionRecord.MAX_COMPANIONS:
		return false
	for companion: CompanionRecord in companions:
		if not _companion_record_is_valid(content, state, companion):
			return false
	if state.combat == null:
		return true
	for monster: MonsterState in state.combat.roster.monsters():
		if monster.companion_id.is_empty():
			continue
		if not content.has_companions_capability:
			return false
		var linked := state.party.companion_by_id(monster.companion_id)
		if linked == null or not linked.active_on_battlefield or linked.battlefield_instance_id != monster.id:
			return false
	return true


static func _companion_record_is_valid(content: RealmzContent, state: GameState, companion: CompanionRecord) -> bool:
	if companion == null or companion.monster_state == null or companion.monster_state.companion_id != companion.companion_id:
		return false
	if content.combat.monster_by_id(companion.monster_state.definition_id) == null:
		return false
	for item_id: String in companion.monster_state.loot_item_ids():
		if not item_id.is_empty() and content.items.item_by_id(item_id) == null:
			return false
	if not companion.active_on_battlefield:
		return companion.battlefield_instance_id.is_empty()
	if companion.fainted or state.combat == null or state.combat.completed:
		return false
	var live := state.combat.roster.monster_by_id(companion.battlefield_instance_id)
	return live != null and live.companion_id == companion.companion_id


static func _bind_actor_effects(content: RealmzContent, owner_key: String, effects: Array[ActiveStatusEffect], seen_owners: Dictionary) -> bool:
	if effects.is_empty():
		return true
	if not content.has_status_effects_capability or effects.size() > ActiveStatusEffect.MAX_ACTIVE_EFFECTS:
		return false
	var local_ids: Dictionary = {}
	for effect: ActiveStatusEffect in effects:
		if effect == null or effect.instance_id.is_empty() or local_ids.has(effect.instance_id):
			return false
		if seen_owners.has(effect.instance_id) and seen_owners[effect.instance_id] != owner_key:
			return false
		local_ids[effect.instance_id] = true
		seen_owners[effect.instance_id] = owner_key
		var def_value: Variant = content.status_effects.get(effect.definition_id, null)
		if not (def_value is StatusEffectDefinition):
			return false
		var definition: StatusEffectDefinition = def_value
		if effect.duration_unit != definition.duration_unit or effect.stacks > definition.max_stacks or not ActiveStatusEffect.payload_is_valid(effect.payload):
			return false
		effect.definition = definition
	return true
