## Coordinates Classic service operations operations for the validated scenario runtime.

class_name ClassicServiceOperations
extends ClassicOpcodeHandler

class ShopStockResolution:
	extends RefCounted

	var kind: StringName
	var index: int
	var item: ItemDefinition
	var quantity: int


	func _init(stock_kind: StringName, stock_index: int, definition: ItemDefinition, available: int) -> void:
		kind = stock_kind
		index = stock_index
		item = definition
		quantity = available


const SHOP_AVAILABLE_SOUND_ID := 30005


var _content: RealmzContent
var _game_state: GameState
var _rng: RealmzRng
var _rules: RealmzRules
var _money: ClassicMoneyTransferSupport
var _banking: ClassicBankingOperations


func _init(content: RealmzContent, game_state: GameState, rng: RealmzRng, rules: RealmzRules) -> void:
	_content = content
	_game_state = game_state
	_rng = rng
	_rules = rules
	_money = ClassicMoneyTransferSupport.new(content, game_state, rules)
	_banking = ClassicBankingOperations.new(game_state, rules, _money)


func opcode_ids() -> Array[int]:
	return [6, 32, 73]


func execute(action: ClassicActionDefinition, request_id: String, context: ScenarioExecutionContext) -> ScenarioRuntimeOperationResult:
	match action.opcode:
		6:
			return _configure_classic_shop(action.operand_id, request_id, context)
		32:
			return _configure_temple(action)
		73:
			return _configure_shop(action, request_id, context)
	return super.execute(action, request_id, context)


func resume(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	match continuation.kind:
		ScenarioRuntimeContinuation.CLASSIC_SHOP:
			return _resume_shop(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_TEMPLE:
			return _resume_temple(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_TEMPLE_EXIT:
			return _resume_temple_exit(continuation, response, request_id)
		ScenarioRuntimeContinuation.CLASSIC_BANKING:
			return _banking.resume(continuation, response, request_id)
	return ScenarioRuntimeOperationResult.failed(&"unknown_interaction_continuation", "Service continuation is unavailable.")


func request_shop_definition(shop: ShopDefinition, request_id: String, accept_ranges: Array[int] = []) -> ScenarioRuntimeOperationResult:
	if _game_state.location_services.bank_available:
		_rules.economy.bank_to_pool(_game_state.party)
	return ScenarioRuntimeOperationResult.waiting(
		shop_request(shop, request_id, accept_ranges),
		ScenarioServiceContinuations.shop(shop.id, accept_ranges),
		[DomainEvent.new(&"shop_opened", {"shopId": shop.id, "acceptRanges": accept_ranges.duplicate(), "bankAvailable": _game_state.location_services.bank_available})]
	)


func request_available_temple(request_id: String) -> ScenarioRuntimeOperationResult:
	if not _game_state.location_services.temple_available:
		return ScenarioRuntimeOperationResult.failed(&"temple_unavailable", "No Classic temple is available at this location.")
	return request_temple_definition(_game_state.location_services.temple_cost_percent, request_id)


func request_temple_definition(cost_percent: int, request_id: String) -> ScenarioRuntimeOperationResult:
	var characters := _game_state.party.characters()
	if characters.is_empty():
		return ScenarioRuntimeOperationResult.failed(&"empty_party", "Temple service requires at least one party member.")
	if _game_state.location_services.bank_available:
		_rules.economy.bank_to_pool(_game_state.party)
	var selected_character_id := characters[0].id
	var continuation := ScenarioServiceContinuations.temple(ScenarioRuntimeContinuation.CLASSIC_TEMPLE, cost_percent, _game_state.location_services.bank_available, selected_character_id)
	return ScenarioRuntimeOperationResult.waiting(temple_request(cost_percent, request_id, selected_character_id), continuation, [
		DomainEvent.new(&"temple_opened", {"costPercent": cost_percent, "bankAvailable": _game_state.location_services.bank_available}),
		DomainEvent.new(&"music_requested", {"musicId": 10, "source": "classic-temple"}),
		DomainEvent.new(&"sound_requested", {"soundId": 10105, "waitForCompletion": false, "source": "classic-temple-entry"}),
	])


func shop_request(shop: ShopDefinition, request_id: String, accept_ranges: Array[int] = []) -> InteractionRequest:
	var party_gold := _rules.economy.available(_game_state.party, WealthState.Kind.GOLD)
	return InteractionRequest.from_payload(request_id, &"shop_action", {
		"shopId": shop.id,
		"inflationPercent": _game_state.location_services.shop_inflation(shop),
		"partyGold": party_gold,
		"identifyPrice": 20,
		"stock": _shop_stock_rows(shop),
		"characters": _shop_character_rows(shop, accept_ranges, party_gold),
		"acceptRanges": accept_ranges.duplicate(),
		"actions": ["buy", "sell", "identify", "pool", "share", "to-pool", "to-character", String(MoneyChangingRules.JEWELRY_TO_GEMS), String(MoneyChangingRules.GEMS_TO_GOLD), String(MoneyChangingRules.GOLD_TO_GEMS), "leave"],
	})


func _shop_stock_rows(shop: ShopDefinition) -> Array[Dictionary]:
	var stock: Array[Dictionary] = []
	var item_ids := shop.item_ids()
	for index: int in item_ids.size():
		var item := _content.items.item_by_id(item_ids[index])
		var quantity := _game_state.location_services.shop_quantity(shop, index)
		if item != null and quantity > 0:
			var slot := shop.stock_slot(index)
			stock.append(_shop_stock_view(item, "base:%d" % slot, slot, quantity, shop))
	var buyback_items := _game_state.location_services.shop_buyback_items(shop.id)
	var buyback_ids: Array = buyback_items.keys()
	buyback_ids.sort_custom(func(left: String, right: String) -> bool:
		return _game_state.location_services.shop_buyback_slot(shop.id, left) < _game_state.location_services.shop_buyback_slot(shop.id, right)
	)
	for item_id: String in buyback_ids:
		var item := _content.items.item_by_id(item_id)
		if item != null:
			var slot := _game_state.location_services.shop_buyback_slot(shop.id, item.id)
			var buyback_quantity: int = buyback_items[item_id]
			stock.append(_shop_stock_view(item, "buyback:%s" % item.id, slot, buyback_quantity, shop))
	stock.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		var left_index: int = left["index"]
		var right_index: int = right["index"]
		return left_index < right_index
	)
	return stock


func _shop_character_rows(shop: ShopDefinition, accept_ranges: Array[int], party_gold: int) -> Array[Dictionary]:
	var characters: Array[Dictionary] = []
	for character: CharacterState in _game_state.party.characters():
		characters.append({"id": character.id, "name": character.name, "portraitId": ActorEffectiveState.character_portrait_id(character, _content.status_effects), "load": character.carried_load, "maximumLoad": character.maximum_load, "inventory": _shop_inventory_rows(character, shop, accept_ranges, party_gold)})
	return characters


func _shop_inventory_rows(character: CharacterState, shop: ShopDefinition, accept_ranges: Array[int], party_gold: int) -> Array[Dictionary]:
	var inventory: Array[Dictionary] = []
	for instance: ItemInstance in character.inventory():
		var definition := _content.items.item_by_id(instance.definition_id)
		if definition != null:
			inventory.append(_shop_inventory_row(instance, definition, shop, accept_ranges, party_gold))
	return inventory


func _shop_inventory_row(instance: ItemInstance, definition: ItemDefinition, shop: ShopDefinition, accept_ranges: Array[int], party_gold: int) -> Dictionary:
	var can_sell := not instance.equipped and shop_accepts_item(definition, accept_ranges)
	var sell_reason := ""
	if instance.equipped:
		sell_reason = "Unequip this item before selling it."
	elif not shop_accepts_item(definition, accept_ranges):
		sell_reason = "This shop does not accept this item."
	var can_identify := not instance.identified and party_gold >= 20
	var identify_reason := ""
	if instance.identified:
		identify_reason = "This item is already identified."
	elif party_gold < 20:
		identify_reason = "Identification costs 20 gold."
	var presentation_definition := InventoryRules.presentation_definition(instance, definition, _content.items)
	var public_view := ItemView.new(instance, definition, presentation_definition, _content)
	var item_view := {
		"instanceId": instance.id,
		"itemId": definition.id,
		"name": public_view.name,
		"identified": instance.identified,
		"equipped": instance.equipped,
		"charges": instance.charges,
		"sellPrice": _rules.economy.shop_sell_price(definition, instance, _game_state.location_services.shop_inflation(shop)),
		"canSell": can_sell,
		"sellReason": sell_reason,
		"canIdentify": can_identify,
		"identifyReason": identify_reason,
		"description": public_view.description,
		"weight": public_view.weight,
		"facts": public_view.facts.map(func(fact: ItemFactView) -> Dictionary: return {"label": fact.label, "value": fact.value}),
	}
	var visible_icon_id := definition.visible_icon_id(instance.identified)
	if visible_icon_id > 0:
		item_view["iconResourceType"] = "cicn"
		item_view["iconId"] = visible_icon_id
	return item_view


func resolve_shop_stock(shop: ShopDefinition, stock_key: String) -> ShopStockResolution:
	if stock_key.begins_with("base:"):
		var slot_text := stock_key.trim_prefix("base:")
		if not slot_text.is_valid_int():
			return null
		var index := shop.stock_index_at_slot(slot_text.to_int())
		var item_ids := shop.item_ids()
		if index < 0 or index >= item_ids.size():
			return null
		return ShopStockResolution.new(&"base", index, _content.items.item_by_id(item_ids[index]), _game_state.location_services.shop_quantity(shop, index))
	if stock_key.begins_with("buyback:"):
		var item_id := stock_key.trim_prefix("buyback:")
		var quantity := _game_state.location_services.shop_buyback_quantity(shop.id, item_id)
		if quantity < 1:
			return null
		return ShopStockResolution.new(&"buyback", -1, _content.items.item_by_id(item_id), quantity)
	return null


func temple_request(cost_percent: int, request_id: String, selected_character_id: String = "") -> InteractionRequest:
	var characters: Array[Dictionary] = []
	for character: CharacterState in _game_state.party.characters():
		var conditions: Array[Dictionary] = []
		for index: int in character.conditions.size():
			if character.conditions.value(index) != 0:
				conditions.append({"index": index, "name": _rules.temple.condition_name(index), "value": character.conditions.value(index)})
				if conditions.size() == 5:
					break
		characters.append({
			"id": character.id,
			"name": character.name,
			"currentHealth": character.current_health,
			"maximumHealth": ActorEffectiveState.character_stat(character, &"maximum_health", _content.status_effects),
			"personalGold": character.money.gold,
			"availableGold": character.money.gold + _game_state.party.pooled_wealth.gold,
			"load": character.carried_load,
			"maximumLoad": character.maximum_load,
			"portraitId": ActorEffectiveState.character_portrait_id(character, _content.status_effects),
			"conditions": conditions,
		})
	return InteractionRequest.from_payload(request_id, InteractionRequest.TEMPLE, {
		"costPercent": cost_percent,
		"characters": characters,
		"services": _rules.temple.service_rows(cost_percent),
		"pooledWealth": _game_state.party.pooled_wealth.to_data(),
		"bankAvailable": _game_state.location_services.bank_available,
		"selectedCharacterId": selected_character_id,
		"actions": ["service", "pool", "share", "leave"],
	})


func _request_shop(classic_shop_id: int, request_id: String, accept_ranges: Array[int] = []) -> ScenarioRuntimeOperationResult:
	var shop := _content.economy.shop_by_classic_id(absi(classic_shop_id))
	if shop == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_shop", "Classic opcode 6 references unavailable shop %d." % classic_shop_id)
	return request_shop_definition(shop, request_id, accept_ranges)


func _configure_classic_shop(classic_shop_id: int, request_id: String, context: ScenarioExecutionContext) -> ScenarioRuntimeOperationResult:
	var shop := _content.economy.shop_by_classic_id(absi(classic_shop_id))
	if shop == null:
		if ClassicCompatibility.source_unavailable(_content, "Data SD", absi(classic_shop_id)):
			return ClassicCompatibility.cancel_interaction(&"unavailable-shop", "Data SD", absi(classic_shop_id), context)
		return ScenarioRuntimeOperationResult.failed(&"unknown_shop", "Classic opcode 6 references unavailable shop %d." % classic_shop_id)
	var accept_ranges: Array[int] = [0, 0, 0, 0]
	if not _game_state.location_services.set_active_shop(shop.id, accept_ranges):
		return ScenarioRuntimeOperationResult.failed(&"invalid_shop_configuration", "Classic opcode 6 shop configuration is invalid.")
	if classic_shop_id < 0:
		return request_shop_definition(shop, request_id, accept_ranges)
	return ScenarioRuntimeOperationResult.completed(shop.id, _shop_available_events(shop.id, accept_ranges))


func _configure_shop(action: ClassicActionDefinition, request_id: String, context: ScenarioExecutionContext) -> ScenarioRuntimeOperationResult:
	if action.extra_code.size() < 5:
		return ScenarioRuntimeOperationResult.failed(&"missing_extra_code", "Classic opcode 73 requires a five-value Extra Code row.")
	var shop := _content.economy.shop_by_classic_id(absi(action.extra_code[0]))
	if shop == null:
		if ClassicCompatibility.source_unavailable(_content, "Data SD", absi(action.extra_code[0])):
			return ClassicCompatibility.cancel_interaction(&"unavailable-shop", "Data SD", absi(action.extra_code[0]), context)
		return ScenarioRuntimeOperationResult.failed(&"unknown_shop", "Classic opcode 73 references unavailable shop %d." % action.extra_code[0])
	var accept_ranges: Array[int] = [action.extra_code[1], action.extra_code[2], action.extra_code[3], action.extra_code[4]]
	if not _game_state.location_services.set_active_shop(shop.id, accept_ranges):
		return ScenarioRuntimeOperationResult.failed(&"invalid_shop_configuration", "Classic opcode 73 shop restrictions are invalid.")
	if action.extra_code[0] < 0:
		return _request_shop(action.extra_code[0], request_id, accept_ranges)
	return ScenarioRuntimeOperationResult.completed(shop.id, _shop_available_events(shop.id, accept_ranges))


func _configure_temple(action: ClassicActionDefinition) -> ScenarioRuntimeOperationResult:
	if not _game_state.location_services.set_active_temple(action.operand_id):
		return ScenarioRuntimeOperationResult.failed(&"invalid_temple_cost", "Classic opcode 32 temple cost is outside signed 16-bit range.")
	return ScenarioRuntimeOperationResult.completed(action.operand_id, [
		DomainEvent.new(&"temple_available", {"costPercent": action.operand_id}),
		DomainEvent.new(&"sound_requested", {"soundId": 10105, "waitForCompletion": false, "source": "classic-temple-offer"}),
	])


func _resume_shop(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var body := response.body as InteractionResponse.ShopBody
	if response.kind != &"shop_action" or body == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Shop response requires an action string.")
	var service := continuation.body as ScenarioServiceContinuationBody
	var shop := _content.economy.shop_by_id(service.shop_id)
	if shop == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_shop", "The pending shop is unavailable.")
	match String(body.action):
		"refresh":
			return _continue_shop(shop, continuation, request_id, [])
		"leave":
			if _game_state.location_services.bank_available:
				_rules.economy.pool_to_bank(_game_state.party)
			return ScenarioRuntimeOperationResult.completed(true, [DomainEvent.new(&"shop_closed", {"shopId": shop.id, "pooledWealthReturnedToBank": _game_state.location_services.bank_available})])
		"buy":
			return _buy_shop_item(shop, continuation, body, request_id)
		"sell":
			return _sell_shop_item(shop, continuation, body, request_id)
		"identify":
			return _identify_shop_item(shop, continuation, body, request_id)
		"pool", "share", "to-pool", "to-character", MoneyChangingRules.JEWELRY_TO_GEMS, MoneyChangingRules.GEMS_TO_GOLD, MoneyChangingRules.GOLD_TO_GEMS:
			return _shop_money_action(shop, continuation, body, request_id)
		_:
			return ScenarioRuntimeOperationResult.rejected(&"unknown_shop_action", "Shop action '%s' is unavailable." % body.action)


func _shop_money_action(shop: ShopDefinition, continuation: ScenarioRuntimeContinuation, body: InteractionResponse.ShopBody, request_id: String) -> ScenarioRuntimeOperationResult:
	var movement_error := _money.movement_context_error()
	if not movement_error.is_empty():
		return ScenarioRuntimeOperationResult.rejected(&"invalid_money_context", movement_error)
	var events: Array[DomainEvent] = []
	match body.action:
		&"pool":
			var probe := _rules.economy.pool_probe(_game_state.party)
			if not probe.allowed:
				return ScenarioRuntimeOperationResult.rejected(&"money_action_unavailable", probe.reason)
			_rules.economy.pool_party_wealth(_game_state.party)
			events.append(DomainEvent.new(&"wealth_pooled", {"source": "classic-shop", "wealth": _game_state.party.pooled_wealth.to_data()}))
			events.append(DomainEvent.new(&"sound_requested", {"soundId": 128, "waitForCompletion": false, "source": "classic-shop-pool"}))
		&"share":
			var probe := _rules.economy.share_probe(_game_state.party)
			if not probe.allowed:
				return ScenarioRuntimeOperationResult.rejected(&"money_action_unavailable", probe.reason)
			_rules.economy.share_pooled_wealth(_game_state.party)
			events.append(DomainEvent.new(&"wealth_shared", {"source": "classic-shop", "remaining": _game_state.party.pooled_wealth.to_data()}))
			events.append(DomainEvent.new(&"sound_requested", {"soundId": 128, "waitForCompletion": false, "source": "classic-shop-share"}))
		&"to-pool", &"to-character":
			if body.character_id.is_empty() or body.denomination.is_empty() or body.amount < 1:
				return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Shop Swap requires character, denomination, and amount.")
			var character := _game_state.party.character_by_id(body.character_id)
			var kind := ClassicMoneyTransferSupport.wealth_kind(body.denomination)
			if character == null or kind < 0:
				return ScenarioRuntimeOperationResult.rejected(&"unknown_money_target", "The selected Shop transfer is unavailable.")
			if body.amount != EconomyRules.transfer_step(kind as WealthState.Kind, _game_state.adventure_rules):
				return ScenarioRuntimeOperationResult.rejected(&"invalid_money_increment", "A Swap step moves the adventure's Money Transfer Speed multiple of five gold or one gem or jewelry.")
			var to_character := body.action == &"to-character"
			var probe := _rules.economy.transfer_probe(_game_state.party, character, kind as WealthState.Kind, body.amount, to_character)
			if not probe.allowed:
				return ScenarioRuntimeOperationResult.rejected(&"money_action_unavailable", probe.reason)
			var transferred := _rules.economy.transfer_pool_to_character(_game_state.party, character, kind as WealthState.Kind, body.amount) if to_character else _rules.economy.transfer_character_to_pool(_game_state.party, character, kind as WealthState.Kind, body.amount)
			if transferred < 1:
				return ScenarioRuntimeOperationResult.failed(&"money_action_unavailable", "The selected Shop transfer is no longer available.")
			events.append(DomainEvent.new(&"wealth_transferred", {"source": "classic-shop", "characterId": character.id, "direction": String(body.action), "kind": body.denomination, "amount": transferred}))
			events.append(DomainEvent.new(&"sound_requested", {"soundId": 10051 if to_character else 663, "waitForCompletion": false, "source": "classic-shop-swap"}))
		MoneyChangingRules.JEWELRY_TO_GEMS, MoneyChangingRules.GEMS_TO_GOLD, MoneyChangingRules.GOLD_TO_GEMS:
			var rate := MoneyChangingRules.rate(body.action)
			if not body.character_id.is_empty() or not MoneyChangingRules.valid_amount(body.action, body.denomination, body.amount):
				return ScenarioRuntimeOperationResult.rejected(&"invalid_money_increment", "The money-changing amount does not match the Castle rate.")
			var probe := MoneyChangingRules.probe(_game_state.party, true, body.action)
			if not probe.allowed:
				return ScenarioRuntimeOperationResult.rejected(&"money_action_unavailable", probe.reason)
			var units := MoneyChangingRules.convert(_game_state.party, true, body.action, body.amount)
			events.append(DomainEvent.new(&"wealth_changed", {"source": "classic-shop", "action": String(body.action), "from": String(rate.source), "spent": rate.source_amount * units, "to": String(rate.result), "received": rate.result_amount * units}))
			events.append(DomainEvent.new(&"sound_requested", {"soundId": 10129, "waitForCompletion": body.action == MoneyChangingRules.JEWELRY_TO_GEMS, "source": "classic-shop-change"}))
	_money.recalculate_party_movement()
	return _continue_shop(shop, continuation, request_id, events)


func _buy_shop_item(shop: ShopDefinition, continuation: ScenarioRuntimeContinuation, body: InteractionResponse.ShopBody, request_id: String) -> ScenarioRuntimeOperationResult:
	if body.character_id.is_empty() or body.stock_key.is_empty():
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Shop buy requires stock identity and characterId.")
	var stock_entry := resolve_shop_stock(shop, body.stock_key)
	if stock_entry == null or stock_entry.quantity < 1:
		return ScenarioRuntimeOperationResult.rejected(&"shop_item_unavailable", "The selected shop item is out of stock.")
	var character := _game_state.party.character_by_id(body.character_id)
	var item := stock_entry.item
	if character == null or item == null or character.inventory().size() >= InventoryRules.MAX_ITEMS or character.carried_load + item.instance_weight(item.initial_charges) > character.maximum_load:
		return ScenarioRuntimeOperationResult.rejected(&"inventory_full", "The selected character cannot carry this item.")
	var price := _rules.economy.shop_buy_price(item, _game_state.location_services.shop_inflation(shop))
	if not _rules.economy.take(_game_state.party, price, WealthState.Kind.GOLD):
		return ScenarioRuntimeOperationResult.rejected(&"insufficient_gold", "The party cannot afford this item.")
	var instance := _rules.inventory.add_item(character, item, _game_state.next_instance_id("shop.item"), true)
	if instance == null:
		_game_state.party.pooled_wealth.gold += price
		return ScenarioRuntimeOperationResult.failed(&"inventory_full", "The item could not be added after purchase validation.")
	if stock_entry.kind == &"base":
		var stock_index := stock_entry.index
		_game_state.location_services.set_shop_quantity(shop, stock_index, _game_state.location_services.shop_quantity(shop, stock_index) - 1)
	else:
		_game_state.location_services.set_shop_buyback_quantity(shop.id, item.id, stock_entry.quantity - 1, _game_state.location_services.shop_buyback_slot(shop.id, item.id))
	return _continue_shop(shop, continuation, request_id, [DomainEvent.new(&"shop_item_bought", {"shopId": shop.id, "itemId": item.id, "instanceId": instance.id, "characterId": character.id, "price": price})])


func _sell_shop_item(shop: ShopDefinition, continuation: ScenarioRuntimeContinuation, body: InteractionResponse.ShopBody, request_id: String) -> ScenarioRuntimeOperationResult:
	if body.character_id.is_empty() or body.instance_id.is_empty():
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Shop sell requires characterId and instanceId.")
	var character := _game_state.party.character_by_id(body.character_id)
	if character == null:
		return ScenarioRuntimeOperationResult.rejected(&"unknown_character", "The shop sale character is unavailable.")
	var instance: ItemInstance = null
	for candidate: ItemInstance in character.inventory():
		if candidate.id == body.instance_id:
			instance = candidate
			break
	if instance == null:
		return ScenarioRuntimeOperationResult.rejected(&"unknown_item_instance", "The sold item instance is unavailable.")
	var item := _content.items.item_by_id(instance.definition_id)
	if item == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_item", "The sold item definition is unavailable.")
	if instance.equipped:
		return ScenarioRuntimeOperationResult.rejected(&"equipped_item", "Unequip this item before selling it.")
	var service := continuation.body as ScenarioServiceContinuationBody
	var accept_ranges: Array[int] = []
	accept_ranges.assign(service.accept_ranges)
	if not ClassicServiceOperations.shop_accepts_item(item, accept_ranges):
		return ScenarioRuntimeOperationResult.rejected(&"shop_rejects_item", "This shop does not accept the selected item.")
	var price := _rules.economy.shop_sell_price(item, instance, _game_state.location_services.shop_inflation(shop))
	if _rules.inventory.remove_item(character, instance.id, item) == null:
		return ScenarioRuntimeOperationResult.failed(&"shop_sale_failed", "The selected item could not be removed.")
	_game_state.party.pooled_wealth.gold += price
	var base_index := _matching_base_stock_index(shop, item.id)
	if base_index >= 0:
		_game_state.location_services.set_shop_quantity(shop, base_index, _game_state.location_services.shop_quantity(shop, base_index) + 1)
	else:
		var buyback_quantity := _game_state.location_services.shop_buyback_quantity(shop.id, item.id)
		var slot := _game_state.location_services.shop_buyback_slot(shop.id, item.id) if buyback_quantity > 0 else _first_empty_shop_slot(shop, item.classic_id)
		if slot >= 0:
			_game_state.location_services.set_shop_buyback_quantity(shop.id, item.id, buyback_quantity + 1, slot)
	return _continue_shop(shop, continuation, request_id, [DomainEvent.new(&"shop_item_sold", {"shopId": shop.id, "itemId": item.id, "instanceId": instance.id, "characterId": character.id, "price": price})])


func _identify_shop_item(shop: ShopDefinition, continuation: ScenarioRuntimeContinuation, body: InteractionResponse.ShopBody, request_id: String) -> ScenarioRuntimeOperationResult:
	if body.character_id.is_empty() or body.instance_id.is_empty():
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Shop identification requires characterId and instanceId.")
	var character := _game_state.party.character_by_id(body.character_id)
	if character == null:
		return ScenarioRuntimeOperationResult.rejected(&"unknown_character", "The identification character is unavailable.")
	var instance: ItemInstance = null
	for candidate: ItemInstance in character.inventory():
		if candidate.id == body.instance_id:
			instance = candidate
			break
	if instance == null:
		return ScenarioRuntimeOperationResult.rejected(&"unknown_item_instance", "The identification item is unavailable.")
	if instance.identified:
		return ScenarioRuntimeOperationResult.rejected(&"already_identified", "This item is already identified.")
	if not _rules.economy.take(_game_state.party, 20, WealthState.Kind.GOLD):
		return ScenarioRuntimeOperationResult.rejected(&"insufficient_gold", "Identification costs 20 gold.")
	instance.identified = true
	return _continue_shop(shop, continuation, request_id, [
		DomainEvent.new(&"item_identified", {"shopId": shop.id, "instanceId": instance.id, "characterId": character.id, "price": 20, "source": "classic-shop"}),
		DomainEvent.new(&"sound_requested", {"soundId": 683, "waitForCompletion": false, "source": "classic-shop-identify"}),
	])


func _continue_shop(shop: ShopDefinition, continuation: ScenarioRuntimeContinuation, request_id: String, events: Array[DomainEvent]) -> ScenarioRuntimeOperationResult:
	var service := continuation.body as ScenarioServiceContinuationBody
	var ranges: Array[int] = []
	ranges.assign(service.accept_ranges)
	return ScenarioRuntimeOperationResult.waiting(shop_request(shop, request_id, ranges), continuation, events)


func _resume_temple(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var body := response.body as InteractionResponse.TempleBody
	if response.kind != InteractionRequest.TEMPLE or body == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Temple response requires an action.")
	var operation := String(body.action)
	var service := continuation.body as ScenarioServiceContinuationBody
	var cost_percent := service.cost_percent
	var selected_character_id := service.selected_character_id
	if not body.character_id.is_empty():
		if _game_state.party.character_by_id(body.character_id) == null:
			return ScenarioRuntimeOperationResult.rejected(&"unknown_character", "The selected temple character is unavailable.")
		selected_character_id = body.character_id
	var next_continuation := ScenarioServiceContinuations.temple(ScenarioRuntimeContinuation.CLASSIC_TEMPLE, cost_percent, service.bank_available, selected_character_id)
	match operation:
		"leave":
			if service.bank_available:
				_rules.economy.pool_to_bank(_game_state.party)
				return ScenarioRuntimeOperationResult.completed(true, [DomainEvent.new(&"temple_closed", {"pooledWealthReturnedToBank": true})])
			if _has_pooled_wealth():
				var prompt := "Pooled wealth remains. Return to the temple to distribute it before leaving?"
				var request := InteractionRequest.yes_no(request_id, prompt, "Return", "Leave it behind")
				return ScenarioRuntimeOperationResult.waiting(request, ScenarioServiceContinuations.temple(ScenarioRuntimeContinuation.CLASSIC_TEMPLE_EXIT, cost_percent, false, selected_character_id))
			return ScenarioRuntimeOperationResult.completed(true, [DomainEvent.new(&"temple_closed", {"pooledWealthReturnedToBank": false})])
		"pool":
			var movement_error := _money.movement_context_error()
			if not movement_error.is_empty():
				return ScenarioRuntimeOperationResult.rejected(&"invalid_money_context", movement_error)
			var pool_probe := _rules.economy.pool_probe(_game_state.party)
			if not pool_probe.allowed:
				return ScenarioRuntimeOperationResult.rejected(&"money_action_unavailable", pool_probe.reason)
			_rules.economy.pool_party_wealth(_game_state.party)
			_money.recalculate_party_movement()
			return ScenarioRuntimeOperationResult.waiting(temple_request(cost_percent, request_id, selected_character_id), next_continuation, [
				DomainEvent.new(&"wealth_pooled", {"source": "classic-temple"}),
				DomainEvent.new(&"sound_requested", {"soundId": 128, "waitForCompletion": false, "source": "classic-temple-pool"}),
			])
		"share":
			var movement_error := _money.movement_context_error()
			if not movement_error.is_empty():
				return ScenarioRuntimeOperationResult.rejected(&"invalid_money_context", movement_error)
			var share_probe := _rules.economy.share_probe(_game_state.party)
			if not share_probe.allowed:
				return ScenarioRuntimeOperationResult.rejected(&"money_action_unavailable", share_probe.reason)
			_rules.economy.share_pooled_wealth(_game_state.party)
			_money.recalculate_party_movement()
			return ScenarioRuntimeOperationResult.waiting(temple_request(cost_percent, request_id, selected_character_id), next_continuation, [
				DomainEvent.new(&"wealth_shared", {"source": "classic-temple", "remaining": _game_state.party.pooled_wealth.to_data()}),
				DomainEvent.new(&"sound_requested", {"soundId": 128, "waitForCompletion": false, "source": "classic-temple-share"}),
			])
		"service":
			return _apply_temple_service(next_continuation, body, request_id)
	return ScenarioRuntimeOperationResult.rejected(&"unknown_temple_action", "Temple action '%s' is unavailable." % operation)


func _apply_temple_service(continuation: ScenarioRuntimeContinuation, body: InteractionResponse.TempleBody, request_id: String) -> ScenarioRuntimeOperationResult:
	if body.character_id.is_empty() or body.service_id.is_empty():
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Temple service requires characterId and serviceId.")
	var character := _game_state.party.character_by_id(body.character_id)
	var service_id := StringName(body.service_id)
	if character == null:
		return ScenarioRuntimeOperationResult.rejected(&"unknown_character", "Temple service target is unavailable.")
	if not TempleRules.SERVICE_IDS.has(service_id):
		return ScenarioRuntimeOperationResult.rejected(&"unknown_temple_service", "Temple service '%s' is unavailable." % service_id)
	var service := continuation.body as ScenarioServiceContinuationBody
	var cost := _rules.temple.service_cost(service_id, service.cost_percent)
	var next_continuation := ScenarioServiceContinuations.temple(ScenarioRuntimeContinuation.CLASSIC_TEMPLE, service.cost_percent, service.bank_available, character.id)
	var events: Array[DomainEvent] = [DomainEvent.new(&"sound_requested", {"soundId": 10129, "waitForCompletion": false, "source": "classic-temple-service"})]
	if cost > _game_state.party.pooled_wealth.gold + character.money.gold:
		events.append(DomainEvent.new(&"temple_service_rejected", {"serviceId": String(service_id), "characterId": character.id, "cost": cost, "reason": "insufficient_gold"}))
		return ScenarioRuntimeOperationResult.waiting(temple_request(service.cost_percent, request_id, character.id), next_continuation, events)
	if not _rules.economy.take_from_pool_and_character(_game_state.party, character, cost, WealthState.Kind.GOLD):
		return ScenarioRuntimeOperationResult.failed(&"temple_payment_failed", "Temple payment could not be committed after affordability validation.")
	var result := _rules.temple.apply_service(character, service_id, _rng, _content.items.definitions(), _content.characters.race_by_id(character.race_id), _game_state.party.conditions)
	if result == null:
		return ScenarioRuntimeOperationResult.failed(&"unknown_temple_service", "Temple service '%s' is unavailable." % service_id)
	events.append(DomainEvent.new(&"temple_service_completed", result.to_event_data(character.id, cost)))
	return ScenarioRuntimeOperationResult.waiting(temple_request(service.cost_percent, request_id, character.id), next_continuation, events)


func _resume_temple_exit(continuation: ScenarioRuntimeContinuation, response: InteractionResponse, request_id: String) -> ScenarioRuntimeOperationResult:
	var body := response.body as InteractionResponse.YesNoBody
	if response.kind != InteractionRequest.YES_NO or body == null:
		return ScenarioRuntimeOperationResult.rejected(&"invalid_interaction_response", "Temple exit requires a yes/no response.")
	if body.accepted:
		var service := continuation.body as ScenarioServiceContinuationBody
		return ScenarioRuntimeOperationResult.waiting(
			temple_request(service.cost_percent, request_id, service.selected_character_id),
			ScenarioServiceContinuations.temple(ScenarioRuntimeContinuation.CLASSIC_TEMPLE, service.cost_percent, false, service.selected_character_id),
			[DomainEvent.new(&"temple_exit_cancelled", {"reason": "pooled_wealth"})]
		)
	var discarded := _game_state.party.pooled_wealth.to_data()
	_game_state.party.pooled_wealth = WealthState.new()
	return ScenarioRuntimeOperationResult.completed(true, [
		DomainEvent.new(&"pooled_wealth_discarded", {"source": "classic-temple-exit", "wealth": discarded}),
		DomainEvent.new(&"temple_closed", {"pooledWealthReturnedToBank": false}),
	])


func _has_pooled_wealth() -> bool:
	return _game_state.party.pooled_wealth.gold != 0 or _game_state.party.pooled_wealth.gems != 0 or _game_state.party.pooled_wealth.jewelry != 0


func request_banking(request_id: String) -> ScenarioRuntimeOperationResult:
	return _banking.request(request_id)


func _shop_stock_view(item: ItemDefinition, stock_key: String, stock_index: int, quantity: int, shop: ShopDefinition) -> Dictionary:
	var price := _rules.economy.shop_buy_price(item, _game_state.location_services.shop_inflation(shop))
	var public_view := ItemView.new(ItemInstance.new("shop.preview", item.id, item.initial_charges, false, true), item, item, _content)
	var result := {
		"stockKey": stock_key,
		"index": stock_index,
		"itemId": item.id,
		"name": item.name,
		"quantity": quantity,
		"buyPrice": price,
		"canBuy": quantity > 0 and _rules.economy.available(_game_state.party, WealthState.Kind.GOLD) >= price,
		"buyReason": "Out of stock." if quantity < 1 else "The party cannot afford this item." if _rules.economy.available(_game_state.party, WealthState.Kind.GOLD) < price else "",
		"category": String(_shop_category(stock_index)),
		"description": public_view.description,
		"weight": public_view.weight,
		"facts": public_view.facts.map(func(fact: ItemFactView) -> Dictionary: return {"label": fact.label, "value": fact.value}),
	}
	var visible_icon_id := item.visible_icon_id(true)
	if visible_icon_id > 0:
		result["iconResourceType"] = "cicn"
		result["iconId"] = visible_icon_id
	return result


func _shop_available_events(shop_id: String, accept_ranges: Array[int]) -> Array[DomainEvent]:
	return [
		DomainEvent.new(&"shop_available", {"shopId": shop_id, "acceptRanges": accept_ranges}),
		DomainEvent.new(&"sound_requested", {"soundId": SHOP_AVAILABLE_SOUND_ID, "waitForCompletion": false, "stopExisting": true, "source": "classic-shop-offer"}),
	]


func _matching_base_stock_index(shop: ShopDefinition, item_id: String) -> int:
	var item_ids := shop.item_ids()
	for index: int in item_ids.size():
		if item_ids[index] == item_id and _game_state.location_services.shop_quantity(shop, index) > 0:
			return index
	return -1


func _first_empty_shop_slot(shop: ShopDefinition, classic_item_id: int) -> int:
	var start := (classic_item_id / 200) * 200
	if start < 0 or start > 800:
		return -1
	var occupied: Dictionary = {}
	for index: int in shop.item_ids().size():
		if _game_state.location_services.shop_quantity(shop, index) > 0: occupied[shop.stock_slot(index)] = true
	for item_id: String in _game_state.location_services.shop_buyback_items(shop.id): occupied[_game_state.location_services.shop_buyback_slot(shop.id, item_id)] = true
	for slot: int in range(start, start + 200):
		if not occupied.has(slot): return slot
	return -1


static func _shop_category(stock_index: int) -> StringName:
	if stock_index < 0:
		return &""
	match stock_index / 200:
		0: return &"weapons"
		1: return &"armor"
		2: return &"limb_armor"
		3: return &"magic"
		4: return &"supplies"
	return &""


static func shop_accepts_item(item: ItemDefinition, accept_ranges: Array[int]) -> bool:
	if item == null or accept_ranges.is_empty():
		return accept_ranges.is_empty()
	if accept_ranges.size() != 4:
		return false
	var has_active_range := false
	for low_index: int in [0, 2]:
		if accept_ranges[low_index] == 0:
			continue
		has_active_range = true
		if accept_ranges[low_index] <= item.classic_id and item.classic_id <= accept_ranges[low_index + 1]:
			return true
	return not has_active_range
