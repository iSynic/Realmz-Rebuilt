## Verifies all 22 Phase 2 Safe Exploration Capabilities, placed AP lifecycle, mid-interaction .r2save v10, UI, and static admission gates.

extends SceneTree

const FIXTURE_PATH: String = "res://tests/fixtures/packages/realmz2-synthetic-fixture.realmz2"
const CAMPAIGN_ID: String = "realmz2-synthetic-fixture"
const PREFIX: String = "scenario.realmz2-synthetic-fixture."
const FIELD_MAP_ID: String = PREFIX + "map.p2_field"
const SHRINE_MAP_ID: String = PREFIX + "map.p2_shrine"
const SHOP_ID: String = PREFIX + "shop.p2_outpost"
const ITEM_KEY_ID: String = PREFIX + "item.p2_relic_key"

var _failures: Array[String] = []
var _completed_checks: int = 0


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _encode_snapshot(snap: SessionSnapshot) -> Dictionary:
	var envelope := SaveEnvelope.from_snapshot(snap)
	return {} if envelope == null else envelope.to_data()


func _restore_from_wire(content: RealmzContent, wire: Dictionary) -> GameSession:
	var parsed: Variant = JSON.parse_string(JSON.stringify(wire))
	var restored_env := SaveEnvelope.from_data(parsed)
	_check(restored_env != null, "SaveEnvelope.from_data must accept serialized Phase 2 save v10.")
	if restored_env == null:
		return null
	var next_session := GameSession.new()
	var res := next_session.restore(content, restored_env)
	_check(res.state != SessionStep.State.FAILED, "GameSession.restore must accept Phase 2 save v10: %s" % res.error_message)
	return next_session


func _state_val(session: GameSession, action_slug: String, key: String, fallback: Variant = null) -> Variant:
	var owner := "" if action_slug.is_empty() else PREFIX + "action." + action_slug
	return session._context.runtime_api.read_action_state("campaign", "", key, fallback, owner)


func _state_int(session: GameSession, action_slug: String, key: String, fallback: int = -9999) -> int:
	var val: Variant = _state_val(session, action_slug, key, fallback)
	if val is int:
		var num: int = val
		return num
	return fallback


func _state_bool(session: GameSession, action_slug: String, key: String, fallback: bool = false) -> bool:
	var val: Variant = _state_val(session, action_slug, key, fallback)
	if val is bool:
		var flag: bool = val
		return flag
	return fallback


func _state_str(session: GameSession, action_slug: String, key: String, fallback: String = "") -> String:
	var val: Variant = _state_val(session, action_slug, key, fallback)
	if val is String:
		var text: String = val
		return text
	return fallback


func _has_event(events: Array[DomainEvent], event_kind: StringName, expected_fields: Dictionary = {}) -> bool:
	for event: DomainEvent in events:
		if event.kind != event_kind:
			continue
		var matched := true
		for key_var: Variant in expected_fields.keys():
			var key: String = str(key_var)
			if not event.payload.has(key) or event.payload[key] != expected_fields[key_var]:
				matched = false
				break
		if matched:
			return true
	return false


func _ret_inst(expr: Variant) -> Dictionary:
	return {"kind": "return", "value": expr}


func _set_persist(name: String, expr: Dictionary) -> Dictionary:
	return {"kind": "setValue", "scope": "persistent", "stateScope": "campaign", "ownerId": null, "name": name, "value": expr}


func _op_inst(capability: String, arguments: Dictionary, result_name: Variant) -> Dictionary:
	return {"kind": "operation", "capability": capability, "arguments": arguments, "result": result_name}


func _call_inst(action_id: String, arguments: Dictionary, result_name: Variant) -> Dictionary:
	return {"kind": "callScenarioAction", "actionId": action_id, "arguments": arguments, "result": result_name}


func _var_local(name: String) -> Dictionary:
	return {"kind": "variable", "scope": "local", "stateScope": null, "ownerId": null, "name": name}


func _var_persist(name: String) -> Dictionary:
	return {"kind": "variable", "scope": "persistent", "stateScope": "campaign", "ownerId": null, "name": name}


func _lit(value: Variant) -> Dictionary:
	return {"kind": "literal", "value": value}


func _add_one_persist(name: String) -> Dictionary:
	return _set_persist(name, {
		"kind": "binary",
		"operator": "+",
		"left": _var_persist(name),
		"right": _lit(1),
	})


func _action_record(slug: String, display_name: String, vis: String, contexts: Array[String], caps: Array[String], ret_type: String, instructions: Array[Dictionary]) -> Dictionary:
	return {
		"id": PREFIX + "action." + slug,
		"name": display_name,
		"description": display_name,
		"visibility": vis,
		"category": "exploration",
		"abiVersion": 1,
		"implementationVersion": 1,
		"stateSchemaVersion": 1,
		"parameters": [],
		"returnType": ret_type,
		"allowedContexts": contexts,
		"requiredCapabilities": caps,
		"persistentState": {},
		"backend": "safe",
		"program": {"format": "realmz.safe-bytecode.v1", "instructions": instructions},
	}


func _trigger_program(program_id: String, trigger_id: String, action_slug: String) -> Dictionary:
	return {
		"id": program_id,
		"ownerKind": "trigger",
		"ownerId": trigger_id,
		"instructions": [
			{"kind": "callScenarioAction", "actionId": PREFIX + "action." + action_slug, "arguments": {}, "result": null},
		],
	}


func _xap_program(native_id: int, action_slug: String) -> Dictionary:
	return {
		"id": "xap:%d" % native_id,
		"ownerKind": "extra-action-point",
		"ownerId": "extra-action-point:%d" % native_id,
		"instructions": [
			{"kind": "callScenarioAction", "actionId": PREFIX + "action." + action_slug, "arguments": {}, "result": null},
		],
	}


func _build_map(map_id: String, map_name: String, trigger_cells: Dictionary) -> MapDefinition:
	var cells: Array[MapCell] = []
	for y: int in range(6):
		for x: int in range(6):
			var coord := Vector2i(x, y)
			var cell_id := "%s:%d:%d" % [map_id, x, y]
			var trig_ids: Array[String] = []
			var features: Array[MapFeature] = []
			if trigger_cells.has(coord):
				var trig_id: String = trigger_cells[coord]
				trig_ids.append(trig_id)
				features.append(MapFeature.new(cell_id + ":ap", &"action-point"))
			var edges: Dictionary = {
				&"north": MapEdge.new(&"open", true, false),
				&"south": MapEdge.new(&"open", true, false),
				&"east": MapEdge.new(&"open", true, false),
				&"west": MapEdge.new(&"open", true, false),
			}
			cells.append(MapCell.new(
				cell_id, coord, "classic.terrain.1", true, 1, false,
				true, false, false, false, false, false, 0, 1,
				"land-default", trig_ids, [], edges, features
			))
	return MapDefinition.new(map_id, map_name, &"land", 0, MapTopology.new(6, 6, cells))


func _scenario_action_records() -> Array[Dictionary]:
	var skill_slugs: Array[String] = [
		"sneak_attack", "hide_in_shadows", "resurrection", "major_wound",
		"detect_secret", "acrobatics", "detect_trap", "disable_trap",
		"hear_noise", "force_lock", "move_silently", "pick_lock",
		"pick_pocket", "turn_undead",
	]
	var skill_instructions: Array[Dictionary] = [
		_op_inst("core.party.members", {}, "members"),
		_op_inst("core.character.check-stat", {"actor": _lit("character:pc.hero"), "stat": _lit("brawn"), "dc": _lit(1)}, "stat_pass"),
		_op_inst("core.character.check-stat", {"actor": _lit("character:pc.hero"), "stat": _lit("brawn"), "dc": _lit(999)}, "stat_fail"),
		_set_persist("statPass", _var_local("stat_pass")),
		_set_persist("statFail", _var_local("stat_fail")),
		_op_inst("core.rng.roll", {"sides": _lit(6)}, "d6"),
		_set_persist("rolledD6", _var_local("d6")),
		_op_inst("core.character.check-skill", {"actor": _lit("character:pc.hero"), "skill": _lit("pick_lock"), "dc": _lit(0)}, "skill_pass"),
		_op_inst("core.character.check-skill", {"actor": _lit("character:pc.hero"), "skill": _lit("pick_lock"), "dc": _lit(999)}, "skill_fail"),
		_op_inst("core.character.check-skill", {"actor": _lit("character:pc.hero"), "skill": _lit("detect_secret")}, "skill_default"),
		_set_persist("skillPass", _var_local("skill_pass")),
		_set_persist("skillFail", _var_local("skill_fail")),
		_set_persist("skillDefault", _var_local("skill_default")),
	]
	for slug: String in skill_slugs:
		skill_instructions.append(_op_inst("core.character.check-skill", {"actor": _lit("character:pc.hero"), "skill": _lit(slug), "dc": _lit(1)}, "sk_" + slug))
	skill_instructions.append(_set_persist("allSkillsRan", _lit(true)))
	skill_instructions.append(_ret_inst(null))

	return [
		_action_record("ap_keep", "Keep Placed AP", "public", ["action"], ["core.trigger.keep"], "void", [
			_op_inst("core.trigger.keep", {}, "kept"),
			_set_persist("kept", _var_local("kept")),
			_add_one_persist("fires_keep"),
			_ret_inst(null),
		]),
		_action_record("ap_push_back", "Push Back AP", "public", ["action"], ["core.world.push-back"], "void", [
			_op_inst("core.world.push-back", {}, "pushed"),
			_set_persist("pushed", _var_local("pushed")),
			_add_one_persist("fires_push"),
			_ret_inst(null),
		]),
		_action_record("ap_keep_then_disable", "Keep Then Disable AP", "public", ["action"], ["core.trigger.keep", "core.trigger.disable"], "void", [
			_op_inst("core.trigger.keep", {}, "kept"),
			_op_inst("core.trigger.disable", {}, "dis1"),
			_op_inst("core.trigger.disable", {}, "dis2"),
			_set_persist("kept", _var_local("kept")),
			_set_persist("dis1", _var_local("dis1")),
			_set_persist("dis2", _var_local("dis2")),
			_add_one_persist("fires_dis"),
			_ret_inst(null),
		]),
		_action_record("ap_keep_then_ack", "Keep Then Ack AP", "public", ["action"], ["core.trigger.keep", "core.presentation.acknowledge"], "void", [
			_op_inst("core.trigger.keep", {}, "kept"),
			_op_inst("core.presentation.acknowledge", {"text": _lit("Hold on while we save mid-AP.")}, null),
			_add_one_persist("fires_ack"),
			_ret_inst(null),
		]),
		_action_record("world_mutations", "World Mutations", "public", ["action"], ["core.world.set-tile", "core.world.teleport"], "void", [
			_op_inst("core.world.set-tile", {"x": _lit(4), "y": _lit(4), "tile": _lit(27)}, "set_ok"),
			_op_inst("core.world.set-tile", {"x": _lit(99), "y": _lit(99), "tile": _lit(27)}, "set_oob"),
			_set_persist("setOk", _var_local("set_ok")),
			_set_persist("setOob", _var_local("set_oob")),
			_op_inst("core.world.teleport", {"mapId": _lit(SHRINE_MAP_ID), "x": _lit(3), "y": _lit(2)}, "tp_ok"),
			_set_persist("tpOk", _var_local("tp_ok")),
			_ret_inst(null),
		]),
		_action_record("teleport_invalid", "Invalid Teleport", "public", ["action"], ["core.world.teleport"], "void", [
			_op_inst("core.world.teleport", {"mapId": _lit("missing.map"), "x": _lit(0), "y": _lit(0)}, "tp_bad"),
			_ret_inst(null),
		]),
		_action_record("interactive_tour", "Interactive Tour", "public", ["action"], [
			"core.presentation.sound", "core.presentation.picture",
			"core.presentation.acknowledge", "core.party.pick-character", "core.input.ask-number",
		], "void", [
			_op_inst("core.presentation.sound", {"soundId": _lit(134)}, null),
			_op_inst("core.presentation.picture", {"pictureId": _lit(205)}, null),
			_op_inst("core.presentation.acknowledge", {"text": _lit("A stone door hums softly.")}, null),
			_op_inst("core.party.pick-character", {"prompt": _lit("Who touches the rune?")}, "picked_actor"),
			_set_persist("pickedActor", _var_local("picked_actor")),
			_op_inst("core.input.ask-number", {"prompt": _lit("Enter offering count:"), "low": _lit(1), "high": _lit(12)}, "chosen_num"),
			_set_persist("chosenNum", _var_local("chosen_num")),
			_ret_inst(null),
		]),
		_action_record("party_conditions_inventory_quests", "Party Conditions Inventory Quests", "public", ["action"], [
			"core.party.members", "core.actor.name",
			"core.character.add-condition", "core.character.clear-condition",
			"core.inventory.has-item", "core.inventory.take-item",
			"core.quest.read", "core.quest.write",
		], "void", [
			_op_inst("core.party.members", {}, "members"),
			_set_persist("members", _var_local("members")),
			_op_inst("core.actor.name", {"actor": _lit("character:pc.hero")}, "hero_name"),
			_set_persist("heroName", _var_local("hero_name")),
			_op_inst("core.character.add-condition", {"actor": _lit("character:pc.hero"), "condition": _lit("poisoned")}, "add_poison"),
			_op_inst("core.character.add-condition", {"actor": _lit("character:pc.hero"), "condition": _lit("diseased"), "duration": _lit(5)}, "add_sick"),
			_op_inst("core.character.add-condition", {"actor": _lit("character:pc.ally"), "condition": _lit("helpless"), "duration": _lit(3)}, "add_helpless"),
			_op_inst("core.character.add-condition", {"actor": _lit("character:pc.ally"), "condition": _lit("petrified")}, "add_stone"),
			_op_inst("core.character.clear-condition", {"actor": _lit("character:pc.hero"), "condition": _lit("poisoned")}, "clear_poison"),
			_set_persist("addPoison", _var_local("add_poison")),
			_set_persist("addSick", _var_local("add_sick")),
			_set_persist("addHelpless", _var_local("add_helpless")),
			_set_persist("addStone", _var_local("add_stone")),
			_set_persist("clearPoison", _var_local("clear_poison")),
			_op_inst("core.inventory.has-item", {"itemId": _lit(ITEM_KEY_ID)}, "has_before"),
			_op_inst("core.inventory.take-item", {"itemId": _lit(ITEM_KEY_ID)}, "take_1"),
			_op_inst("core.inventory.take-item", {"itemId": _lit(ITEM_KEY_ID)}, "take_2"),
			_op_inst("core.inventory.take-item", {"itemId": _lit(ITEM_KEY_ID)}, "take_3"),
			_op_inst("core.inventory.has-item", {"itemId": _lit(ITEM_KEY_ID)}, "has_after"),
			_set_persist("hasBefore", _var_local("has_before")),
			_set_persist("take1", _var_local("take_1")),
			_set_persist("take2", _var_local("take_2")),
			_set_persist("take3", _var_local("take_3")),
			_set_persist("hasAfter", _var_local("has_after")),
			_op_inst("core.quest.read", {"questId": _lit("quest:7")}, "q_init"),
			_op_inst("core.quest.write", {"questId": _lit("quest:7"), "value": _lit(4)}, "q_w1"),
			_op_inst("core.quest.read", {"questId": _lit("quest:7")}, "q_mid"),
			_op_inst("core.quest.write", {"questId": _lit("quest:7"), "value": _lit(99999)}, "q_w2"),
			_op_inst("core.quest.read", {"questId": _lit("quest:7")}, "q_clamped"),
			_set_persist("qInit", _var_local("q_init")),
			_set_persist("qMid", _var_local("q_mid")),
			_set_persist("qClamped", _var_local("q_clamped")),
			_ret_inst(null),
		]),
		_action_record("checks_and_rng", "Checks And Rng", "public", ["action"], [
			"core.party.members", "core.rng.roll", "core.character.check-stat", "core.character.check-skill",
		], "void", skill_instructions),
		_action_record("bad_condition", "Bad Condition", "public", ["action"], ["core.character.add-condition"], "void", [
			_op_inst("core.character.add-condition", {"actor": _lit("character:pc.hero"), "condition": _lit("made_up")}, "r"),
			_ret_inst(null),
		]),
		_action_record("bad_skill", "Bad Skill", "public", ["action"], ["core.character.check-skill"], "void", [
			_op_inst("core.character.check-skill", {"actor": _lit("character:pc.hero"), "skill": _lit("basket_weaving")}, "r"),
			_ret_inst(null),
		]),
		_action_record("bad_roll", "Bad Roll", "public", ["action"], ["core.rng.roll"], "void", [
			_op_inst("core.rng.roll", {"sides": _lit(0)}, "r"),
			_ret_inst(null),
		]),
		_action_record("bad_quest_low", "Bad Quest Low", "public", ["action"], ["core.quest.read"], "void", [
			_op_inst("core.quest.read", {"questId": _lit("quest:0")}, "r"),
			_ret_inst(null),
		]),
		_action_record("bad_quest_high", "Bad Quest High", "public", ["action"], ["core.quest.write"], "void", [
			_op_inst("core.quest.write", {"questId": _lit("quest:127"), "value": _lit(1)}, "r"),
			_ret_inst(null),
		]),
		_action_record("open_shop_flow", "Open Shop Flow", "public", ["action"], ["core.service.open-shop"], "void", [
			_op_inst("core.service.open-shop", {"shopId": _lit(SHOP_ID)}, "shop_ok"),
			_set_persist("shopOk", _var_local("shop_ok")),
			_ret_inst(null),
		]),
		_action_record("open_missing_shop", "Open Missing Shop", "public", ["action"], ["core.service.open-shop"], "void", [
			_op_inst("core.service.open-shop", {"shopId": _lit("missing.shop")}, "shop_ok"),
			_ret_inst(null),
		]),
		_action_record("open_temple_flow", "Open Temple Flow", "public", ["action"], ["core.service.open-temple"], "void", [
			_op_inst("core.service.open-temple", {"costPercent": _lit(50)}, "temple_ok"),
			_set_persist("templeOk", _var_local("temple_ok")),
			_ret_inst(null),
		]),
	]


func _load_base_fixture() -> RealmzContent:
	var repo := PackageRepository.new()
	var app := repo.load_bundled_package(
		ApplicationLibraryIdentity.PATH,
		ApplicationLibraryIdentity.CAMPAIGN_ID,
		ApplicationLibraryIdentity.PACKAGE_HASH
	)
	if not app.is_ok() or app.content == null:
		_failures.append("Failed to load application library: %s" % app.error_message)
		repo.close()
		return null
	repo.set_application_content(app.content, app.content.media_assets)
	var result := repo.load_package(FIXTURE_PATH)
	repo.close()
	if not result.is_ok() or result.content == null:
		_failures.append("Failed to load synthetic fixture: %s" % result.error_message)
		return null
	return result.content


const XAP_BY_SLUG: Dictionary = {
	"ap_keep": 9001,
	"ap_push_back": 9002,
	"teleport_invalid": 9003,
	"interactive_tour": 9004,
	"party_conditions_inventory_quests": 9005,
	"checks_and_rng": 9006,
	"bad_condition": 9007,
	"bad_skill": 9008,
	"bad_roll": 9009,
	"bad_quest_low": 9010,
	"bad_quest_high": 9011,
	"open_shop_flow": 9012,
	"open_missing_shop": 9013,
	"open_temple_flow": 9014,
}


func _build_phase2_content(base: RealmzContent) -> RealmzContent:
	var trig_keep := TriggerDefinition.new(PREFIX + "trig.keep", PREFIX + "prog.keep", FIELD_MAP_ID, Vector2i(2, 1), true, 100, null, 1)
	var trig_push := TriggerDefinition.new(PREFIX + "trig.push", PREFIX + "prog.push", FIELD_MAP_ID, Vector2i(3, 1), true, 100, null, 2)
	var trig_dis := TriggerDefinition.new(PREFIX + "trig.disable", PREFIX + "prog.disable", FIELD_MAP_ID, Vector2i(2, 2), true, 100, null, 3)
	var trig_ack := TriggerDefinition.new(PREFIX + "trig.keep_ack", PREFIX + "prog.keep_ack", FIELD_MAP_ID, Vector2i(2, 3), true, 100, null, 4)
	var trig_tp := TriggerDefinition.new(PREFIX + "trig.tp", PREFIX + "prog.tp", FIELD_MAP_ID, Vector2i(1, 2), true, 100, TriggerDestinationDefinition.new(FIELD_MAP_ID, Vector2i(0, 0)), 5)
	var trig_tour := TriggerDefinition.new(PREFIX + "trig.tour", PREFIX + "prog.tour", FIELD_MAP_ID, Vector2i(3, 3), true, 100, null, 6)
	var trig_shop := TriggerDefinition.new(PREFIX + "trig.shop", PREFIX + "prog.shop", FIELD_MAP_ID, Vector2i(0, 1), true, 100, null, 7)
	var trig_temple := TriggerDefinition.new(PREFIX + "trig.temple", PREFIX + "prog.temple", FIELD_MAP_ID, Vector2i(0, 2), true, 100, null, 8)
	var trig_cells: Dictionary = {
		Vector2i(2, 1): trig_keep.id,
		Vector2i(3, 1): trig_push.id,
		Vector2i(2, 2): trig_dis.id,
		Vector2i(2, 3): trig_ack.id,
		Vector2i(1, 2): trig_tp.id,
		Vector2i(3, 3): trig_tour.id,
		Vector2i(0, 1): trig_shop.id,
		Vector2i(0, 2): trig_temple.id,
	}
	var field_map := _build_map(FIELD_MAP_ID, "Phase 2 Field", trig_cells)
	var shrine_map := _build_map(SHRINE_MAP_ID, "Phase 2 Shrine", {})
	var maps: Array[MapDefinition] = [field_map, shrine_map]
	for existing_id: String in base.world.map_ids():
		maps.append(base.world.map_by_id(existing_id))

	var programs: Array[Dictionary] = [
		_trigger_program(trig_keep.program_id, trig_keep.id, "ap_keep"),
		_trigger_program(trig_push.program_id, trig_push.id, "ap_push_back"),
		_trigger_program(trig_dis.program_id, trig_dis.id, "ap_keep_then_disable"),
		_trigger_program(trig_ack.program_id, trig_ack.id, "ap_keep_then_ack"),
		_trigger_program(trig_tp.program_id, trig_tp.id, "world_mutations"),
		_trigger_program(trig_tour.program_id, trig_tour.id, "interactive_tour"),
		_trigger_program(trig_shop.program_id, trig_shop.id, "open_shop_flow"),
		_trigger_program(trig_temple.program_id, trig_temple.id, "open_temple_flow"),
	]
	for slug_var: Variant in XAP_BY_SLUG.keys():
		var slug: String = slug_var
		var xap_id: int = XAP_BY_SLUG[slug]
		programs.append(_xap_program(xap_id, slug))
	var state_defs: Array[Dictionary] = [
		{"scope": "campaign", "name": "fires_keep", "valueType": "int", "defaultValue": 0, "description": "Keep AP fire count"},
		{"scope": "campaign", "name": "fires_push", "valueType": "int", "defaultValue": 0, "description": "Push AP fire count"},
		{"scope": "campaign", "name": "fires_dis", "valueType": "int", "defaultValue": 0, "description": "Disable AP fire count"},
		{"scope": "campaign", "name": "fires_ack", "valueType": "int", "defaultValue": 0, "description": "Ack AP fire count"},
	]
	var raw_scenario_doc := {
		"schemaVersion": 8,
		"applicationHooks": {"startGame": null, "partyDeath": null, "endAdventure": null, "shop": null, "temple": null},
		"programs": programs,
		"scenarioActions": _scenario_action_records(),
		"stateDefinitions": state_defs,
		"migrations": [],
	}
	var parsed_doc: Variant = JSON.parse_string(JSON.stringify(raw_scenario_doc))
	var scenario_doc: Dictionary = parsed_doc if parsed_doc is Dictionary else {}
	var scenario_decoder := PackageScenarioDecoder.new()
	var scenario := scenario_decoder.decode_scenario(scenario_doc, CAMPAIGN_ID, false)
	if scenario == null:
		_failures.append("Phase 2 Scenario v8 decode failed: %s" % scenario_decoder.error_message())
		return null

	var items := base.items.definitions()
	var key_item := ItemDefinition.new(ITEM_KEY_ID, 9850, "Relic Key")
	key_item.item_type = 2
	items.append(key_item)
	var shop_items: Array[String] = [ITEM_KEY_ID]
	var shop_qty: Array[int] = [5]
	var shop := ShopDefinition.new(SHOP_ID, 77, shop_items, shop_qty, 100)

	base.world = WorldDefinition.new(maps)
	base.start_map_id = FIELD_MAP_ID
	base.start_coordinate = Vector2i(1, 1)
	base.scenario = scenario
	base.scenario_records = ScenarioContentCatalog.new(base.campaign, [], [trig_keep, trig_push, trig_dis, trig_ack, trig_tp, trig_tour, trig_shop, trig_temple])
	base.items = ItemCatalog.new(items)
	base.economy = EconomyContentCatalog.new([], [shop])
	base.package_schema_version = 8
	base.has_status_effects_capability = true
	base.has_rule_hooks_capability = true
	base.has_companions_capability = true
	base.has_safe_exploration_capability = true
	return base


func _make_character(content: RealmzContent, char_id: String, char_name: String) -> CharacterState:
	var races := content.characters.race_definitions()
	var castes := content.characters.caste_definitions()
	var race: RaceDefinition = races[0]
	var caste: CasteDefinition = castes[0]
	for c: CasteDefinition in castes:
		if c.caste_class >= 1 and c.caste_class <= 7:
			caste = c
			break
	var portraits := content.characters.appearance_definitions(CharacterAppearanceDefinition.PORTRAIT)
	var icons := content.characters.appearance_definitions(CharacterAppearanceDefinition.COMBAT_ICON)
	var character := CharacterState.new(char_id, char_name, 50, 50)
	character.race_id = race.id
	character.caste_id = caste.id
	character.gender = 1
	character.portrait_id = portraits[0].id if not portraits.is_empty() else "cicn:257"
	character.combat_icon_id = icons[0].id if not icons.is_empty() else "cicn:9000"
	character.brawn = 16
	character.knowledge = 15
	character.judgment = 14
	character.agility = 16
	character.vitality = 15
	character.luck = 13
	character.maximum_load = 200
	for slot: int in range(15):
		character.set_ability_value(slot, 100)
	return character


func _start_session(content: RealmzContent, seed_value: int) -> GameSession:
	var session := GameSession.new()
	_check(session.start(content, seed_value).state == SessionStep.State.COMPLETED, "GameSession.start must complete.")
	var hero := _make_character(content, "pc.hero", "Lyra")
	var ally := _make_character(content, "pc.ally", "Bram")
	_check(session.submit_intent(PartyIntents.import_vault_character(hero.id, "1".repeat(64), hero, content.campaign_id, content.package_hash, content.transfer_catalog)).state == SessionStep.State.COMPLETED, "Hero import must succeed.")
	_check(session.submit_intent(PartyIntents.import_vault_character(ally.id, "2".repeat(64), ally, content.campaign_id, content.package_hash, content.transfer_catalog)).state == SessionStep.State.COMPLETED, "Ally import must succeed.")
	_check(session.submit_intent(PartyIntents.begin_adventure()).state != SessionStep.State.FAILED, "Adventure must begin cleanly.")
	return session


func _run_standalone_action(session: GameSession, action_slug: String) -> SessionStep:
	var xap_id: int = XAP_BY_SLUG[action_slug]
	return session.apply_debug_command(SessionDebugCommand.start_extra_action_point_program(xap_id))


func _check_1_static_admission_and_sync_rejection(content: RealmzContent) -> void:
	_check(PackageRepository.SUPPORTED_CAPABILITIES.has("realmz.scenario.safe-exploration-v1"), "PackageRepository.SUPPORTED_CAPABILITIES must include realmz.scenario.safe-exploration-v1.")

	# PackageManifestDiscovery must reject realmz.scenario.safe-exploration-v1 on schema < 8.
	var discovery := PackageManifestDiscovery.new(PackageRepository.SCHEMA_HASHES, PackageRepository.SUPPORTED_CAPABILITIES, PackageRepository.DEFERRED_PACKAGE_CAPABILITIES, PackageArchiveReader.new())
	var v7_manifest: Dictionary = {
		"kind": "realmz2.manifest",
		"format": "realmz2",
		"formatVersion": 2,
		"schemaVersion": 7,
		"schemaHash": PackageRepository.SCHEMA_HASHES[7],
		"campaignId": "test-p2",
		"contentId": "a".repeat(64),
		"engine": {"rulesVersion": "realmz-classic-1"},
		"start": {"mapId": "m", "x": 0, "y": 0},
		"capabilities": ["realmz.scenario.safe-exploration-v1"],
		"files": {},
		"packageHash": "b".repeat(64),
	}
	_check(not discovery.validate_structure(v7_manifest, ["manifest.json"]), "PackageManifestDiscovery must reject safe-exploration-v1 on schema v7.")
	_check(discovery.last_error.contains("schema v8"), "Manifest rejection must mention schema v8 (got: %s)." % discovery.last_error)

	# PackageHookValidator gates
	var valid_v8 := PackageHookValidator.new()
	_check(valid_v8.validate(content.scenario, content.magic.definitions(), content.items.definitions(), content.combat.definitions(), content.status_effects, 8, true, true, true, true), "Valid Phase 2 v8 content must pass PackageHookValidator: %s" % valid_v8.error_message())

	var missing_cap := PackageHookValidator.new()
	_check(not missing_cap.validate(content.scenario, content.magic.definitions(), content.items.definitions(), content.combat.definitions(), content.status_effects, 8, true, true, true, false), "PackageHookValidator must reject Phase 2 capabilities without realmz.scenario.safe-exploration-v1.")

	var v7_cap := PackageHookValidator.new()
	_check(not v7_cap.validate(content.scenario, content.magic.definitions(), content.items.definitions(), content.combat.definitions(), content.status_effects, 7, true, true, true, true), "PackageHookValidator must reject Phase 2 capabilities on schema < 8.")

	# Every one of the 5 yielding Phase 2 capabilities must be rejected from synchronous hooks (direct and transitive).
	var yielding_caps: Array[String] = [
		"core.presentation.acknowledge",
		"core.party.pick-character",
		"core.input.ask-number",
		"core.service.open-shop",
		"core.service.open-temple",
	]
	for idx: int in range(yielding_caps.size()):
		var cap := yielding_caps[idx]
		var helper_slug := "sync_yield_helper_%d" % idx
		var caller_slug := "sync_yield_caller_%d" % idx
		var raw_doc := {
			"schemaVersion": 8,
			"applicationHooks": {"startGame": null, "partyDeath": null, "endAdventure": null, "shop": null, "temple": null},
			"programs": [],
			"scenarioActions": [
				_action_record(helper_slug, "Helper", "private", ["rule-modifier"], [cap], "void", [
					_op_inst(cap, {}, null),
					_ret_inst(null),
				]),
				_action_record(caller_slug, "Caller", "public", ["rule-modifier"], [], "void", [
					_call_inst(PREFIX + "action." + helper_slug, {}, null),
					_ret_inst(null),
				]),
			],
			"stateDefinitions": [],
			"migrations": [],
		}
		var parsed: Variant = JSON.parse_string(JSON.stringify(raw_doc))
		var parsed_dict: Dictionary = parsed if parsed is Dictionary else {}
		var sc_dec := PackageScenarioDecoder.new()
		var sc := sc_dec.decode_scenario(parsed_dict, CAMPAIGN_ID, false)
		_check(sc != null, "Synthetic sync-yield test scenario must decode for %s." % cap)
		if sc == null:
			continue
		var spell := SpellDefinition.new(PREFIX + "spell.sync_%d" % idx, 3300 + idx, "Sync Spell")
		spell.script_hooks = {"onValidate": PREFIX + "action." + caller_slug}
		var spell_val := PackageHookValidator.new()
		_check(not spell_val.validate(sc, [spell], [], [], {}, 8, true, true, true, true), "Spell.onValidate transitively calling %s must be rejected." % cap)

		var item := ItemDefinition.new(PREFIX + "item.sync_%d" % idx, 3400 + idx, "Sync Item")
		item.script_hooks = {"onEquip": PREFIX + "action." + caller_slug}
		var item_val := PackageHookValidator.new()
		_check(not item_val.validate(sc, [], [item], [], {}, 8, true, true, true, true), "Item.onEquip transitively calling %s must be rejected." % cap)

		var eff := StatusEffectDefinition.new(PREFIX + "effect.sync_%d" % idx, "Sync Effect")
		eff.hooks = {"onApply": PREFIX + "action." + caller_slug}
		var eff_val := PackageHookValidator.new()
		_check(not eff_val.validate(sc, [], [], [], {eff.id: eff}, 8, true, true, true, true), "StatusEffect.onApply transitively calling %s must be rejected." % cap)
	_completed_checks += 1


func _check_2_placed_ap_lifecycle_and_push_back(content: RealmzContent) -> void:
	var session := _start_session(content, 5201)

	# 1. Placed AP calling core.trigger.keep survives natural exit and fires twice.
	var step1 := session.submit_intent(ExplorationIntents.move(Vector2i(1, 0))) # (1,1) -> (2,1) trig.keep
	_check(step1.state == SessionStep.State.COMPLETED, "Stepping onto keep AP must complete.")
	_check(_state_bool(session, "ap_keep", "kept", false), "core.trigger.keep on placed AP must return true.")
	_check(_state_int(session, "ap_keep", "fires_keep", 0) == 1, "keep AP must fire once on first entry.")
	_check(not session._context.state.world.triggers.trigger_is_disabled(PREFIX + "trig.keep"), "keep AP must remain enabled after natural exit.")

	# Step west then east again to verify repeat firing.
	_check(session.submit_intent(ExplorationIntents.move(Vector2i(-1, 0))).state == SessionStep.State.COMPLETED, "Step west off keep AP.")
	_check(session.submit_intent(ExplorationIntents.move(Vector2i(1, 0))).state == SessionStep.State.COMPLETED, "Second entry onto keep AP.")
	_check(_state_int(session, "ap_keep", "fires_keep", 0) == 2, "keep AP must fire a second time on revisit.")

	# 2. Placed AP calling core.world.push-back backs party up 1 tile, keeps AP active, emits party_backed_up.
	var push1 := session.submit_intent(ExplorationIntents.move(Vector2i(1, 0))) # (2,1) -> (3,1) trig.push -> pushed back to (2,1)
	_check(push1.state == SessionStep.State.COMPLETED, "Push-back AP must complete.")
	_check(_state_bool(session, "ap_push_back", "pushed", false), "core.world.push-back must return true on land with nonzero direction.")
	_check(session._context.state.party.coordinate == Vector2i(2, 1), "Party must be pushed back to (2,1), got %s." % str(session._context.state.party.coordinate))
	_check(_has_event(push1.events, &"party_backed_up", {"x": 2, "y": 1, "source": "scenario-action"}), "Push-back must emit party_backed_up with source scenario-action.")
	_check(not session._context.state.world.triggers.trigger_is_disabled(PREFIX + "trig.push"), "Push-back AP must stay active.")
	var push2 := session.submit_intent(ExplorationIntents.move(Vector2i(1, 0))) # repeat push-back
	_check(push2.state == SessionStep.State.COMPLETED and session._context.state.party.coordinate == Vector2i(2, 1), "Repeat push-back must fire again and bounce party back to (2,1).")
	_check(_state_int(session, "ap_push_back", "fires_push", 0) == 2, "Push-back AP must have fired twice.")

	# A dungeon map backs the party out the same way; only Classic opcode 101 ignores dungeons.
	var push_map := content.world.map_by_id(session._context.state.party.map_id)
	var land_type := push_map.level_type
	push_map.level_type = &"dungeon"
	session._context.state.last_move_direction = Vector2i(1, 0)
	var dungeon_push := _run_standalone_action(session, "ap_push_back")
	push_map.level_type = land_type
	_check(dungeon_push.state == SessionStep.State.COMPLETED and _state_bool(session, "ap_push_back", "pushed", false) and session._context.state.party.coordinate == Vector2i(1, 1), "core.world.push-back must back the party up on a dungeon map, got %s." % str(session._context.state.party.coordinate))
	_check(session.submit_intent(ExplorationIntents.move(Vector2i(1, 0))).state == SessionStep.State.COMPLETED and session._context.state.party.coordinate == Vector2i(2, 1), "The party must return to (2,1) for the remaining checks.")

	# 3. Standalone push-back with last_move_direction == ZERO safely returns false.
	session._context.state.last_move_direction = Vector2i.ZERO
	var zero_push := _run_standalone_action(session, "ap_push_back")
	_check(zero_push.state == SessionStep.State.COMPLETED, "push-back with ZERO direction must not fail.")
	_check(not _state_bool(session, "ap_push_back", "pushed", true), "push-back with ZERO direction must return false.")
	_check(session._context.state.party.coordinate == Vector2i(2, 1), "push-back with ZERO direction must leave position unchanged.")

	# 4. Standalone core.trigger.keep outside a placed AP returns false.
	var standalone_keep := _run_standalone_action(session, "ap_keep")
	_check(standalone_keep.state == SessionStep.State.COMPLETED and not _state_bool(session, "ap_keep", "kept", true), "Standalone core.trigger.keep must return false.")

	# 5. Placed AP calling keep then disable immediately disables AP, emits trigger_disabled, returns true then false, and does not refire.
	var dis_step := session.submit_intent(ExplorationIntents.move(Vector2i(0, 1))) # (2,1) -> (2,2) trig.disable
	_check(dis_step.state == SessionStep.State.COMPLETED, "Disable AP must complete.")
	_check(_state_bool(session, "ap_keep_then_disable", "kept", false), "keep before disable must return true.")
	_check(_state_bool(session, "ap_keep_then_disable", "dis1", false), "First disable must return true.")
	_check(not _state_bool(session, "ap_keep_then_disable", "dis2", true), "Second disable must return false.")
	_check(_has_event(dis_step.events, &"trigger_disabled", {"triggerId": PREFIX + "trig.disable", "source": "scenario-action"}), "core.trigger.disable must emit trigger_disabled.")
	_check(session._context.state.world.triggers.trigger_is_disabled(PREFIX + "trig.disable"), "Disabled AP must be disabled in WorldTriggerState.")
	_check(session.submit_intent(ExplorationIntents.move(Vector2i(-1, 0))).state == SessionStep.State.COMPLETED, "Step off disabled AP.")
	_check(session.submit_intent(ExplorationIntents.move(Vector2i(1, 0))).state == SessionStep.State.COMPLETED, "Re-enter disabled AP.")
	_check(_state_int(session, "ap_keep_then_disable", "fires_dis", 0) == 1, "Disabled AP must NOT fire a second time.")

	session.close()
	_completed_checks += 1


func _check_3_world_set_tile_and_teleport(content: RealmzContent) -> void:
	var session := _start_session(content, 5202)
	# Step south from (1,1) onto (1,2) trig.tp which has a post_action_location (0,0) on FIELD_MAP_ID.
	# world_mutations calls set-tile (in-bounds + out-of-bounds) and teleports to SHRINE_MAP_ID (3,2).
	var tp_step := session.submit_intent(ExplorationIntents.move(Vector2i(0, 1)))
	_check(tp_step.state == SessionStep.State.COMPLETED, "World mutations + teleport AP must complete: %s" % tp_step.error_message)
	_check(_state_bool(session, "world_mutations", "setOk", false), "core.world.set-tile in-bounds must return true.")
	_check(not _state_bool(session, "world_mutations", "setOob", true), "core.world.set-tile out-of-bounds must return false.")
	_check(_state_bool(session, "world_mutations", "tpOk", false), "core.world.teleport must return true.")
	var tile_cell := content.world.map_by_id(FIELD_MAP_ID).topology.cell_at(Vector2i(4, 4))
	_check(session._context.state.world.topology.terrain_for(FIELD_MAP_ID, tile_cell) == "classic.terrain.27", "set-tile must record terrain override classic.terrain.27.")
	_check(_has_event(tp_step.events, &"world_projection_invalidated", {"mapId": FIELD_MAP_ID, "reason": "safe-set-tile"}), "set-tile must emit world_projection_invalidated.")
	_check(_has_event(tp_step.events, &"party_moved", {"mapId": SHRINE_MAP_ID, "x": 3, "y": 2, "source": "scenario-action"}), "teleport must emit party_moved.")
	_check(_has_event(tp_step.events, &"world_projection_invalidated", {"mapId": SHRINE_MAP_ID, "reason": "safe-teleport"}), "teleport must emit world_projection_invalidated.")
	_check(session._context.state.party.map_id == SHRINE_MAP_ID and session._context.state.party.coordinate == Vector2i(3, 2), "AP header must NOT overwrite teleport destination.")
	_check(session._context.state.last_move_direction == Vector2i.ZERO, "teleport must clear last_move_direction.")

	var bad_tp := _run_standalone_action(session, "teleport_invalid")
	_check(bad_tp.state == SessionStep.State.FAILED and bad_tp.error_code == &"invalid_teleport_destination", "Invalid teleport destination must fail with invalid_teleport_destination.")

	session.close()
	_completed_checks += 1


func _check_4_presentation_input_saves_and_ui(content: RealmzContent) -> void:
	var session := _start_session(content, 5203)

	# 1. Placed AP with keep_selected_ap + mid-acknowledge .r2save v10 save/reload + v9 rejection.
	_check(session.submit_intent(ExplorationIntents.move(Vector2i(1, 0))).state == SessionStep.State.COMPLETED, "Move to (2,1).")
	_check(session.submit_intent(ExplorationIntents.move(Vector2i(0, 1))).state == SessionStep.State.COMPLETED, "Move to (2,2).")
	var ap_ack := session.submit_intent(ExplorationIntents.move(Vector2i(0, 1))) # (2,3) trig.keep_ack
	_check(ap_ack.state == SessionStep.State.WAITING_FOR_INTERACTION and ap_ack.interaction != null and ap_ack.interaction.kind == InteractionRequest.ACKNOWLEDGE, "keep_ack AP must pause on ACKNOWLEDGE.")
	var keep_ack_wire := _encode_snapshot(session.snapshot())
	_check(SaveEnvelope.from_data(keep_ack_wire) != null, "Save v10 mid keep_ack AP must decode.")
	var v9_keep := keep_ack_wire.duplicate(true)
	v9_keep["formatVersion"] = 9
	_check(SaveEnvelope.from_data(v9_keep) == null, "Save v9 must reject safe-acknowledge / keepSelectedAp.")
	session.close()
	session = _restore_from_wire(content, keep_ack_wire)
	if session != null:
		var pending := session.view().pending_interaction
		var ack_done := session.respond(InteractionResponse.acknowledge(pending))
		_check(ack_done.state == SessionStep.State.COMPLETED, "Resuming restored keep_ack AP must complete.")
		_check(not session._context.state.world.triggers.trigger_is_disabled(PREFIX + "trig.keep_ack"), "keepSelectedAp must survive mid-AP save/reload and preserve the AP.")

	# 2. Full interactive tour (via placed AP at (3,3)): sound -> picture -> acknowledge -> pick-character -> ask-number, saving/reloading at EVERY pause!
	var tour1 := session.submit_intent(ExplorationIntents.move(Vector2i(1, 0))) # (2,3) -> (3,3) trig.tour
	_check(_has_event(tour1.events, &"sound_requested", {"soundId": 134, "source": "scenario-action"}), "core.presentation.sound must emit sound_requested.")
	_check(_has_event(tour1.events, &"picture_requested", {"pictureId": 205, "source": "scenario-action"}), "core.presentation.picture must emit picture_requested.")
	_check(tour1.state == SessionStep.State.WAITING_FOR_INTERACTION and tour1.interaction.kind == InteractionRequest.ACKNOWLEDGE, "interactive_tour must pause at acknowledge.")
	var ack_body := tour1.interaction.body as AcknowledgeRequestBody
	_check(ack_body != null and ack_body.presentation == &"scenario-action-modal", "core.presentation.acknowledge must use scenario-action-modal presentation.")

	var ack_wire := _encode_snapshot(session.snapshot())
	var v9_ack := ack_wire.duplicate(true)
	v9_ack["formatVersion"] = 9
	_check(SaveEnvelope.from_data(v9_ack) == null, "Save v9 must reject safe-acknowledge.")
	session.close()
	session = _restore_from_wire(content, ack_wire)
	var tour2 := session.respond(InteractionResponse.acknowledge(session.view().pending_interaction))
	_check(tour2.state == SessionStep.State.WAITING_FOR_INTERACTION and tour2.interaction.kind == InteractionRequest.INDEXED_CHOICE, "interactive_tour must advance to pick-character.")

	var pick_wire := _encode_snapshot(session.snapshot())
	var v9_pick := pick_wire.duplicate(true)
	v9_pick["formatVersion"] = 9
	_check(SaveEnvelope.from_data(v9_pick) == null, "Save v9 must reject safe-character-pick.")
	session.close()
	session = _restore_from_wire(content, pick_wire)
	var pending_pick := session.view().pending_interaction
	var bad_pick := session.respond(InteractionResponse.indexed_choice(pending_pick, 9))
	_check(bad_pick.state == SessionStep.State.FAILED and bad_pick.error_code == &"invalid_interaction_response" and session.view().pending_interaction != null, "Out-of-range character pick must reject cleanly while keeping interaction pending.")
	var tour3 := session.respond(InteractionResponse.indexed_choice(pending_pick, 1))
	_check(tour3.state == SessionStep.State.WAITING_FOR_INTERACTION and tour3.interaction.kind == InteractionRequest.NUMBER_INPUT, "interactive_tour must advance to scenario_number.")
	var num_body := tour3.interaction.body as NumberRequestBody
	_check(num_body != null and num_body.minimum == 1 and num_body.maximum == 12, "NumberRequestBody must carry min=1 max=12.")

	var num_wire := _encode_snapshot(session.snapshot())
	var v9_num := num_wire.duplicate(true)
	v9_num["formatVersion"] = 9
	_check(SaveEnvelope.from_data(v9_num) == null, "Save v9 must reject safe-number-input and scenario_number.")
	session.close()
	session = _restore_from_wire(content, num_wire)
	var pending_num := session.view().pending_interaction
	var bad_num := session.respond(InteractionResponse.number_input(pending_num, 99))
	_check(bad_num.state == SessionStep.State.FAILED and bad_num.error_code == &"invalid_interaction_response" and session.view().pending_interaction != null, "Out-of-bounds number input must reject cleanly while keeping interaction pending.")
	var tour_done := session.respond(InteractionResponse.number_input(pending_num, 7))
	_check(tour_done.state == SessionStep.State.COMPLETED, "Valid number input must complete interactive_tour.")
	_check(_state_str(session, "interactive_tour", "pickedActor") == "character:pc.ally", "pick-character must return 'character:pc.ally'.")
	_check(_state_int(session, "interactive_tour", "chosenNum") == 7, "ask-number must return 7.")
	session.close()

	# 3. Direct UI smoke check of TextChoiceInteraction for scenario_number and scenario-action-modal.
	var choice_scene := load("res://src/ui/shared/interactions/text_choice_interaction.tscn") as PackedScene
	_check(choice_scene != null, "text_choice_interaction.tscn must load.")
	if choice_scene != null:
		var ui := choice_scene.instantiate() as Control
		var submitted_payloads: Array[Dictionary] = []
		var on_submit := func(body: Variant) -> void:
			if body is Object:
				var body_obj: Object = body
				var payload_val: Variant = body_obj.call("to_data")
				if payload_val is Dictionary:
					var payload_dict: Dictionary = payload_val
					submitted_payloads.append(payload_dict)
		ui.connect("response_body_submitted", on_submit)

		var num_req := InteractionRequest.from_payload("ui-num", InteractionRequest.NUMBER_INPUT, {"prompt": "How many?", "min": 3, "max": 9})
		ui.call("build", num_req)
		var number_pane := ui.get_node("%NumberPane") as PanelContainer
		var number_spin := ui.get_node("%NumberSpin") as SpinBox
		var number_confirm := ui.get_node("%NumberRow").get_node_or_null("NumberConfirm") as Button
		_check(number_pane.visible and number_confirm != null and int(number_spin.min_value) == 3 and int(number_spin.max_value) == 9 and number_spin.rounded, "NumberPane, NumberConfirm, and SpinBox bounds must match NumberRequestBody.")
		var focus_target: Variant = ui.call("preferred_initial_focus")
		var focus_matches: bool = focus_target == number_spin
		_check(focus_matches, "preferred_initial_focus must return NumberSpin when visible.")
		number_spin.value = 6.0
		if number_confirm != null:
			number_confirm.pressed.emit()
		_check(submitted_payloads.size() == 1 and submitted_payloads[0] == {"value": 6}, "Confirm must emit InteractionResponse.NumberBody(6).")

		submitted_payloads.clear()
		var ack_req := InteractionRequest.from_payload("ui-ack", InteractionRequest.ACKNOWLEDGE, {"prompt": "Modal notice", "presentation": "scenario-action-modal"})
		ui.call("build", ack_req)
		var continue_btn := ui.get_node("%ChoiceGrid").get_node_or_null("AcknowledgeContinue") as Button
		_check(continue_btn != null, "scenario-action-modal must render an AcknowledgeContinue button.")
		if continue_btn != null:
			continue_btn.pressed.emit()
		_check(submitted_payloads.size() == 1 and submitted_payloads[0].is_empty(), "AcknowledgeContinue must emit InteractionResponse.AcknowledgeBody.")
		ui.disconnect("response_body_submitted", on_submit)
		ui.free()
	_completed_checks += 1


func _check_5_party_conditions_inventory_checks_quests(content: RealmzContent) -> void:
	var session := _start_session(content, 5204)
	var hero := session._context.state.party.character_by_id("pc.hero")
	var ally := session._context.state.party.character_by_id("pc.ally")
	var equipped_key := ItemInstance.new("inst.key.eq", ITEM_KEY_ID, 0, true, true)
	var loose_key := ItemInstance.new("inst.key.loose", ITEM_KEY_ID, 0, false, true)
	hero.set_inventory([equipped_key])
	ally.set_inventory([loose_key])

	var step := _run_standalone_action(session, "party_conditions_inventory_quests")
	_check(step.state == SessionStep.State.COMPLETED, "party_conditions_inventory_quests must complete: %s" % step.error_message)
	var members_val: Variant = _state_val(session, "party_conditions_inventory_quests", "members", [])
	var members_arr: Array = members_val if members_val is Array else []
	_check(members_arr == ["character:pc.hero", "character:pc.ally"], "core.party.members must return canonical character handles.")
	_check(_state_str(session, "party_conditions_inventory_quests", "heroName") == "Lyra", "character:<id> handle must interoperate with Phase 3 core.actor.name.")

	# Conditions & aliases
	_check(_state_bool(session, "party_conditions_inventory_quests", "addPoison", false) and _state_bool(session, "party_conditions_inventory_quests", "clearPoison", false), "add/clear poisoned must return true.")
	_check(hero.conditions.value(ConditionRules.POISONED) == 0, "poisoned must be cleared on hero.")
	_check(hero.conditions.value(ScenarioExplorationCapabilities.CONDITION_SLUGS["diseased"]) == 5, "diseased alias must map to index 28 with duration 5.")
	_check(ally.conditions.value(ConditionRules.HELPLESS) == 3, "helpless must be applied with duration 3.")
	_check(ally.conditions.value(ConditionRules.TURNED_TO_STONE) == -1, "petrified alias must map to stoned with default duration -1.")

	# Inventory preference: unequipped copy removed first, then equipped copy, then false.
	_check(_state_bool(session, "party_conditions_inventory_quests", "hasBefore", false), "has-item before take must be true.")
	_check(_state_bool(session, "party_conditions_inventory_quests", "take1", false), "First take-item must return true.")
	_check(_state_bool(session, "party_conditions_inventory_quests", "take2", false), "Second take-item must return true.")
	_check(not _state_bool(session, "party_conditions_inventory_quests", "take3", true), "Third take-item must return false.")
	_check(not _state_bool(session, "party_conditions_inventory_quests", "hasAfter", true), "has-item after taking all copies must be false.")
	var taken_events: Array[DomainEvent] = []
	for event: DomainEvent in step.events:
		if event.kind == &"item_taken":
			taken_events.append(event)
	var taken_ok: bool = taken_events.size() == 2 and str(taken_events[0].payload.get("characterId", "")) == "pc.ally" and str(taken_events[1].payload.get("characterId", "")) == "pc.hero"
	_check(taken_ok, "take-item must prefer unequipped copy (pc.ally) before equipped copy (pc.hero).")

	# Quests
	_check(_state_int(session, "party_conditions_inventory_quests", "qInit") == 0, "Initial quest:7 value must be 0.")
	_check(_state_int(session, "party_conditions_inventory_quests", "qMid") == 4, "Quest:7 after write(4) must be 4.")
	_check(_state_int(session, "party_conditions_inventory_quests", "qClamped") == 32_767, "Quest:7 after write(99999) must clamp to 32767.")
	_check(_has_event(step.events, &"quest_changed", {"questId": 7, "value": 4, "source": "scenario-action"}), "quest.write must emit quest_changed.")

	# RNG, stat check, all 14 skill slugs
	var checks_step := _run_standalone_action(session, "checks_and_rng")
	_check(checks_step.state == SessionStep.State.COMPLETED, "checks_and_rng must complete: %s" % checks_step.error_message)
	var d6 := _state_int(session, "checks_and_rng", "rolledD6", 0)
	_check(d6 >= 1 and d6 <= 6, "core.rng.roll(6) must lie in 1..6 (got %d)." % d6)
	_check(_state_bool(session, "checks_and_rng", "statPass", false), "check-stat with dc=1 must pass.")
	_check(not _state_bool(session, "checks_and_rng", "statFail", true), "check-stat with dc=999 must fail.")
	_check(_state_bool(session, "checks_and_rng", "skillPass", false), "check-skill with dc=0 must pass.")
	_check(not _state_bool(session, "checks_and_rng", "skillFail", true), "check-skill with dc=999 must fail.")
	_check(_state_bool(session, "checks_and_rng", "allSkillsRan", false), "All 14 snake_case skill slugs must succeed.")

	# Validation failure checks (fresh session per VM failure because VM halts on failure)
	session.close()
	var fail_cases: Array[Array] = [
		["bad_condition", &"invalid_action_arguments"],
		["bad_skill", &"invalid_action_arguments"],
		["bad_roll", &"invalid_action_arguments"],
		["bad_quest_low", &"invalid_action_arguments"],
		["bad_quest_high", &"invalid_action_arguments"],
		["open_missing_shop", &"unknown_shop"],
	]
	for entry: Array in fail_cases:
		var slug: String = entry[0]
		var expected_code: StringName = entry[1]
		var s := _start_session(content, 5210)
		var res := _run_standalone_action(s, slug)
		_check(res.state == SessionStep.State.FAILED and res.error_code == expected_code, "%s must fail with %s (got %s)." % [slug, String(expected_code), String(res.error_code)])
		s.close()
	_completed_checks += 1


func _check_6_services_shop_and_temple_with_saves(content: RealmzContent) -> void:
	var session := _start_session(content, 5205)

	# 1. core.service.open-shop (via placed AP at (0,1)) + mid-shop .r2save v10 save/reload + leave
	var shop_step := session.submit_intent(ExplorationIntents.move(Vector2i(-1, 0))) # (1,1) -> (0,1) trig.shop
	_check(shop_step.state == SessionStep.State.WAITING_FOR_INTERACTION and shop_step.interaction != null and shop_step.interaction.kind == InteractionRequest.SHOP, "core.service.open-shop must yield SHOP interaction.")
	var shop_wire := _encode_snapshot(session.snapshot())
	session.close()
	session = _restore_from_wire(content, shop_wire)
	if session != null:
		var pending_shop := session.view().pending_interaction
		var leave_shop := session.respond(InteractionResponse.from_data(pending_shop.request_id, InteractionRequest.SHOP, {"action": "leave"}))
		_check(leave_shop.state == SessionStep.State.COMPLETED, "Leaving restored safe shop must complete: %s" % leave_shop.error_message)
		_check(_state_bool(session, "open_shop_flow", "shopOk", false), "core.service.open-shop must return true after leaving.")

	# 2. core.service.open-temple (via placed AP at (0,2), costPercent=50, no Opcode 32 temple_available) + mid-temple .r2save v10 save/reload + leave
	_check(not session._context.state.location_services.temple_available, "Precondition: temple_available must be false before open-temple.")
	var temple_step := session.submit_intent(ExplorationIntents.move(Vector2i(0, 1))) # (0,1) -> (0,2) trig.temple
	_check(temple_step.state == SessionStep.State.WAITING_FOR_INTERACTION and temple_step.interaction != null and temple_step.interaction.kind == InteractionRequest.TEMPLE, "core.service.open-temple must yield TEMPLE interaction without Opcode 32.")
	var temple_body := temple_step.interaction.body as TempleRequestBody
	_check(temple_body != null and temple_body.cost_percent == 50, "TempleRequestBody must reflect costPercent=50.")
	var temple_wire := _encode_snapshot(session.snapshot())
	session.close()
	session = _restore_from_wire(content, temple_wire)
	if session != null:
		var pending_temple := session.view().pending_interaction
		var leave_temple := session.respond(InteractionResponse.from_data(pending_temple.request_id, InteractionRequest.TEMPLE, {"action": "leave"}))
		_check(leave_temple.state == SessionStep.State.COMPLETED, "Leaving restored safe temple must complete: %s" % leave_temple.error_message)
		_check(_state_bool(session, "open_temple_flow", "templeOk", false), "core.service.open-temple must return true after leaving.")
		session.close()
	_completed_checks += 1


func _run_all() -> int:
	var base := _load_base_fixture()
	if base != null:
		var content := _build_phase2_content(base)
		if content != null:
			_check_1_static_admission_and_sync_rejection(content)
			_check_2_placed_ap_lifecycle_and_push_back(content)
			_check_3_world_set_tile_and_teleport(content)
			_check_4_presentation_input_saves_and_ui(content)
			_check_5_party_conditions_inventory_checks_quests(content)
			_check_6_services_shop_and_temple_with_saves(content)
	_check(_completed_checks == 6, "Expected all 6 Phase 2 exploration checks to complete, got %d." % _completed_checks)
	if not _failures.is_empty():
		for message: String in _failures:
			printerr("STAGE_P2_FAIL: %s" % message)
		return 1
	print("STAGE_P2_EXPLORATION_PROBE_OK checks=%d" % _completed_checks)
	return 0


func _quit_cleanly(code: int) -> void:
	quit(code)


func _initialize() -> void:
	var code := _run_all()
	call_deferred("_quit_cleanly", code)
