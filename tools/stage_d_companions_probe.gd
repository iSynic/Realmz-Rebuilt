## Verifies Stage D Persistent Companions, summon/dismiss/KO/battle-end lifecycle, core.ui.pick-companion, and .r2save v10.

extends SceneTree

const FIXTURE_PATH: String = "res://tests/fixtures/packages/realmz2-synthetic-fixture.realmz2"
const CAMPAIGN_ID: String = "realmz2-synthetic-fixture"
const PREFIX: String = "scenario.realmz2-synthetic-fixture."

var _failures: Array[String] = []
var _completed_checks: int = 0
var _app_media: MediaSource = null


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _encode_snapshot(snap: SessionSnapshot) -> Dictionary:
	var envelope := SaveEnvelope.from_snapshot(snap)
	return {} if envelope == null else envelope.to_data()


func _restore_from_wire(content: RealmzContent, wire: Dictionary) -> GameSession:
	var json_text := JSON.stringify(wire)
	var parsed: Variant = JSON.parse_string(json_text)
	var restored_env := SaveEnvelope.from_data(parsed)
	_check(restored_env != null, "SaveEnvelope.from_data must accept serialized Stage D save v10.")
	if restored_env == null:
		return null
	var next_session := GameSession.new()
	var res := next_session.restore(content, restored_env)
	_check(res.state != SessionStep.State.FAILED, "GameSession.restore must accept Stage D save v10: %s" % res.error_message)
	return next_session


func _first_character(session: GameSession) -> CharacterState:
	return session._context.state.party.characters()[0]


func _state_val(session: GameSession, action_slug: String, key: String, fallback: Variant = null) -> Variant:
	return session._context.scenario_action_state.read("campaign", PREFIX + "action." + action_slug, key, fallback)


func _state_str(session: GameSession, action_slug: String, key: String, fallback: String = "") -> String:
	var val: Variant = _state_val(session, action_slug, key, fallback)
	if val is String:
		var text: String = val
		return text
	return fallback


func _state_bool(session: GameSession, action_slug: String, key: String, fallback: bool = false) -> bool:
	var val: Variant = _state_val(session, action_slug, key, fallback)
	if val is bool:
		var flag: bool = val
		return flag
	return fallback


func _ret_inst(expr: Variant) -> Dictionary:
	return {"kind": "return", "value": expr}


func _set_persist(name: String, expr: Dictionary) -> Dictionary:
	return {"kind": "setValue", "scope": "persistent", "stateScope": "campaign", "ownerId": null, "name": name, "value": expr}


func _op_inst(capability: String, arguments: Dictionary, result_name: Variant) -> Dictionary:
	return {"kind": "operation", "capability": capability, "arguments": arguments, "result": result_name}


func _call_inst(action_id: String, arguments: Dictionary, result_name: Variant) -> Dictionary:
	return {"kind": "callScenarioAction", "actionId": action_id, "arguments": arguments, "result": result_name}


func _rec(fields: Dictionary) -> Dictionary:
	return {"kind": "record", "fields": fields}


func _arr(values: Array[Dictionary]) -> Dictionary:
	return {"kind": "array", "values": values}


func _var_local(name: String) -> Dictionary:
	return {"kind": "variable", "scope": "local", "stateScope": null, "ownerId": null, "name": name}


func _var_ctx(name: String) -> Dictionary:
	return {"kind": "variable", "scope": "context", "stateScope": null, "ownerId": null, "name": name}


func _lit(value: Variant) -> Dictionary:
	return {"kind": "literal", "value": value}


func _action_record(slug: String, display_name: String, vis: String, contexts: Array[String], caps: Array[String], ret_type: String, instructions: Array[Dictionary]) -> Dictionary:
	return {
		"id": PREFIX + "action." + slug,
		"name": display_name,
		"description": display_name,
		"visibility": vis,
		"category": "companions",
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


func _status_effect_records() -> Array[Dictionary]:
	return [
		{
			"id": PREFIX + "effect.battle_frenzy",
			"name": "Battle Frenzy",
			"description": "Combat-only companion attack boost.",
			"iconResource": "",
			"kind": "buff",
			"tags": ["frenzy", "combat"],
			"combatOnly": true,
			"clearOnDeath": true,
			"durationUnit": "rounds",
			"defaultDuration": 5,
			"stackMode": "refresh",
			"maxStacks": 1,
			"formPriority": 0,
			"impliesConditions": [],
			"modifiers": [{"stat": "armor", "op": "add", "value": -2, "perStack": false}],
			"formOverlay": null,
			"hooks": {},
		},
	]


func _scenario_action_records(monster_a_id: String, monster_b_id: String) -> Array[Dictionary]:
	return [
		_action_record("recruit_starters", "Recruit Starters", "public", ["spell"], ["core.companion.recruit", "core.companion.list"], "spell-cast-outcome", [
			_op_inst("core.companion.recruit", {"monster": _lit(monster_a_id), "nickname": _lit("Emberfang"), "koPolicy": _lit("fainted-in-reserve"), "bondTags": _arr([_lit("starter"), _lit("fire")])}, "c1"),
			_op_inst("core.companion.recruit", {"monster": _lit(monster_b_id), "nickname": _lit("Frostclaw"), "koPolicy": _lit("fainted-in-reserve"), "bondTags": _arr([_lit("ice")])}, "c2"),
			_op_inst("core.companion.list", {"filter": _lit("tag:fire")}, "fire_list"),
			_set_persist("firstId", _var_local("c1")),
			_set_persist("secondId", _var_local("c2")),
			_set_persist("fireList", _var_local("fire_list")),
			_ret_inst(_rec({"skipDefaultEffect": _lit(true)})),
		]),
		_action_record("pick_and_summon", "Pick And Summon", "public", ["spell"], ["core.ui.pick-companion", "core.companion.summon", "core.companion.is-active", "core.effect.apply"], "spell-cast-outcome", [
			_op_inst("core.ui.pick-companion", {"prompt": _lit("Summon which companion?"), "filter": _lit("available"), "allowCancel": _lit(true)}, "picked"),
			_set_persist("pickedId", _var_local("picked")),
			_op_inst("core.companion.summon", {"companion": _var_local("picked"), "coord": _rec({"x": _lit(4), "y": _lit(4)})}, "ok"),
			_set_persist("summonOk", _var_local("ok")),
			_op_inst("core.companion.is-active", {"companion": _var_local("picked")}, "act"),
			_set_persist("isActive", _var_local("act")),
			_op_inst("core.effect.apply", {"target": _var_local("picked"), "effectId": _lit(PREFIX + "effect.battle_frenzy"), "duration": _lit(4), "intensity": _lit(1), "source": _var_ctx("caster")}, "eff"),
			_ret_inst(_rec({"skipDefaultEffect": _lit(true)})),
		]),
		_action_record("pick_only_cancel", "Pick Only Cancel", "public", ["spell"], ["core.ui.pick-companion"], "spell-cast-outcome", [
			_op_inst("core.ui.pick-companion", {"prompt": _lit("Pick or cancel"), "filter": _lit("all"), "allowCancel": _lit(true)}, "picked"),
			_set_persist("pickedId", _var_local("picked")),
			_ret_inst(_rec({"skipDefaultEffect": _lit(true)})),
		]),
		_action_record("ai_pass", "AI Pass", "public", ["monster-ai"], [], "monster-decision", [
			_ret_inst(_rec({"kind": _lit("pass")})),
		]),
		_action_record("helper_pick_comp", "Helper Pick", "private", ["rule-modifier"], ["core.ui.pick-companion"], "string", [
			_op_inst("core.ui.pick-companion", {"prompt": _lit("Illegal sync pick")}, "picked"),
			_ret_inst(_var_local("picked")),
		]),
		_action_record("bad_sync_calls_pick", "Bad Sync Pick", "public", ["rule-modifier"], [], "void", [
			_call_inst(PREFIX + "action.helper_pick_comp", {}, "ignored"),
			_ret_inst(null),
		]),
		_action_record("inc_shared_casts", "Inc Shared Casts", "public", ["spell"], [], "spell-cast-outcome", [
			{
				"kind": "setValue",
				"scope": "persistent",
				"stateScope": "campaign",
				"ownerId": null,
				"name": "shared_casts",
				"value": {
					"kind": "binary",
					"operator": "+",
					"left": {"kind": "variable", "scope": "persistent", "stateScope": "campaign", "ownerId": null, "name": "shared_casts"},
					"right": _lit(1),
				},
			},
			_ret_inst(_rec({"skipDefaultEffect": _lit(true)})),
		]),
		_action_record("horn_item_use", "Horn Item Use", "public", ["item"], ["core.ui.pick-companion", "core.companion.summon"], "item-outcome", [
			_op_inst("core.ui.pick-companion", {"prompt": _lit("Choose companion for horn"), "filter": _lit("available"), "allowCancel": _lit(false)}, "chosen"),
			_op_inst("core.companion.summon", {"companion": _var_local("chosen"), "coord": _var_ctx("targetCoord")}, "summoned"),
			_set_persist("observedCasts", {"kind": "variable", "scope": "persistent", "stateScope": "campaign", "ownerId": null, "name": "shared_casts"}),
			_ret_inst(_rec({"skipDefaultEffect": _lit(true), "consumeCharge": _lit(false)})),
		]),
	]


func _augmented_spells(base_spells: Array[SpellDefinition]) -> Array[SpellDefinition]:
	var spells: Array[SpellDefinition] = base_spells.duplicate()
	var recruit := SpellDefinition.new(PREFIX + "spell.recruit_starters", 2291, "Recruit Starters")
	recruit.cost = 1
	recruit.in_camp = true
	recruit.in_combat = true
	recruit.target_type = 5
	recruit.script_hooks = {"onCast": PREFIX + "action.recruit_starters"}
	spells.append(recruit)

	var summon := SpellDefinition.new(PREFIX + "spell.pick_and_summon", 2292, "Call Companion")
	summon.cost = 2
	summon.in_camp = true
	summon.in_combat = true
	summon.target_type = 5
	summon.script_hooks = {"onCast": PREFIX + "action.pick_and_summon"}
	spells.append(summon)

	var cancel_pick := SpellDefinition.new(PREFIX + "spell.pick_cancel", 2293, "Inspect Companions")
	cancel_pick.cost = 1
	cancel_pick.in_camp = true
	cancel_pick.in_combat = true
	cancel_pick.target_type = 5
	cancel_pick.script_hooks = {"onCast": PREFIX + "action.pick_only_cancel"}
	spells.append(cancel_pick)

	var inc_casts := SpellDefinition.new(PREFIX + "spell.inc_shared_casts", 2294, "Count Casts")
	inc_casts.cost = 1
	inc_casts.in_camp = true
	inc_casts.in_combat = true
	inc_casts.target_type = 5
	inc_casts.script_hooks = {"onCast": PREFIX + "action.inc_shared_casts"}
	spells.append(inc_casts)
	return spells


func _augmented_monsters(base_monsters: Array[MonsterDefinition]) -> Array[MonsterDefinition]:
	var monsters: Array[MonsterDefinition] = base_monsters.duplicate()
	var empty_ints: Array[int] = []
	var empty_strings: Array[String] = []
	var attacks: Array[MonsterAttackDefinition] = [MonsterAttackDefinition.new(1, 2, 0)]

	var enemy := MonsterDefinition.new(PREFIX + "monster.training_foe", 9501, "Training Foe", 2, 12, 6, 5, 0, [0, 0, 0, 0, 0, 0], [20, 20, 20, 20, 20, 20, 20, 20], [0, 0, 0, 0, 0, 0], empty_ints, empty_strings, empty_strings, attacks)
	enemy.traitor = true
	enemy.size = 0
	enemy.movement_max = 10
	enemy.script_hooks = {"chooseAiAction": PREFIX + "action.ai_pass"}
	monsters.append(enemy)

	var companion_a := MonsterDefinition.new(PREFIX + "monster.ember_wolf", 9502, "Ember Wolf", 3, 18, 10, 4, 10, [0, 0, 0, 0, 0, 0], [20, 20, 20, 20, 20, 20, 20, 20], [0, 0, 0, 0, 0, 0], empty_ints, empty_strings, empty_strings, attacks)
	companion_a.traitor = false
	companion_a.can_summon = 1
	companion_a.size = 0
	companion_a.movement_max = 10
	companion_a.script_hooks = {"chooseAiAction": PREFIX + "action.ai_pass"}
	monsters.append(companion_a)

	var companion_b := MonsterDefinition.new(PREFIX + "monster.frost_lynx", 9503, "Frost Lynx", 4, 32, 12, 3, 12, [0, 0, 0, 0, 0, 0], [20, 20, 20, 20, 20, 20, 20, 20], [0, 0, 0, 0, 0, 0], empty_ints, empty_strings, empty_strings, attacks)
	companion_b.traitor = false
	companion_b.can_summon = 1
	companion_b.size = 0
	companion_b.movement_max = 10
	companion_b.script_hooks = {"chooseAiAction": PREFIX + "action.ai_pass"}
	monsters.append(companion_b)
	return monsters


func _augmented_battles(base_battles: Array[BattleDefinition]) -> Array[BattleDefinition]:
	var battles: Array[BattleDefinition] = base_battles.duplicate()
	var slots: Array[BattleMonsterSlotDefinition] = [
		BattleMonsterSlotDefinition.new(Vector2i(14, 14), PREFIX + "monster.training_foe", false),
	]
	battles.append(BattleDefinition.new(PREFIX + "battle.stage_d_1", 9601, slots, 0, 0, 0, 0))
	battles.append(BattleDefinition.new(PREFIX + "battle.stage_d_2", 9602, slots, 0, 0, 0, 0))
	return battles


func _pick_usable_race_caste(content: RealmzContent) -> Dictionary:
	var races := content.characters.race_definitions()
	var castes := content.characters.caste_definitions()
	for r: RaceDefinition in races:
		for c: CasteDefinition in castes:
			if c.caste_class >= 1 and c.caste_class <= 7:
				return {"race": r, "caste": c}
	return {"race": races[0], "caste": castes[0]}


func _start_session(content: RealmzContent, seed_value: int) -> GameSession:
	var session := GameSession.new()
	_check(session.start(content, seed_value).state == SessionStep.State.COMPLETED, "GameSession.start must complete.")
	var pair := _pick_usable_race_caste(content)
	var race: RaceDefinition = pair["race"]
	var caste: CasteDefinition = pair["caste"]
	var portraits := content.characters.appearance_definitions(CharacterAppearanceDefinition.PORTRAIT)
	var icons := content.characters.appearance_definitions(CharacterAppearanceDefinition.COMBAT_ICON)
	var hero := CharacterState.new("pc.hero", "Lyra", 60, 60)
	hero.race_id = race.id
	hero.caste_id = caste.id
	hero.gender = 1
	hero.portrait_id = portraits[0].id if not portraits.is_empty() else "cicn:257"
	hero.combat_icon_id = icons[0].id if not icons.is_empty() else "cicn:9000"
	hero.brawn = 16
	hero.knowledge = 16
	hero.judgment = 15
	hero.agility = 16
	hero.vitality = 16
	hero.luck = 12
	hero.to_hit = 20
	hero.dodge = 15
	hero.missile = 18
	hero.hand_to_hand = 6
	hero.damage_bonus = 2
	hero.armor = 5
	hero.magic_resistance = 10
	hero.maximum_movement = 14
	hero.movement = 14
	hero.normal_attacks = 2
	hero.maximum_spell_attacks = 2
	hero.spellcaster_type = 1
	hero.maximum_spell_points = 80
	hero.spell_points = 80
	hero.maximum_load = 200
	_check(session.submit_intent(PartyIntents.import_vault_character(hero.id, "1".repeat(64), hero, content.campaign_id, content.package_hash, content.transfer_catalog)).state == SessionStep.State.COMPLETED, "Hero must import.")
	_check(session.submit_intent(PartyIntents.begin_adventure()).state != SessionStep.State.FAILED, "Adventure must begin.")
	return session


func _start_direct_battle(session: GameSession, battle_classic_id: int) -> void:
	var battle_step := session.apply_debug_command(SessionDebugCommand.start_battle(battle_classic_id))
	_check(battle_step.state == SessionStep.State.COMPLETED and session._context.state.combat != null, "Battle %d must start cleanly." % battle_classic_id)
	var hero := _first_character(session)
	var order: Array[String] = [hero.id]
	for m: MonsterState in session._context.state.combat.roster.monsters():
		order.append(m.id)
	session._context.state.combat.set_turn_order(order)
	session._context.state.combat.turns.turn_index = 0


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
	_app_media = app.media
	repo.set_application_content(app.content, app.content.media_assets)
	var result := repo.load_package(FIXTURE_PATH)
	repo.close()
	if not result.is_ok() or result.content == null:
		_failures.append("Failed to load synthetic fixture: %s" % result.error_message)
		return null
	return result.content


func _build_stage_d_content(base: RealmzContent) -> RealmzContent:
	var status_decoder := PackageStatusEffectDecoder.new()
	var decoded_effects: Variant = status_decoder.decode_status_effects(_status_effect_records(), CAMPAIGN_ID, true)
	if decoded_effects == null:
		_failures.append("Stage D StatusEffect decode failed: %s" % status_decoder.error_message())
		return null
	var status_effects: Dictionary = decoded_effects
	var monsters := _augmented_monsters(base.combat.definitions())
	var battles := _augmented_battles([])
	var spells := _augmented_spells(base.magic.definitions())
	var scenario_decoder := PackageScenarioDecoder.new()
	var raw_scenario_doc := {
		"schemaVersion": 8,
		"applicationHooks": {"startGame": null, "partyDeath": null, "endAdventure": null, "shop": null, "temple": null},
		"programs": [],
		"scenarioActions": _scenario_action_records(PREFIX + "monster.ember_wolf", PREFIX + "monster.frost_lynx"),
		"stateDefinitions": [{"scope": "campaign", "name": "shared_casts", "valueType": "int", "defaultValue": 0, "description": "Shared cast counter"}],
		"migrations": [],
	}
	var parsed_doc: Variant = JSON.parse_string(JSON.stringify(raw_scenario_doc))
	var scenario_doc: Dictionary = parsed_doc if parsed_doc is Dictionary else {}
	var scenario := scenario_decoder.decode_scenario(scenario_doc, CAMPAIGN_ID, false)
	if scenario == null:
		_failures.append("Stage D Scenario v8 decode failed: %s" % scenario_decoder.error_message())
		return null
	var items := base.items.definitions()
	var horn := ItemDefinition.new(PREFIX + "item.companion_horn", 9791, "Companion Horn")
	horn.item_type = 2
	horn.initial_charges = -1
	horn.script_hooks = {"onUse": PREFIX + "action.horn_item_use"}
	items.append(horn)
	base.items = ItemCatalog.new(items)
	base.scenario = scenario
	base.magic = SpellCatalog.new(spells)
	base.combat = CombatCatalog.new(monsters, battles)
	base.package_schema_version = 8
	base.status_effects = status_effects
	base.has_status_effects_capability = true
	base.has_rule_hooks_capability = true
	base.has_companions_capability = true
	return base


func _check_1_capability_gates_and_v9_rejection(content: RealmzContent) -> void:
	var valid_v8 := PackageHookValidator.new()
	_check(valid_v8.validate(content.scenario, content.magic.definitions(), content.items.definitions(), content.combat.definitions(), content.status_effects, 8, true, true, true), "Valid Stage D content must pass PackageHookValidator.")

	var missing_cap := PackageHookValidator.new()
	_check(not missing_cap.validate(content.scenario, content.magic.definitions(), content.items.definitions(), content.combat.definitions(), content.status_effects, 8, true, true, false), "PackageHookValidator must reject companion verbs without realmz.scenario.companions-v1.")

	var v7_cap := PackageHookValidator.new()
	_check(not v7_cap.validate(content.scenario, content.magic.definitions(), content.items.definitions(), content.combat.definitions(), content.status_effects, 7, true, true, true), "PackageHookValidator must reject companion verbs on schema < 8.")

	var bad_mon := content.combat.monster_by_id(PREFIX + "monster.training_foe")
	var saved_hooks := bad_mon.script_hooks.duplicate(true)
	bad_mon.script_hooks = {"onTurnStart": PREFIX + "action.bad_sync_calls_pick"}
	var sync_val := PackageHookValidator.new()
	_check(not sync_val.validate(content.scenario, content.magic.definitions(), content.items.definitions(), content.combat.definitions(), content.status_effects, 8, true, true, true), "Synchronous hook transitively calling core.ui.pick-companion must be rejected.")
	bad_mon.script_hooks = saved_hooks

	var session := _start_session(content, 4101)
	var events: Array[DomainEvent] = []
	var rec := session._context.rules.companions.recruit_companion(session._context.state, content, PREFIX + "monster.ember_wolf", "Ember", CompanionRecord.KO_FAINTED_IN_RESERVE, CompanionRecord.CONTROL_TACTICAL_AI, ["starter"], session._context.rng, events)
	_check(rec != null, "Companion recruitment must succeed.")
	var v10_wire := _encode_snapshot(session.snapshot())
	_check(SaveEnvelope.from_data(v10_wire) != null, "Save v10 with reserveCompanions must decode.")
	var v9_bad := v10_wire.duplicate(true)
	v9_bad["formatVersion"] = 9
	_check(SaveEnvelope.from_data(v9_bad) == null, "Save v9 must reject reserveCompanions.")

	var cont := ScenarioInteractionContinuations.safe_companion_pick([rec.companion_id], true)
	var cont_wire := cont.to_data()
	var cont_decoded := ScenarioRuntimeContinuation.from_data(cont_wire)
	_check(cont_decoded != null and cont_decoded.to_data() == cont_wire, "SAFE_COMPANION_PICK continuation must round-trip cleanly.")
	var cont_bad := cont_wire.duplicate(true)
	var cont_bad_data: Dictionary = cont_bad["data"]
	cont_bad_data["extra"] = 1
	_check(ScenarioRuntimeContinuation.from_data(cont_bad) == null, "SAFE_COMPANION_PICK must reject unknown fields.")
	session.close()
	_completed_checks += 1


func _check_2_multi_battle_exit_gate(content: RealmzContent) -> void:
	var session := _start_session(content, 4202)
	var hero := _first_character(session)
	hero.set_known_spells([PREFIX + "spell.recruit_starters", PREFIX + "spell.pick_and_summon"])

	var recruit_step := session.submit_intent(MagicIntents.cast(PREFIX + "spell.recruit_starters", hero.id, hero.id, 1))
	_check(recruit_step.state == SessionStep.State.COMPLETED, "Recruit Starters spell must complete.")
	var ember_id := _state_str(session, "recruit_starters", "firstId", "")
	var frost_id := _state_str(session, "recruit_starters", "secondId", "")
	var fire_list: Variant = _state_val(session, "recruit_starters", "fireList", [])
	_check(ember_id.begins_with("comp:") and frost_id.begins_with("comp:") and ember_id != frost_id, "Recruited companions must receive unique comp: handles.")
	var fire_match := false
	if fire_list is Array:
		var fire_arr: Array = fire_list
		fire_match = fire_arr.size() == 1 and str(fire_arr[0]) == ember_id
	_check(fire_match, "core.companion.list tag:fire must match Emberfang only.")

	_start_direct_battle(session, 9601)
	var summon_step := session.submit_intent(MagicIntents.cast(PREFIX + "spell.pick_and_summon", hero.id, hero.id, 1))
	_check(summon_step.state == SessionStep.State.WAITING_FOR_INTERACTION and summon_step.interaction != null and summon_step.interaction.kind == &"scenario_choice", "Summon spell must yield on core.ui.pick-companion.")

	# Save & reload .r2save v10 mid-picker!
	var mid_pick_wire := _encode_snapshot(session.snapshot())
	var bad_v9_pick := mid_pick_wire.duplicate(true)
	bad_v9_pick["formatVersion"] = 9
	bad_v9_pick["sessionContinuation"] = {}
	var bad_v9_game: Dictionary = bad_v9_pick["gameState"]
	bad_v9_game.erase("nextEffectSequence")
	var bad_v9_party: Dictionary = bad_v9_game["party"]
	bad_v9_party.erase("reserveCompanions")
	_check(SaveEnvelope.from_data(bad_v9_pick) == null, "Save v9 must reject safe-companion-pick continuation independently of other v10 fields.")

	# Verify tampered companionId inside SAFE_COMPANION_PICK rejects restore
	var tampered_pick := mid_pick_wire.duplicate(true)
	var tampered_vm: Dictionary = tampered_pick["scenarioVm"]
	var tampered_records: Array = tampered_vm["records"]
	var tampered_found := false
	for entry: Variant in tampered_records:
		if entry is Dictionary:
			var entry_dict: Dictionary = entry
			var op_val: Variant = entry_dict.get("data")
			if op_val is Dictionary:
				var op_dict: Dictionary = op_val
				var cont_val: Variant = op_dict.get("continuation")
				if cont_val is Dictionary:
					var cdict: Dictionary = cont_val
					if cdict.get("kind") == "safe-companion-pick":
						var cdata: Dictionary = cdict["data"]
						cdata["companionIds"] = ["comp:999999"]
						tampered_found = true
	_check(tampered_found, "Tamper test must locate safe-companion-pick continuation in schema-5 records.")
	var tampered_env := SaveEnvelope.from_data(JSON.parse_string(JSON.stringify(tampered_pick)))
	if tampered_env != null:
		var tamper_sess := GameSession.new()
		_check(tamper_sess.restore(content, tampered_env).state == SessionStep.State.FAILED, "Tampered SAFE_COMPANION_PICK referencing missing companion must reject restore.")
		tamper_sess.close()

	session.close()
	session = _restore_from_wire(content, mid_pick_wire)
	_check(session != null, "Mid-picker session restore must succeed.")
	if session == null:
		return

	var pending_req := session.view().pending_interaction
	_check(pending_req != null and pending_req.kind == &"scenario_choice", "Restored session must retain pending companion-picker choice.")

	# Out-of-range choice must reject cleanly without losing pending picker
	var bad_resp := session.respond(InteractionResponse.indexed_choice(pending_req, 99))
	_check(bad_resp.state == SessionStep.State.FAILED and session.view().pending_interaction != null, "Out-of-range companion pick must reject cleanly while keeping picker pending.")

	# Pick Emberfang (index 0)
	var picked_step := session.respond(InteractionResponse.indexed_choice(pending_req, 0))
	_check(picked_step.state == SessionStep.State.COMPLETED, "Answering companion picker must complete summon hook (got: %s)." % picked_step.error_message)
	_check(_state_str(session, "pick_and_summon", "pickedId", "") == ember_id, "Picked ID must equal Emberfang.")
	_check(_state_bool(session, "pick_and_summon", "summonOk", false), "core.companion.summon must return true.")
	_check(_state_bool(session, "pick_and_summon", "isActive", false), "core.companion.is-active must return true.")

	var ember := session._context.state.party.companion_by_id(ember_id)
	_check(ember != null and ember.active_on_battlefield and not ember.battlefield_instance_id.is_empty(), "Emberfang must be linked to battlefield instance.")
	var live_ember := session._context.state.combat.roster.monster_by_id(ember.battlefield_instance_id)
	_check(live_ember != null and live_ember.companion_id == ember_id and live_ember.summoned and not live_ember.traitor and live_ember.classic_route_id == 0, "Live battlefield companion must carry exact summoned/companion_id/route invariants.")
	_check(session._context.state.combat.battlefield.actors.has_actor(live_ember.id), "Summoned companion must occupy battlefield tile.")
	_check(session._context.rules.status_effects.has_effect(session._context.state, "mon:" + live_ember.id, PREFIX + "effect.battle_frenzy"), "combatOnly buff must be active on summoned companion.")

	# Mid-battle damage + XP grant on summoned companion
	var dmg_events: Array[DomainEvent] = []
	var hp_before := live_ember.current_health
	live_ember.current_health = maxi(1, hp_before - 7)
	var expected_hp := live_ember.current_health
	var new_xp := session._context.rules.companions.grant_companion_xp(session._context.state, ember_id, 250, dmg_events)
	_check(new_xp == 250, "grant_companion_xp must return 250.")
	_check(session._context.rules.companions.companion_hp(session._context.state, ember_id) == expected_hp, "companion_hp must report live battlefield HP while summoned.")

	# Verify mid-battle save with active companion also validates & fails on v9
	var mid_battle_wire := _encode_snapshot(session.snapshot())
	var bad_v9_mid := mid_battle_wire.duplicate(true)
	bad_v9_mid["formatVersion"] = 9
	_check(SaveEnvelope.from_data(bad_v9_mid) == null, "Save v9 must reject companionId on battlefield monster.")

	# Defeat all enemies to trigger natural Battle 1 completion + automatic writeback
	for mon: MonsterState in session._context.state.combat.roster.monsters():
		if mon.traitor:
			mon.current_health = 0
	var end_events: Array[DomainEvent] = []
	var resolved := session._context.rules.combat_flow.rounds.finish_if_resolved(session._context.state, content, end_events)
	_check(resolved and session._context.state.combat.completed, "Battle 1 must complete cleanly.")
	_check(session._context.rules.combat_flow.rounds.ally_selection_payload(session._context.state, content).is_empty(), "Persistent companions must never enter Classic post-battle ally selection.")
	_check(session._context.state.party.allies().is_empty(), "Party allies must remain empty after companion battle.")
	_check(not ember.active_on_battlefield and ember.battlefield_instance_id.is_empty(), "Battle end must clear companion battlefield link.")
	_check(ember.monster_state.current_health == expected_hp, "Battle end writeback must preserve exact damaged HP (%d vs %d)." % [ember.monster_state.current_health, expected_hp])
	_check(ember.experience == 250, "Battle end writeback must preserve earned XP (250).")
	_check(ember.monster_state.active_effects.is_empty(), "Battle end writeback must clear combatOnly status effects.")
	_check(session._context.state.combat.roster.monster_by_id(live_ember.id) == null, "Battle end must remove companion actor from combat roster.")

	# Clear completed battle, save & reload .r2save v10 BETWEEN battles
	session._context.state.combat = null
	var between_wire := _encode_snapshot(session.snapshot())
	session.close()
	session = _restore_from_wire(content, between_wire)
	_check(session != null, "Between-battles save/reload must succeed.")
	if session == null:
		return

	var restored_ember := session._context.state.party.companion_by_id(ember_id)
	_check(restored_ember != null and restored_ember.monster_state.current_health == expected_hp and restored_ember.experience == 250 and restored_ember.nickname == "Emberfang", "Reloaded companion between battles must preserve exact HP, XP, and nickname.")

	# Start Battle 2 and re-summon Emberfang
	_start_direct_battle(session, 9602)
	var b2_events: Array[DomainEvent] = []
	var resummoned := session._context.rules.companions.summon_companion(session._context.state, content, ember_id, Vector2i(4, 4), b2_events)
	_check(resummoned, "Re-summoning Emberfang in Battle 2 must succeed.")
	var b2_live := session._context.state.combat.roster.monster_by_id(restored_ember.battlefield_instance_id)
	_check(b2_live != null and b2_live.current_health == expected_hp and restored_ember.experience == 250, "Battle 2 re-summoned Emberfang must carry exact preserved HP (%d) and XP (250)." % expected_hp)
	session.close()
	_completed_checks += 1


func _check_3_ko_policies_fainted_and_permanent_death(content: RealmzContent) -> void:
	var session := _start_session(content, 4303)
	var rules := session._context.rules
	var state := session._context.state
	var events: Array[DomainEvent] = []

	var phoenix := rules.companions.recruit_companion(state, content, PREFIX + "monster.ember_wolf", "Phoenix", CompanionRecord.KO_FAINTED_IN_RESERVE, CompanionRecord.CONTROL_TACTICAL_AI, ["immortal"], session._context.rng, events)
	var mortal := rules.companions.recruit_companion(state, content, PREFIX + "monster.ember_wolf", "Mortal", CompanionRecord.KO_PERMANENT_DEATH, CompanionRecord.CONTROL_TACTICAL_AI, ["fragile"], session._context.rng, events)
	_check(phoenix != null and mortal != null, "Both KO-test companions must recruit.")

	_start_direct_battle(session, 9601)
	_check(rules.companions.summon_companion(state, content, phoenix.companion_id, Vector2i(4, 4), events), "Phoenix must summon.")
	_check(rules.companions.summon_companion(state, content, mortal.companion_id, Vector2i(5, 4), events), "Mortal must summon.")

	# Apply combatOnly buff to Phoenix before lethal hit
	rules.status_effects.apply_effect(state, content, "mon:" + phoenix.battlefield_instance_id, PREFIX + "effect.battle_frenzy", 4, 1, "char:pc.hero", session._context.rng, events)
	var phoenix_live_id := phoenix.battlefield_instance_id
	var mortal_live_id := mortal.battlefield_instance_id

	# Lethal hit on Phoenix via core.actor.damage
	var api := session._context.runtime_api
	var dmg_p := api.execute_safe("core.actor.damage", {"actor": "mon:" + phoenix_live_id, "amount": 999, "damageType": "physical"}, "req:dmg:p")
	_check(dmg_p.state == ScenarioRuntimeOperationResult.State.COMPLETED, "Lethal core.actor.damage on Phoenix must complete.")
	_check(not phoenix.active_on_battlefield and phoenix.battlefield_instance_id.is_empty(), "Fainted Phoenix must be cleared from battlefield link immediately.")
	_check(phoenix.fainted and phoenix.monster_state.current_health == 0, "fainted-in-reserve KO must set fainted=true and current_health=0.")
	_check(phoenix.monster_state.active_effects.is_empty(), "KO must clear clearOnDeath and combatOnly effects.")
	_check(state.combat.roster.monster_by_id(phoenix_live_id) == null and not state.combat.battlefield.actors.has_actor(phoenix_live_id), "Fainted Phoenix must be removed from combat roster and battlefield.")
	_check(not rules.companions.summon_companion(state, content, phoenix.companion_id, Vector2i(4, 4), events), "Summoning a fainted companion must be rejected.")

	var heal_no_revive := rules.companions.heal_companion(state, phoenix.companion_id, 10, false, events)
	_check(heal_no_revive == 0 and phoenix.fainted, "heal_companion(..., revive=false) must not revive a fainted companion.")
	var heal_revive := rules.companions.heal_companion(state, phoenix.companion_id, 12, true, events)
	_check(heal_revive > 0 and not phoenix.fainted and phoenix.monster_state.current_health == heal_revive, "heal_companion(..., revive=true) must revive Phoenix.")
	_check(rules.companions.summon_companion(state, content, phoenix.companion_id, Vector2i(4, 4), events), "Revived Phoenix must summon again cleanly.")

	# Lethal hit on Mortal (permanent-death)
	var dmg_m := api.execute_safe("core.actor.damage", {"actor": "mon:" + mortal_live_id, "amount": 999, "damageType": "physical"}, "req:dmg:m")
	_check(dmg_m.state == ScenarioRuntimeOperationResult.State.COMPLETED, "Lethal core.actor.damage on Mortal must complete.")
	_check(state.party.companion_by_id(mortal.companion_id) == null, "permanent-death KO must erase Mortal from reserve_companions.")
	_check(state.combat.roster.monster_by_id(mortal_live_id) == null and not state.combat.battlefield.actors.has_actor(mortal_live_id), "Permanently lost Mortal must be removed from combat roster and battlefield.")

	# Mid-battle save/reload right after KO mutations must remain 100% consistent
	var post_ko_wire := _encode_snapshot(session.snapshot())
	session.close()
	var reloaded := _restore_from_wire(content, post_ko_wire)
	_check(reloaded != null and reloaded._context.state.party.companion_by_id(phoenix.companion_id) != null and reloaded._context.state.party.companion_by_id(mortal.companion_id) == null, "Post-KO mid-battle save/reload must stay consistent.")
	if reloaded != null:
		reloaded.close()
	_completed_checks += 1


func _check_4_dismiss_transform_release_and_cancel(content: RealmzContent) -> void:
	var session := _start_session(content, 4404)
	var rules := session._context.rules
	var state := session._context.state
	var hero := _first_character(session)
	hero.set_known_spells([PREFIX + "spell.pick_cancel"])
	var events: Array[DomainEvent] = []

	var cub := rules.companions.recruit_companion(state, content, PREFIX + "monster.ember_wolf", "Sparky", CompanionRecord.KO_FAINTED_IN_RESERVE, CompanionRecord.CONTROL_TACTICAL_AI, ["starter"], session._context.rng, events)
	_check(cub != null, "Cub must recruit.")
	rules.companions.grant_companion_xp(state, cub.companion_id, 100, events)
	_start_direct_battle(session, 9601)
	_check(rules.companions.summon_companion(state, content, cub.companion_id, Vector2i(4, 4), events), "Cub must summon.")

	# Release must reject while active on battlefield
	_check(not rules.companions.release_companion(state, cub.companion_id, events), "release_companion must fail while companion is active on battlefield.")

	var live_cub := state.combat.roster.monster_by_id(cub.battlefield_instance_id)
	var old_max := live_cub.maximum_health
	var damaged_hp := maxi(1, old_max / 2)
	live_cub.current_health = damaged_hp
	rules.status_effects.apply_effect(state, content, "mon:" + live_cub.id, PREFIX + "effect.battle_frenzy", 4, 1, "char:pc.hero", session._context.rng, events)

	# Mid-battle dismiss
	_check(rules.companions.dismiss_companion(state, content, cub.companion_id, session._context.rng, events), "dismiss_companion must succeed.")
	_check(not cub.active_on_battlefield and cub.battlefield_instance_id.is_empty(), "Dismissed cub must return to reserve.")
	_check(cub.monster_state.current_health == damaged_hp and cub.monster_state.active_effects.is_empty(), "Dismiss must preserve damaged HP and clear combatOnly buffs.")
	_check(state.combat.roster.monster_by_id(live_cub.id) == null and not state.combat.battlefield.actors.has_actor(live_cub.id), "Dismiss must free battlefield tile and remove roster entry.")

	# Mid-battle save/reload after dismiss
	var post_dismiss_wire := _encode_snapshot(session.snapshot())
	session.close()
	session = _restore_from_wire(content, post_dismiss_wire)
	_check(session != null, "Post-dismiss mid-battle save/reload must succeed.")
	if session == null:
		return
	state = session._context.state
	rules = session._context.rules
	hero = _first_character(session)
	cub = state.party.companion_by_id(cub.companion_id)

	# Transform cub into Frost Lynx with keepDamageRatio = true
	var pre_hp := cub.monster_state.current_health
	var pre_max := cub.monster_state.maximum_health
	_check(rules.companions.transform_companion(state, content, cub.companion_id, PREFIX + "monster.frost_lynx", true, session._context.rng, events), "transform_companion must succeed.")
	var new_max := cub.monster_state.maximum_health
	var expected_scaled := clampi((pre_hp * new_max) / maxi(1, pre_max), 1, new_max)
	_check(cub.monster_state.definition_id == PREFIX + "monster.frost_lynx", "Transform must update monster definition ID.")
	_check(cub.monster_state.current_health == expected_scaled, "Transform keepDamageRatio must scale HP deterministically (%d vs %d)." % [cub.monster_state.current_health, expected_scaled])
	_check(cub.nickname == "Sparky" and cub.experience == 100 and cub.bond_tags == ["starter"], "Transform must preserve nickname, XP, and bond tags.")

	# Test pick-companion Cancel option returns ""
	var cancel_step := session.submit_intent(MagicIntents.cast(PREFIX + "spell.pick_cancel", hero.id, hero.id, 1))
	_check(cancel_step.state == SessionStep.State.WAITING_FOR_INTERACTION and cancel_step.interaction != null, "Pick-or-cancel spell must yield.")
	var cancel_done := session.respond(InteractionResponse.indexed_choice(cancel_step.interaction, 1))
	_check(cancel_done.state == SessionStep.State.COMPLETED and _state_str(session, "pick_only_cancel", "pickedId", "nonempty") == "", "Cancelling core.ui.pick-companion must resume with empty string.")

	# Release cub from reserve
	_check(rules.companions.release_companion(state, cub.companion_id, events), "release_companion must succeed when companion is in reserve.")
	_check(state.party.companion_by_id(cub.companion_id) == null, "Released companion must be removed from reserve_companions.")
	session.close()
	_completed_checks += 1


func _check_5_classic_zero_regression(base: RealmzContent) -> void:
	var session := _start_session(base, 4505)
	var wire := _encode_snapshot(session.snapshot())
	var game_wire: Dictionary = wire["gameState"]
	var party_wire: Dictionary = game_wire["party"]
	_check(not party_wire.has("reserveCompanions"), "Classic saves with no companions must omit reserveCompanions.")
	var recruited := session._context.rules.companions.recruit_companion(session._context.state, base, base.combat.definitions()[0].id, "Blocked", CompanionRecord.KO_FAINTED_IN_RESERVE, CompanionRecord.CONTROL_TACTICAL_AI, [], session._context.rng, [])
	_check(recruited == null, "Companion recruitment must fail when package lacks realmz.scenario.companions-v1.")
	session.close()
	_completed_checks += 1


func _check_6_e2e_seam_contracts(content: RealmzContent) -> void:
	# 1. Malformed stateDefinitions must be rejected by PackageScenarioDecoder
	var bad_dec := PackageScenarioDecoder.new()
	var bad_doc := {
		"schemaVersion": 8,
		"applicationHooks": {"startGame": null, "partyDeath": null, "endAdventure": null, "shop": null, "temple": null},
		"programs": [],
		"scenarioActions": [],
		"stateDefinitions": [{"scope": "campaign", "name": "bad_type", "valueType": "int", "defaultValue": "oops", "description": ""}],
		"migrations": [],
	}
	_check(bad_dec.decode_scenario(bad_doc, CAMPAIGN_ID, false) == null, "PackageScenarioDecoder must reject stateDefinitions with mismatched defaultValue type.")

	# 2. Declared stateDefinitions default + JSON integer literal normalization + cross-action shared global owner
	var session := _start_session(content, 4606)
	var hero := _first_character(session)
	hero.set_known_spells([PREFIX + "spell.inc_shared_casts"])
	var cast_step := session.submit_intent(MagicIntents.cast(PREFIX + "spell.inc_shared_casts", hero.id, hero.id, 1))
	_check(cast_step.state == SessionStep.State.COMPLETED, "Spell incrementing declared stateDefinition from default 0 must succeed.")
	var casts_val: Variant = session._context.scenario_action_state.read("campaign", "global", "shared_casts", null)
	var casts_ok := false
	if casts_val is int:
		var casts_int: int = casts_val
		casts_ok = casts_int == 1 and SafeExpressionEvaluator.value_matches_type(casts_val, &"int")
	_check(casts_ok, "JSON integer literal and declared stateDefinition must preserve TYPE_INT (got %s, typeof=%d)." % [str(casts_val), typeof(casts_val)])

	# 3. Item onUse hook exposes targetCoord across .r2save v10 yield/resume and reads shared campaign state
	var events: Array[DomainEvent] = []
	var wolf := session._context.rules.companions.recruit_companion(session._context.state, content, PREFIX + "monster.ember_wolf", "Bramble", CompanionRecord.KO_FAINTED_IN_RESERVE, CompanionRecord.CONTROL_TACTICAL_AI, [], session._context.rng, events)
	_check(wolf != null, "Companion must recruit for horn item test.")
	var horn_def := content.items.item_by_id(PREFIX + "item.companion_horn")
	var horn_inst := session._context.rules.inventory.add_item(hero, horn_def, "inst.stage_d.horn", true)
	_start_direct_battle(session, 9601)
	var use_step := session.submit_intent(InventoryIntents.use_on_target(horn_inst.id, hero.id, "", [], Vector2i(4, 4)))
	_check(use_step.state == SessionStep.State.WAITING_FOR_INTERACTION and use_step.interaction != null, "Item onUse pick-companion must yield.")
	if use_step.state == SessionStep.State.WAITING_FOR_INTERACTION and use_step.interaction != null:
		var mid_wire := _encode_snapshot(session.snapshot())
		session.close()
		session = _restore_from_wire(content, mid_wire)
		_check(session != null, "Item onUse mid-picker .r2save v10 must restore cleanly.")
		if session != null:
			var pending := session.view().pending_interaction
			var done := session.respond(InteractionResponse.indexed_choice(pending, 0))
			_check(done.state == SessionStep.State.COMPLETED, "Item onUse resume with ctx.targetCoord must succeed: %s" % done.error_message)
			var restored_wolf := session._context.state.party.companion_by_id(wolf.companion_id)
			var observed: Variant = session._context.scenario_action_state.read("campaign", PREFIX + "action.horn_item_use", "observedCasts", null)
			var observed_ok := false
			if observed is int:
				var observed_int: int = observed
				observed_ok = observed_int == 1
			_check(restored_wolf != null and restored_wolf.active_on_battlefield, "Companion must summon at ctx.targetCoord from item onUse.")
			_check(observed_ok, "Second action must observe shared declared campaign stateDefinition value 1 (got %s)." % str(observed))
	if session != null:
		session.close()

	# 4. ClassicMediaCatalog.asset_by_id resolves exact cicn:<id> / pict:<id> form overlay resource references
	var app_catalog := ApplicationMediaCatalog.new()
	var classic_media := ClassicMediaCatalog.new(null, app_catalog, _app_media)
	var portrait := classic_media.asset_by_id("cicn:257")
	var icon := classic_media.asset_by_id("cicn:9000")
	_check(portrait != null and portrait.id == "realmz-portrait-257", "ClassicMediaCatalog.asset_by_id('cicn:257') must resolve exact portrait resource.")
	_check(icon != null and icon.id == "realmz-combat-icon-9000", "ClassicMediaCatalog.asset_by_id('cicn:9000') must resolve exact combat icon resource.")
	_check(classic_media.asset_by_id("cicn:01") == null and classic_media.asset_by_id("bogus:257") == null, "Malformed exact resource keys must resolve to null.")
	_app_media = null

	# 5. PackageStatusEffectDecoder strictly enforces the 17 canonical lockedSlots slugs
	var form_base := {
		"id": PREFIX + "effect.slot_check",
		"name": "Slot Check",
		"description": "",
		"iconResource": "cicn:9000",
		"kind": "form",
		"tags": [],
		"combatOnly": false,
		"clearOnDeath": true,
		"durationUnit": "rounds",
		"defaultDuration": 3,
		"stackMode": "refresh",
		"maxStacks": 1,
		"formPriority": 1,
		"impliesConditions": [],
		"formOverlay": {
			"portraitResource": "cicn:257",
			"combatIconResource": "cicn:9000",
			"suppressEquipment": false,
			"lockedSlots": ["weapon", "shield"],
			"statOverrides": {},
			"attackOverrides": [],
			"grantedSpells": [],
			"suppressedSpellSchools": [],
		},
		"modifiers": [],
		"hooks": {},
	}
	var good_slot_dec := PackageStatusEffectDecoder.new()
	_check(good_slot_dec.decode_status_effects([form_base], CAMPAIGN_ID, true) != null, "Canonical lockedSlots ['weapon', 'shield'] must decode.")
	var bad_form: Dictionary = form_base.duplicate(true)
	var bad_overlay: Dictionary = bad_form["formOverlay"]
	bad_overlay["lockedSlots"] = ["main_hand", "off_hand"]
	var bad_slot_dec := PackageStatusEffectDecoder.new()
	_check(bad_slot_dec.decode_status_effects([bad_form], CAMPAIGN_ID, true) == null, "Non-canonical lockedSlots ['main_hand', 'off_hand'] must be rejected.")
	_completed_checks += 1


func _run_all() -> int:
	var base := _load_base_fixture()
	if base != null:
		_check_5_classic_zero_regression(base)
		var content := _build_stage_d_content(base)
		if content != null:
			_check_1_capability_gates_and_v9_rejection(content)
			_check_2_multi_battle_exit_gate(content)
			_check_3_ko_policies_fainted_and_permanent_death(content)
			_check_4_dismiss_transform_release_and_cancel(content)
			_check_6_e2e_seam_contracts(content)
	_check(_completed_checks == 6, "Expected all 6 Stage D checks to complete, got %d." % _completed_checks)
	if not _failures.is_empty():
		for message: String in _failures:
			printerr("STAGE_D_FAIL: %s" % message)
		return 1
	print("STAGE_D_COMPANIONS_PROBE_OK checks=%d" % _completed_checks)
	return 0


func _quit_cleanly(code: int) -> void:
	quit(code)


func _initialize() -> void:
	var code := _run_all()
	call_deferred("_quit_cleanly", code)
