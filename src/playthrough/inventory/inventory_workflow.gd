## Coordinates carried-item equipment, transfer, split, and join transactions.

class_name InventoryWorkflow
extends RefCounted


static func equip_item(context: SessionWorkflowContext, payload: InventoryIntentPayloads.Action) -> SessionWorkflowResult:
	var character := context.state.party.character_by_id(payload.actor_id)
	var instance := item_instance(character, payload.item_id)
	var definition: ItemDefinition = null if instance == null else context.content.items.item_by_id(instance.definition_id)
	if character == null or instance == null or definition == null:
		return SessionWorkflowResult.failed(&"unknown_item_instance", "The selected character does not carry that item instance.")
	var combat_guard := combat_edit_guard(context, character, "equip")
	if not combat_guard.is_empty():
		return SessionWorkflowResult.failed(&"item_cannot_equip", combat_guard)
	var race := context.content.characters.race_by_id(character.race_id)
	var caste := context.content.characters.caste_by_id(character.caste_id)
	var bard_category := BardDaggersRule.category(context.state.adventure_rules, caste, context.content)
	var check_probe := context.rules.equipment.classic_equip_probe(character, instance, definition, race, caste, context.state.party.characters(), context.content.items.definitions(), bard_category, context.content.status_effects)
	if not check_probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_equip", check_probe.reason)
	var hook_events: Array[DomainEvent] = []
	var hook_error := _run_equip_hook(context, "onEquip", character, definition, hook_events)
	if not hook_error.is_empty():
		return SessionWorkflowResult.failed(&"item_cannot_equip", hook_error)
	var probe := context.rules.equipment.equip_classic(character, instance, definition, race, caste, context.state.party.characters(), context.content.items.definitions(), context.state.party.conditions, bard_category, context.content.status_effects)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_equip", probe.reason)
	invalidate_combat_undo(context)
	var events: Array[DomainEvent] = [DomainEvent.new(&"item_equipped", {"characterId": character.id, "instanceId": instance.id, "itemId": definition.id, "identified": instance.identified})]
	events.append_array(hook_events)
	return SessionWorkflowResult.completed(events)


static func unequip_item(context: SessionWorkflowContext, payload: InventoryIntentPayloads.Action) -> SessionWorkflowResult:
	var character := context.state.party.character_by_id(payload.actor_id)
	var instance := item_instance(character, payload.item_id)
	var definition: ItemDefinition = null if instance == null else context.content.items.item_by_id(instance.definition_id)
	if character == null or instance == null or definition == null:
		return SessionWorkflowResult.failed(&"unknown_item_instance", "The selected character does not carry that item instance.")
	var combat_guard := combat_edit_guard(context, character, "unequip")
	if not combat_guard.is_empty():
		return SessionWorkflowResult.failed(&"item_cannot_unequip", combat_guard)
	var check_probe := context.rules.equipment.classic_unequip_probe(character, instance, definition, context.content.items.definitions(), context.content.status_effects)
	if not check_probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_unequip", check_probe.reason)
	var hook_events: Array[DomainEvent] = []
	var hook_error := _run_equip_hook(context, "onUnequip", character, definition, hook_events)
	if not hook_error.is_empty():
		return SessionWorkflowResult.failed(&"item_cannot_unequip", hook_error)
	var probe := context.rules.equipment.unequip_classic(character, instance, definition, context.content.items.definitions(), context.content.characters.race_by_id(character.race_id), context.state.party.conditions, context.content.status_effects)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_unequip", probe.reason)
	invalidate_combat_undo(context)
	var events: Array[DomainEvent] = [DomainEvent.new(&"item_unequipped", {"characterId": character.id, "instanceId": instance.id, "itemId": definition.id})]
	events.append_array(hook_events)
	return SessionWorkflowResult.completed(events)


static func drop_item(context: SessionWorkflowContext, payload: InventoryIntentPayloads.Action) -> SessionWorkflowResult:
	var character := context.state.party.character_by_id(payload.actor_id)
	var instance := item_instance(character, payload.item_id)
	var definition: ItemDefinition = null if instance == null else context.content.items.item_by_id(instance.definition_id)
	if character == null or instance == null or definition == null:
		return SessionWorkflowResult.failed(&"unknown_item_instance", "The selected character does not carry that item instance.")
	var combat_guard := combat_edit_guard(context, character, "drop")
	if not combat_guard.is_empty():
		return SessionWorkflowResult.failed(&"item_cannot_drop", combat_guard)
	var probe := context.rules.inventory.classic_drop_probe(character, instance)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_drop", probe.reason)
	var removed := context.rules.inventory.remove_item(character, instance.id, definition)
	if removed == null:
		return SessionWorkflowResult.failed(&"item_drop_failed", "The item could not be removed from inventory.")
	invalidate_combat_undo(context)
	return SessionWorkflowResult.completed([
		DomainEvent.new(&"item_dropped", {"characterId": character.id, "instanceId": instance.id, "itemId": definition.id}),
		DomainEvent.new(&"sound_requested", {"soundId": 655, "waitForCompletion": false, "source": "classic-item-drop"}),
	])


static func trade_item(context: SessionWorkflowContext, payload: InventoryIntentPayloads.Action) -> SessionWorkflowResult:
	var source := context.state.party.character_by_id(payload.actor_id)
	var destination := context.state.party.character_by_id(payload.destination_character_id)
	var instance := item_instance(source, payload.item_id)
	var definition: ItemDefinition = null if instance == null else context.content.items.item_by_id(instance.definition_id)
	if source == null or destination == null or instance == null or definition == null:
		return SessionWorkflowResult.failed(&"invalid_item_trade", "Trade requires a carried item and two current party members.")
	if active_combat(context):
		return SessionWorkflowResult.failed(&"item_trade_unavailable", "Trade is unavailable during battle.")
	var probe := trade_item_probe(context, source, destination, instance, definition)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_trade", probe.reason)
	var transferred_scrolls: Array[SpellScrollState] = []
	var destination_scrolls: Array[SpellScrollState] = []
	var source_equipped := instance.equipped
	var hook_events: Array[DomainEvent] = []
	if source_equipped:
		var unequip_check := context.rules.equipment.classic_unequip_probe(source, instance, definition, context.content.items.definitions(), context.content.status_effects)
		if not unequip_check.allowed:
			return SessionWorkflowResult.failed(&"item_cannot_trade", unequip_check.reason)
		var hook_error := _run_equip_hook(context, "onUnequip", source, definition, hook_events)
		if not hook_error.is_empty():
			return SessionWorkflowResult.failed(&"item_cannot_trade", hook_error)
		var unequip_probe := context.rules.equipment.unequip_classic(source, instance, definition, context.content.items.definitions(), context.content.characters.race_by_id(source.race_id), context.state.party.conditions, context.content.status_effects)
		if not unequip_probe.allowed:
			return SessionWorkflowResult.failed(&"item_cannot_trade", unequip_probe.reason)
	if absi(definition.item_type) == 13:
		for scroll: SpellScrollState in source.scroll_case():
			transferred_scrolls.append(SpellScrollState.from_data(scroll.to_data()))
		for scroll: SpellScrollState in destination.scroll_case():
			destination_scrolls.append(SpellScrollState.from_data(scroll.to_data()))
	probe = context.rules.inventory.trade_classic(source, destination, instance, definition)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_trade", probe.reason)
	if not transferred_scrolls.is_empty():
		var empty_scrolls: Array[SpellScrollState] = []
		for _index: int in 5:
			empty_scrolls.append(SpellScrollState.new())
		if not destination.set_scroll_case(transferred_scrolls) or not source.set_scroll_case(empty_scrolls):
			var returned := context.rules.inventory.remove_item(destination, instance.id, definition)
			if returned != null and context.rules.inventory.restore_item(source, returned, definition):
				if source_equipped:
					context.rules.equipment.equip_classic(source, returned, definition, context.content.characters.race_by_id(source.race_id), context.content.characters.caste_by_id(source.caste_id), context.state.party.characters(), context.content.items.definitions(), context.state.party.conditions, BardDaggersRule.category(context.state.adventure_rules, context.content.characters.caste_by_id(source.caste_id), context.content))
			source.set_scroll_case(transferred_scrolls)
			destination.set_scroll_case(destination_scrolls)
			return SessionWorkflowResult.failed(&"scroll_case_transfer_failed", "The scroll case records could not be transferred.")
	return SessionWorkflowResult.completed([DomainEvent.new(&"item_traded", {"fromCharacterId": source.id, "toCharacterId": destination.id, "instanceId": instance.id, "itemId": definition.id, "scrollsTransferred": transferred_scrolls.size()})])


static func trade_item_probe(context: SessionWorkflowContext, source: CharacterState, destination: CharacterState, instance: ItemInstance, definition: ItemDefinition) -> InventoryActionProbe:
	var probe := context.rules.inventory.classic_trade_probe(source, destination, instance, definition)
	if not probe.allowed or definition == null or absi(definition.item_type) != 13:
		return probe
	for carried: ItemInstance in destination.inventory():
		var carried_definition := context.content.items.item_by_id(carried.definition_id)
		if carried_definition != null and absi(carried_definition.item_type) == 13:
			return InventoryActionProbe.block("%s already carries a scroll case." % destination.name)
	for scroll: SpellScrollState in destination.scroll_case():
		if not scroll.is_empty():
			return InventoryActionProbe.block("%s already has scrolls assigned to a case." % destination.name)
	return probe


static func split_item(context: SessionWorkflowContext, payload: InventoryIntentPayloads.Action) -> SessionWorkflowResult:
	var character := context.state.party.character_by_id(payload.actor_id)
	var instance := item_instance(character, payload.item_id)
	var definition: ItemDefinition = null if instance == null else context.content.items.item_by_id(instance.definition_id)
	if character == null or instance == null or definition == null:
		return SessionWorkflowResult.failed(&"unknown_item_instance", "The selected character does not carry that item instance.")
	var probe := context.rules.inventory.classic_split_probe(character, instance, definition)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_split", probe.reason)
	var previous_charges := instance.charges
	var new_instance_id := context.state.next_instance_id("inventory.item")
	probe = context.rules.inventory.split_classic(character, instance, definition, new_instance_id)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_split_failed", probe.reason)
	var split_instance := item_instance(character, new_instance_id)
	if split_instance == null:
		return SessionWorkflowResult.failed(&"item_split_failed", "The split item was not created.")
	invalidate_combat_undo(context)
	return SessionWorkflowResult.completed([
		DomainEvent.new(&"item_split", {"characterId": character.id, "instanceId": instance.id, "newInstanceId": split_instance.id, "itemId": definition.id, "previousCharges": previous_charges, "remainingCharges": instance.charges, "splitCharges": split_instance.charges}),
		DomainEvent.new(&"sound_requested", {"soundId": 678, "waitForCompletion": false, "source": "classic-item"}),
	])


static func join_item(context: SessionWorkflowContext, payload: InventoryIntentPayloads.Action) -> SessionWorkflowResult:
	var character := context.state.party.character_by_id(payload.actor_id)
	var instance := item_instance(character, payload.item_id)
	var definition: ItemDefinition = null if instance == null else context.content.items.item_by_id(instance.definition_id)
	if character == null or instance == null or definition == null:
		return SessionWorkflowResult.failed(&"unknown_item_instance", "The selected character does not carry that item instance.")
	var probe := context.rules.inventory.classic_join_probe(character, instance, definition)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_cannot_join", probe.reason)
	var removed_instance_ids: Array[String] = []
	var had_equipped_stack := false
	for carried: ItemInstance in character.inventory():
		if carried.definition_id != instance.definition_id:
			continue
		if carried != instance:
			removed_instance_ids.append(carried.id)
		if carried.equipped:
			had_equipped_stack = true
			if not context.rules.equipment.force_unequip(character, carried, definition, context.content.items.definitions(), context.content.characters.race_by_id(character.race_id), context.state.party.conditions):
				return SessionWorkflowResult.failed(&"item_join_failed", "The equipped stack could not be joined safely.")
	probe = context.rules.inventory.join_classic(character, instance, definition)
	if not probe.allowed:
		return SessionWorkflowResult.failed(&"item_join_failed", probe.reason)
	if had_equipped_stack:
		probe = context.rules.equipment.equip_classic(character, instance, definition, context.content.characters.race_by_id(character.race_id), context.content.characters.caste_by_id(character.caste_id), context.state.party.characters(), context.content.items.definitions(), context.state.party.conditions, BardDaggersRule.category(context.state.adventure_rules, context.content.characters.caste_by_id(character.caste_id), context.content))
		if not probe.allowed:
			return SessionWorkflowResult.failed(&"item_join_failed", probe.reason)
	invalidate_combat_undo(context)
	return SessionWorkflowResult.completed([
		DomainEvent.new(&"item_joined", {"characterId": character.id, "instanceId": instance.id, "removedInstanceIds": removed_instance_ids, "itemId": definition.id, "charges": instance.charges}),
		DomainEvent.new(&"sound_requested", {"soundId": 663, "waitForCompletion": false, "source": "classic-item"}),
	])


static func item_instance(character: CharacterState, instance_id: String) -> ItemInstance:
	if character == null:
		return null
	for item: ItemInstance in character.inventory():
		if item.id == instance_id:
			return item
	return null


static func active_combat(context: SessionWorkflowContext) -> bool:
	return context != null and context.state != null and context.state.combat != null and not context.state.combat.completed


static func combat_edit_guard(context: SessionWorkflowContext, character: CharacterState, operation: String) -> String:
	if not active_combat(context):
		return ""
	var active_id := context.state.combat.turns.active_actor_id()
	if character == null or character.id != active_id:
		return "Only the active character may %s items during battle." % operation
	return ""


static func invalidate_combat_undo(context: SessionWorkflowContext) -> void:
	if active_combat(context):
		context.state.combat.turns.invalidate_undo()


static func _run_equip_hook(context: SessionWorkflowContext, hook_key: String, character: CharacterState, definition: ItemDefinition, events: Array[DomainEvent]) -> String:
	if context.rules.hooks == null or not context.rules.hooks.is_active() or not definition.script_hooks.has(hook_key):
		return ""
	var checkpoint := context.state.to_data()
	var slot := StatusEffectDefinition.slot_for_item_type(definition.item_type)
	var outcome := context.rules.hooks.on_equip_change(context.state, context.content, hook_key, "char:" + character.id, definition, slot, context.rng, events)
	if outcome.get("cancel", false) == true:
		context.state.restore_from_data(checkpoint)
		events.clear()
		var reason_val: Variant = outcome.get("reason", "")
		var reason: String = reason_val if reason_val is String else ""
		return reason if not reason.is_empty() else "Item %s was blocked." % hook_key
	return ""
