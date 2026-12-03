## Verifies Stage C StatusEffect engine, trait composition, Phase 3 Hook Bus, and .r2save v10 continuations.
## `stage_c_domain_hooks_probe.gd` loads and runs these checks.

extends RefCounted

const FIXTURE_PATH: String = "res://tests/fixtures/packages/realmz2-synthetic-fixture.realmz2"
const CAMPAIGN_ID: String = "realmz2-synthetic-fixture"
const PREFIX: String = "scenario.realmz2-synthetic-fixture."

var _failures: Array[String] = []
var _completed_checks: int = 0


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _encode_snapshot(snap: SessionSnapshot) -> Dictionary:
	var envelope := SaveEnvelope.from_snapshot(snap)
	return {} if envelope == null else envelope.to_data()


func _dict_int(data: Dictionary, key: String, fallback: int = 0) -> int:
	var value: Variant = data.get(key, fallback)
	return value if value is int else fallback


func _dict_bool(data: Dictionary, key: String, fallback: bool = false) -> bool:
	var value: Variant = data.get(key, fallback)
	return value if value is bool else fallback


func _dict_str(data: Dictionary, key: String, fallback: String = "") -> String:
	var value: Variant = data.get(key, fallback)
	return value if value is String else fallback


func _ret_inst(expr: Variant) -> Dictionary:
	return {"kind": "return", "value": expr}


func _set_persist(name: String, expr: Dictionary) -> Dictionary:
	return {"kind": "setValue", "scope": "persistent", "stateScope": "campaign", "ownerId": null, "name": name, "value": expr}


func _call_inst(action_id: String, arguments: Dictionary, result_name: Variant) -> Dictionary:
	return {"kind": "callScenarioAction", "actionId": action_id, "arguments": arguments, "result": result_name}


func _op_inst(capability: String, arguments: Dictionary, result_name: Variant) -> Dictionary:
	return {"kind": "operation", "capability": capability, "arguments": arguments, "result": result_name}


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
		"category": "rules",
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


func _scenario_action_records() -> Array[Dictionary]:
	return [
		# Cast Dire Bear Form
		_action_record("cast_dire_bear", "Cast Dire Bear", "public", ["spell"], ["core.effect.apply"], "spell-cast-outcome", [
			_op_inst("core.effect.apply", {"target": _var_ctx("caster"), "effectId": _lit(PREFIX + "effect.dire_bear"), "duration": _lit(5), "intensity": _lit(1), "source": _var_ctx("caster")}, "inst"),
			_ret_inst(_rec({"skipDefaultEffect": _lit(true)})),
		]),
		# Cast Dispel Form
		_action_record("cast_dispel_form", "Cast Dispel Form", "public", ["spell"], ["core.effect.dispel-tag"], "spell-cast-outcome", [
			_op_inst("core.effect.dispel-tag", {"target": _var_ctx("caster"), "tag": _lit("shapeshift"), "maxCount": _lit(1)}, "cnt"),
			_ret_inst(_rec({"skipDefaultEffect": _lit(true)})),
		]),
		# onApply Dire Bear: increments persistent counter & writes payload
		_action_record("on_bear_apply", "On Bear Apply", "public", ["rule-modifier"], ["core.effect.write-payload"], "void", [
			_set_persist("appliedCount", _lit(1)),
			_op_inst("core.effect.write-payload", {"instance": _var_ctx("effect"), "key": _lit("formNote"), "value": _lit("ursine")}, "wrote"),
			_ret_inst(null),
		]),
		# onDispel Dire Bear
		_action_record("on_bear_dispel", "On Bear Dispel", "public", ["rule-modifier"], [], "void", [
			_set_persist("dispelledCount", _lit(1)),
			_ret_inst(null),
		]),
		# onTurnStart Eldritch Madness -> 3 mental damage
		_action_record("on_madness_turn", "On Madness Turn", "public", ["rule-modifier"], ["core.actor.damage"], "rule-modifier", [
			_op_inst("core.actor.damage", {"actor": _var_ctx("actor"), "amount": _lit(3), "damageType": _lit("mental"), "source": _var_ctx("actor")}, "dealt"),
			_ret_inst(_rec({})),
		]),
		# onExpire Eldritch Madness
		_action_record("on_madness_expire", "On Madness Expire", "public", ["rule-modifier"], [], "void", [
			_set_persist("expiredCount", _lit(1)),
			_ret_inst(null),
		]),
		# onBattleStart / onBattleEnd / chooseAiAction
		_action_record("on_battle_start", "On Battle Start", "public", ["rule-modifier"], [], "void", [
			_set_persist("startedCount", _lit(1)),
			_ret_inst(null),
		]),
		_action_record("on_battle_end", "On Battle End", "public", ["rule-modifier"], [], "void", [
			_set_persist("endedCount", _lit(1)),
			_ret_inst(null),
		]),
		_action_record("ai_pass", "AI Pass", "public", ["monster-ai"], [], "monster-decision", [
			_ret_inst(_rec({"kind": _lit("pass")})),
		]),
		# Thorns onAfterDamage: retaliate 2 physical damage against source
		_action_record("on_thorns", "On Thorns", "public", ["rule-modifier"], ["core.actor.damage"], "void", [
			_op_inst("core.actor.damage", {"actor": _var_ctx("source"), "amount": _lit(2), "damageType": _lit("physical"), "source": _var_ctx("target")}, "retaliated"),
			_ret_inst(null),
		]),
		# Interactive Arcane Choice (onCast with core.ui.pick-list)
		_action_record("cast_arcane_choice", "Cast Arcane Choice", "public", ["spell"], ["core.ui.pick-list", "core.effect.apply"], "spell-cast-outcome", [
			_op_inst("core.ui.pick-list", {"prompt": _lit("Choose fate"), "labels": _arr([_lit("Cancel and Refund"), _lit("Empower")])}, "picked"),
			{"kind": "jumpIfFalse", "condition": {"kind": "binary", "operator": "==", "left": _var_local("picked"), "right": _lit(0)}, "target": 3},
			_ret_inst(_rec({"cancel": _lit(true), "refundSp": _lit(true)})),
			_op_inst("core.effect.apply", {"target": _var_ctx("caster"), "effectId": _lit(PREFIX + "effect.battle_aura"), "duration": _lit(5), "intensity": _lit(1)}, "buff"),
			_ret_inst(_rec({"skipDefaultEffect": _lit(true)})),
		]),
		# Interactive Relic Box (onUse with core.ui.pick-list)
		_action_record("use_relic_box", "Use Relic Box", "public", ["item"], ["core.ui.pick-list", "core.effect.apply"], "item-outcome", [
			_op_inst("core.ui.pick-list", {"prompt": _lit("Open relic?"), "labels": _arr([_lit("Keep Sealed"), _lit("Unleash")])}, "picked"),
			{"kind": "jumpIfFalse", "condition": {"kind": "binary", "operator": "==", "left": _var_local("picked"), "right": _lit(0)}, "target": 3},
			_ret_inst(_rec({"cancel": _lit(true)})),
			_op_inst("core.effect.apply", {"target": _var_ctx("actor"), "effectId": _lit(PREFIX + "effect.battle_aura"), "duration": _lit(5), "intensity": _lit(1)}, "buff"),
			_ret_inst(_rec({"consumeCharge": _lit(true), "skipDefaultEffect": _lit(true)})),
		]),
		# onValidate blocking with reason
		_action_record("validate_sacred", "Validate Sacred", "public", ["spell"], [], "spell-validation-outcome", [
			_ret_inst(_rec({"allow": _lit(false), "reason": _lit("Requires sacred ground.")})),
		]),
		# Oath Ring hooks
		_action_record("on_ring_equip", "On Ring Equip", "public", ["item"], [], "item-outcome", [
			_set_persist("equippedCount", _lit(1)),
			_ret_inst(_rec({"cancel": _lit(false)})),
		]),
		_action_record("on_ring_unequip", "On Ring Unequip", "public", ["item"], [], "item-outcome", [
			_ret_inst(_rec({"cancel": _lit(true), "reason": _lit("Bound by oath.")})),
		]),
		_action_record("on_ring_before_attack", "On Ring Before Attack", "public", ["rule-modifier"], [], "rule-modifier", [
			_ret_inst(_rec({"toHitDelta": _lit(15)})),
		]),
		_action_record("on_ring_before_damage", "On Ring Before Damage", "public", ["rule-modifier"], [], "rule-modifier", [
			_set_persist("owner", _var_ctx("owner")),
			_ret_inst(_rec({"amountDelta": _lit(10)})),
		]),
		# Double Damage & Pacify & TimeTick & Downed & SkipTurn
		_action_record("on_double_damage", "On Double Damage", "public", ["rule-modifier"], [], "rule-modifier", [
			_ret_inst(_rec({"amountMultiplierPct": _lit(200)})),
		]),
		_action_record("on_pacify_attack", "On Pacify Attack", "public", ["rule-modifier"], [], "rule-modifier", [
			_ret_inst(_rec({"cancel": _lit(true)})),
		]),
		_action_record("on_time_tick", "On Time Tick", "public", ["rule-modifier"], [], "void", [
			_set_persist("tickCount", _lit(1)),
			_ret_inst(null),
		]),
		_action_record("on_downed", "On Downed", "public", ["rule-modifier"], [], "void", [
			_set_persist("downedCount", _lit(1)),
			_ret_inst(null),
		]),
		_action_record("on_skip_turn", "On Skip Turn", "public", ["rule-modifier"], [], "rule-modifier", [
			_ret_inst(_rec({"skipTurn": _lit(true)})),
		]),
	]


func _empty_form_overlay() -> Dictionary:
	return {
		"portraitResource": "",
		"combatIconResource": "",
		"suppressEquipment": false,
		"lockedSlots": [],
		"statOverrides": {},
		"attackOverrides": [],
		"grantedSpells": [],
		"suppressedSpellSchools": [],
	}


func _effect_record(slug: String, display_name: String, kind_name: String) -> Dictionary:
	return {
		"id": PREFIX + "effect." + slug,
		"name": display_name,
		"description": display_name,
		"iconResource": "",
		"kind": kind_name,
		"tags": [],
		"combatOnly": false,
		"clearOnDeath": true,
		"durationUnit": "rounds",
		"defaultDuration": 3,
		"stackMode": "refresh",
		"maxStacks": 1,
		"formPriority": 0,
		"impliesConditions": [],
		"modifiers": [],
		"formOverlay": null,
		"hooks": {},
	}


func _status_effect_records() -> Array[Dictionary]:
	var dire_bear := _effect_record("dire_bear", "Dire Bear Form", "form")
	dire_bear["tags"] = ["shapeshift", "magic"]
	dire_bear["durationUnit"] = "rounds"
	dire_bear["defaultDuration"] = 5
	dire_bear["formPriority"] = 20
	dire_bear["modifiers"] = [{"stat": "brawn", "op": "add", "value": 4, "perStack": false}]
	dire_bear["hooks"] = {"onApply": PREFIX + "action.on_bear_apply", "onDispel": PREFIX + "action.on_bear_dispel"}
	dire_bear["formOverlay"] = {
		"portraitResource": "cicn:8101",
		"combatIconResource": "cicn:8201",
		"suppressEquipment": true,
		"lockedSlots": [],
		"statOverrides": {"brawn": 24, "armor": 16},
		"attackOverrides": [{"name": "Dire Claw", "attacks": 2, "diceCount": 2, "diceSides": 8, "damageBonus": 4, "range": 1, "damageType": "physical"}],
		"grantedSpells": ["scenario.spell.bear_roar"],
		"suppressedSpellSchools": ["sorcerer"],
	}

	var madness := _effect_record("eldritch_madness", "Eldritch Madness", "debuff")
	madness["tags"] = ["mind", "curse"]
	madness["durationUnit"] = "rounds"
	madness["defaultDuration"] = 2
	madness["impliesConditions"] = ["runs-away", "confused"]
	madness["hooks"] = {"onTurnStart": PREFIX + "action.on_madness_turn", "onExpire": PREFIX + "action.on_madness_expire"}

	var aura := _effect_record("battle_aura", "Battle Aura", "buff")
	aura["combatOnly"] = true
	aura["durationUnit"] = "rounds"
	aura["defaultDuration"] = 10

	var thorns := _effect_record("thorns", "Thorns", "buff")
	thorns["durationUnit"] = "rounds"
	thorns["defaultDuration"] = 5
	thorns["hooks"] = {"onAfterDamage": PREFIX + "action.on_thorns"}

	var double_dmg := _effect_record("double_damage", "Double Damage", "buff")
	double_dmg["durationUnit"] = "rounds"
	double_dmg["defaultDuration"] = 5
	double_dmg["hooks"] = {"onBeforeDamage": PREFIX + "action.on_double_damage"}

	var pacify := _effect_record("pacify_attack", "Pacify", "debuff")
	pacify["durationUnit"] = "rounds"
	pacify["defaultDuration"] = 3
	pacify["hooks"] = {"onBeforeAttack": PREFIX + "action.on_pacify_attack"}

	var venom := _effect_record("stack_venom", "Stacking Venom", "debuff")
	venom["durationUnit"] = "rounds"
	venom["defaultDuration"] = 3
	venom["stackMode"] = "add-stacks"
	venom["maxStacks"] = 5

	var ward := _effect_record("max_ward", "Max Ward", "buff")
	ward["durationUnit"] = "rounds"
	ward["defaultDuration"] = 2
	ward["stackMode"] = "max-intensity"

	var indep := _effect_record("indep_mark", "Independent Mark", "buff")
	indep["durationUnit"] = "rounds"
	indep["defaultDuration"] = 2
	indep["stackMode"] = "independent"
	indep["maxStacks"] = 5

	var travel := _effect_record("travel_blessing", "Travel Blessing", "buff")
	travel["durationUnit"] = "minutes"
	travel["defaultDuration"] = 2
	travel["hooks"] = {"onTimeTick": PREFIX + "action.on_time_tick"}

	var berserk := _effect_record("berserk_rage", "Berserk Rage", "debuff")
	berserk["durationUnit"] = "rounds"
	berserk["defaultDuration"] = 5
	berserk["clearOnDeath"] = true
	berserk["impliesConditions"] = ["berserk"]
	berserk["hooks"] = {"onActorDowned": PREFIX + "action.on_downed"}

	var soul_mark := _effect_record("soul_mark", "Soul Mark", "buff")
	soul_mark["durationUnit"] = "permanent"
	soul_mark["defaultDuration"] = 0
	soul_mark["clearOnDeath"] = false

	var skip_turn := _effect_record("skip_turn", "Frozen Time", "debuff")
	skip_turn["durationUnit"] = "rounds"
	skip_turn["defaultDuration"] = 3
	skip_turn["hooks"] = {"onTurnStart": PREFIX + "action.on_skip_turn"}

	return [dire_bear, madness, aura, thorns, double_dmg, pacify, venom, ward, indep, travel, berserk, soul_mark, skip_turn]


func _augmented_battles(base_battles: Array[BattleDefinition], _monsters: Array[MonsterDefinition]) -> Array[BattleDefinition]:
	var battles: Array[BattleDefinition] = base_battles.duplicate()
	var slots: Array[BattleMonsterSlotDefinition] = [BattleMonsterSlotDefinition.new(Vector2i(14, 14), "scenario.monster.hook_sentinel", false)]
	var battle := BattleDefinition.new("scenario.battle.901", 901, slots, 0, 0, 0, 0)
	battles.append(battle)
	return battles


func _augmented_monsters(base_monsters: Array[MonsterDefinition]) -> Array[MonsterDefinition]:
	var monsters: Array[MonsterDefinition] = base_monsters.duplicate()
	var empty_ints: Array[int] = []
	var empty_strings: Array[String] = []
	var attacks: Array[MonsterAttackDefinition] = [MonsterAttackDefinition.new(1, 2, 0)]
	var sentinel := MonsterDefinition.new("scenario.monster.hook_sentinel", 901, "Hook Sentinel", 3, 0, 12, 4, 20, [0, 0, 0, 0, 0, 0], [20, 20, 20, 20, 20, 20, 20, 20], [0, 0, 0, 0, 0, 0], empty_ints, empty_strings, empty_strings, attacks)
	sentinel.traitor = true
	sentinel.size = 1
	sentinel.movement_max = 10
	sentinel.script_hooks = {
		"chooseAiAction": PREFIX + "action.ai_pass",
		"onBattleStart": PREFIX + "action.on_battle_start",
		"onBattleEnd": PREFIX + "action.on_battle_end",
	}
	monsters.append(sentinel)
	return monsters


func _augmented_items(base_items: Array[ItemDefinition], usable_low: int, usable_high: int) -> Array[ItemDefinition]:
	var items: Array[ItemDefinition] = base_items.duplicate()
	var sword := ItemDefinition.new("scenario.item.iron_blade", 9801, "Iron Blade")
	sword.item_type = 2
	sword.vs_small = 6
	sword.damage_bonus = 2
	sword.weight = 5
	sword.item_category_mask_low = usable_low
	sword.item_category_mask_high = usable_high
	items.append(sword)

	var cloak := ItemDefinition.new("scenario.item.oak_cloak", 9802, "Oak Cloak")
	cloak.item_type = 7
	cloak.armor_bonus = 2
	cloak.weight = 3
	cloak.item_category_mask_low = usable_low
	cloak.item_category_mask_high = usable_high
	items.append(cloak)

	var relic := ItemDefinition.new("scenario.item.relic_box", 9803, "Relic Box")
	relic.item_type = 25
	relic.initial_charges = 2
	relic.drop_on_empty = false
	relic.weight = 1
	relic.item_category_mask_low = usable_low
	relic.item_category_mask_high = usable_high
	relic.script_hooks = {"onUse": PREFIX + "action.use_relic_box"}
	items.append(relic)

	var ring := ItemDefinition.new("scenario.item.oath_ring", 9804, "Oath Ring")
	ring.item_type = 0
	ring.weight = 1
	ring.item_category_mask_low = usable_low
	ring.item_category_mask_high = usable_high
	ring.script_hooks = {
		"onEquip": PREFIX + "action.on_ring_equip",
		"onUnequip": PREFIX + "action.on_ring_unequip",
		"onBeforeAttack": PREFIX + "action.on_ring_before_attack",
		"onBeforeDamage": PREFIX + "action.on_ring_before_damage",
	}
	items.append(ring)
	return items


func _augmented_spells(base_spells: Array[SpellDefinition]) -> Array[SpellDefinition]:
	var spells: Array[SpellDefinition] = base_spells.duplicate()
	var bear := SpellDefinition.new("scenario.spell.dire_bear", 2190, "Dire Bear Form")
	bear.cost = 5
	bear.in_camp = true
	bear.in_combat = true
	bear.target_type = 5
	bear.script_hooks = {"onCast": PREFIX + "action.cast_dire_bear"}
	spells.append(bear)

	var dispel := SpellDefinition.new("scenario.spell.dispel_form", 2191, "Dispel Shapeshift")
	dispel.cost = 2
	dispel.in_camp = true
	dispel.in_combat = true
	dispel.target_type = 5
	dispel.script_hooks = {"onCast": PREFIX + "action.cast_dispel_form"}
	spells.append(dispel)

	var roar := SpellDefinition.new("scenario.spell.bear_roar", 4190, "Bear Roar")
	roar.cost = 0
	roar.in_camp = true
	roar.in_combat = true
	roar.target_type = 5
	spells.append(roar)

	var choice_spell := SpellDefinition.new("scenario.spell.arcane_choice", 2192, "Arcane Choice")
	choice_spell.cost = 6
	choice_spell.in_camp = true
	choice_spell.in_combat = true
	choice_spell.target_type = 5
	choice_spell.script_hooks = {"onCast": PREFIX + "action.cast_arcane_choice"}
	spells.append(choice_spell)

	var validated := SpellDefinition.new("scenario.spell.validated_spell", 2193, "Sacred Rite")
	validated.cost = 4
	validated.in_camp = true
	validated.in_combat = true
	validated.target_type = 5
	validated.script_hooks = {"onValidate": PREFIX + "action.validate_sacred", "onCast": PREFIX + "action.cast_dire_bear"}
	spells.append(validated)
	return spells


func _has_hook_depth_cap(events: Array[DomainEvent], max_depth: int) -> bool:
	for ev: DomainEvent in events:
		if ev.kind == &"hook_depth_capped" and ev.payload.get("maxDepth") == max_depth:
			return true
	return false


func _has_event_kind(events: Array[DomainEvent], kind: StringName) -> bool:
	for ev: DomainEvent in events:
		if ev.kind == kind:
			return true
	return false


func _has_mental_damage(events: Array[DomainEvent], amount: int) -> bool:
	for ev: DomainEvent in events:
		if ev.kind == &"actor_damaged" and ev.payload.get("damageType") == "mental" and ev.payload.get("amount") == amount:
			return true
	return false


func _first_character(session: GameSession) -> CharacterState:
	return session._context.state.party.characters()[0]


func _state_int(session: GameSession, action_slug: String, key: String, fallback: int = 0) -> int:
	var value: Variant = session._context.scenario_action_state.read("campaign", PREFIX + "action." + action_slug, key, fallback)
	return value if value is int else fallback


func _pick_usable_race_caste(content: RealmzContent) -> Dictionary:
	var races := content.characters.race_definitions()
	var castes := content.characters.caste_definitions()
	for r: RaceDefinition in races:
		for c: CasteDefinition in castes:
			if c.caste_class < 1 or c.caste_class > 7:
				continue
			var low := r.item_category_mask_low & c.item_category_mask_low
			var high := r.item_category_mask_high & c.item_category_mask_high
			if low != 0 or high != 0:
				return {"race": r, "caste": c, "maskLow": low, "maskHigh": high}
	return {"race": races[0], "caste": castes[0], "maskLow": 1, "maskHigh": 0}


func _start_session(content: RealmzContent, seed_value: int) -> GameSession:
	var session := GameSession.new()
	_check(session.start(content, seed_value).state == SessionStep.State.COMPLETED, "GameSession.start must complete.")
	var pair := _pick_usable_race_caste(content)
	var race: RaceDefinition = pair["race"]
	var caste: CasteDefinition = pair["caste"]
	var portraits := content.characters.appearance_definitions(CharacterAppearanceDefinition.PORTRAIT)
	var icons := content.characters.appearance_definitions(CharacterAppearanceDefinition.COMBAT_ICON)
	var hero := CharacterState.new("pc.hero", "Aldric", 60, 60)
	hero.race_id = race.id
	hero.caste_id = caste.id
	hero.gender = 1
	hero.portrait_id = portraits[0].id if not portraits.is_empty() else "cicn:257"
	hero.combat_icon_id = icons[0].id if not icons.is_empty() else "cicn:9000"
	hero.brawn = 16
	hero.knowledge = 15
	hero.judgment = 14
	hero.agility = 15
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
	hero.maximum_spell_points = 50
	hero.spell_points = 50
	hero.maximum_load = 200
	_check(session.submit_intent(PartyIntents.import_vault_character(hero.id, "1".repeat(64), hero, content.campaign_id, content.package_hash, content.transfer_catalog)).state == SessionStep.State.COMPLETED, "Hero must import into party setup.")
	_check(session.submit_intent(PartyIntents.begin_adventure()).state == SessionStep.State.COMPLETED, "Adventure must begin cleanly.")
	return session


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


func _build_stage_c_content(base: RealmzContent) -> RealmzContent:
	var status_decoder := PackageStatusEffectDecoder.new()
	var decoded_effects: Variant = status_decoder.decode_status_effects(_status_effect_records(), CAMPAIGN_ID, true)
	if decoded_effects == null:
		_failures.append("StatusEffect decode failed: %s" % status_decoder.error_message())
		return null
	var status_effects: Dictionary = decoded_effects

	var scenario_decoder := PackageScenarioDecoder.new()
	var scenario_doc := {
		"schemaVersion": 8,
		"applicationHooks": {"startGame": null, "partyDeath": null, "endAdventure": null, "shop": null, "temple": null},
		"programs": [],
		"scenarioActions": _scenario_action_records(),
		"stateDefinitions": [],
		"migrations": [],
	}
	var scenario := scenario_decoder.decode_scenario(scenario_doc, CAMPAIGN_ID, false)
	if scenario == null:
		_failures.append("Scenario v8 decode failed: %s" % scenario_decoder.error_message())
		return null

	var pair := _pick_usable_race_caste(base)
	var usable_low: int = _dict_int(pair, "maskLow", 1)
	var usable_high: int = _dict_int(pair, "maskHigh", 0)
	var spells := _augmented_spells(base.magic.definitions())
	var items := _augmented_items(base.items.definitions(), usable_low, usable_high)
	var monsters := _augmented_monsters(base.combat.definitions())
	var battles := _augmented_battles([], monsters)

	var validator := PackageHookValidator.new()
	if not validator.validate(scenario, spells, items, monsters, status_effects, 8, true, true):
		_failures.append("Valid Stage C content failed PackageHookValidator: %s" % validator.error_message())
		return null

	base.scenario = scenario
	base.items = ItemCatalog.new(items)
	base.magic = SpellCatalog.new(spells)
	base.combat = CombatCatalog.new(monsters, battles)
	base.package_schema_version = 8
	base.status_effects = status_effects
	base.has_status_effects_capability = true
	base.has_rule_hooks_capability = true
	return base


func _check_1_schema_v8_decoders_and_yield_validation(content: RealmzContent) -> void:
	var status_decoder := PackageStatusEffectDecoder.new()
	var bad_cap_validator := PackageHookValidator.new()
	_check(not bad_cap_validator.validate(content.scenario, content.magic.definitions(), content.items.definitions(), content.combat.definitions(), content.status_effects, 8, false, true), "StatusEffect capabilities must be rejected without realmz.scenario.status-effects-v1 capability.")

	var bad_form_record: Dictionary = _effect_record("bad_form", "Bad Form", "buff")
	bad_form_record["formOverlay"] = _empty_form_overlay()
	_check(status_decoder.decode_status_effects([bad_form_record], CAMPAIGN_ID, true) == null, "Non-form StatusEffect with formOverlay must be rejected.")

	var bad_hook_record: Dictionary = _effect_record("no_hooks_cap", "No Hook Cap", "buff")
	bad_hook_record["hooks"] = {"onApply": PREFIX + "action.record_apply"}
	_check(status_decoder.decode_status_effects([bad_hook_record], CAMPAIGN_ID, false) == null, "StatusEffect hooks without rule-hooks-v1 must be rejected.")

	# Transitive yield-class enforcement: sync hook -> helper -> core.ui.pick-list MUST be rejected at load time.
	var helper_yield := _action_record(
		"helper_yield", "Helper Yield", "private", ["rule-modifier"], ["core.ui.pick-list"], "int",
		[
			_op_inst("core.ui.pick-list", {"prompt": _lit("Pick"), "labels": _arr([_lit("A"), _lit("B")])}, "choice"),
			_ret_inst(_var_local("choice")),
		]
	)
	var sync_transitive := _action_record(
		"sync_transitive", "Sync Transitive", "public", ["rule-modifier"], [], "void",
		[
			_call_inst(PREFIX + "action.helper_yield", {}, "picked"),
			_ret_inst(null),
		]
	)
	var direct_yield_sync := _action_record(
		"sync_direct", "Sync Direct", "public", ["rule-modifier"], ["core.ui.pick-list"], "void",
		[
			_op_inst("core.ui.pick-list", {"prompt": _lit("Pick"), "labels": _arr([_lit("A")])}, "picked"),
			_ret_inst(null),
		]
	)
	var scen_dec := PackageScenarioDecoder.new()
	var bad_scenario := scen_dec.decode_scenario({
		"schemaVersion": 8,
		"applicationHooks": {"startGame": null, "partyDeath": null, "endAdventure": null, "shop": null, "temple": null},
		"programs": [],
		"scenarioActions": [helper_yield, sync_transitive, direct_yield_sync],
		"stateDefinitions": [],
		"migrations": [],
	}, CAMPAIGN_ID, false)
	_check(bad_scenario != null, "Yielding helper test scenario should decode structurally.")

	var val := PackageHookValidator.new()
	var trans_effect := StatusEffectDefinition.new(PREFIX + "effect.bad_trans", "Bad Trans", &"buff")
	trans_effect.hooks = {"onTurnStart": PREFIX + "action.sync_transitive"}
	_check(not val.validate(bad_scenario, [], [], [], {trans_effect.id: trans_effect}, 8, true, true), "Synchronous hook transitively calling core.ui.pick-list must fail load validation.")

	var direct_effect := StatusEffectDefinition.new(PREFIX + "effect.bad_direct", "Bad Direct", &"buff")
	direct_effect.hooks = {"onBeforeDamage": PREFIX + "action.sync_direct"}
	_check(not val.validate(bad_scenario, [], [], [], {direct_effect.id: direct_effect}, 8, true, true), "Synchronous hook directly calling core.ui.pick-list must fail load validation.")

	# Wrong context rejection (spell action bound to onEquip).
	var bad_item := ItemDefinition.new("scenario.item.wrong-ctx", 9901, "Wrong Ctx")
	bad_item.script_hooks = {"onEquip": PREFIX + "action.cast_dire_bear"}
	_check(not val.validate(content.scenario, content.magic.definitions(), [bad_item], [], {}, 8, true, true), "Item onEquip bound to spell-only action must fail load validation.")

	# Missing grantedSpell rejection.
	var missing_grant := StatusEffectDefinition.new(PREFIX + "effect.bad_grant", "Bad Grant", &"form")
	missing_grant.form_overlay = StatusEffectDefinition.FormOverlay.new()
	missing_grant.form_overlay.granted_spells = ["scenario.spell.does-not-exist"]
	_check(not val.validate(content.scenario, content.magic.definitions(), [], [], {missing_grant.id: missing_grant}, 8, true, true), "formOverlay.grantedSpells referencing missing spell must fail load validation.")

	# .r2save < v10 rejects activeEffects.
	var session := _start_session(content, 101)
	var hero := _first_character(session)
	var applied_events: Array[DomainEvent] = []
	session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.dire_bear", 5, 1, "char:" + hero.id, session._context.rng, applied_events)
	var v10_wire := _encode_snapshot(session.snapshot())
	_check(_dict_int(v10_wire, "formatVersion", -1) == SaveEnvelope.FORMAT_VERSION and SaveEnvelope.FORMAT_VERSION == 10, "SaveEnvelope must emit formatVersion 10.")
	var v9_wire := v10_wire.duplicate(true)
	v9_wire["formatVersion"] = 9
	_check(SaveEnvelope.from_data(v9_wire) == null, "SaveEnvelope v9 must reject saves containing activeEffects.")


func _check_2_dire_bear_shapeshift_journey(content: RealmzContent) -> void:
	var session := _start_session(content, 202)
	var hero := _first_character(session)
	var sword := content.items.item_by_id("scenario.item.iron_blade")
	var cloak := content.items.item_by_id("scenario.item.oak_cloak")
	var sword_inst := session._context.rules.inventory.add_item(hero, sword, "inst.bear.sword", true)
	var cloak_inst := session._context.rules.inventory.add_item(hero, cloak, "inst.bear.cloak", true)
	var eq_sword := session.submit_intent(InventoryIntents.equip(sword_inst.id, hero.id))
	_check(eq_sword.state == SessionStep.State.COMPLETED, "Hero should equip Iron Blade before shapeshift (got: %s)." % eq_sword.error_message)

	var base_brawn := hero.brawn
	var base_armor := hero.armor
	var base_portrait := hero.portrait_id
	var base_icon := hero.combat_icon_id
	var base_sp := hero.spell_points
	hero.set_known_spells(["scenario.spell.dire_bear", "scenario.spell.dispel_form", "classic.spell.1101"])

	# Cast Dire Bear Form through ordinary public MagicIntents.cast!
	var cast_step := session.submit_intent(MagicIntents.cast("scenario.spell.dire_bear", hero.id, hero.id, 1))
	_check(cast_step.state == SessionStep.State.COMPLETED, "Dire Bear Form cast must complete cleanly.")
	_check(hero.spell_points == base_sp - 5, "Dire Bear cast must deduct exact spell points (5).")
	_check(hero.active_effects.size() == 1 and hero.active_effects[0].definition_id == PREFIX + "effect.dire_bear", "Hero must have active Dire Bear effect.")
	_check(_state_int(session, "on_bear_apply", "appliedCount", 0) == 1, "onApply lifecycle hook must run when Dire Bear is applied.")
	_check(_dict_str(hero.active_effects[0].payload, "formNote") == "ursine", "onApply core.effect.write-payload must persist payload on effect instance.")

	# Verify effective view & stats swap + equipment suppression while base CharacterState is untouched.
	var view_in_form := session.view()
	var member_view := view_in_form.party_members[0]
	_check(member_view.portrait_id == "cicn:8101" and member_view.combat_icon_id == "cicn:8201", "Dire Bear formOverlay must override portrait and combat icon in CharacterView.")
	_check(member_view.brawn == 28 and member_view.armor == 16, "Dire Bear formOverlay + modifiers must produce effective brawn=28, armor=16 (got %d, %d)." % [member_view.brawn, member_view.armor])
	_check(hero.portrait_id == base_portrait and hero.combat_icon_id == base_icon and hero.brawn == base_brawn and hero.armor == base_armor, "Dire Bear form must not mutate base CharacterState fields.")
	var attack_profile := ActorEffectiveState.character_attack_profile(hero, null, content.status_effects)
	_check(attack_profile.uses_form_override and attack_profile.name == "Dire Claw" and attack_profile.dice_count == 2 and attack_profile.dice_sides == 8, "Dire Bear attackOverrides must activate Dire Claw profile.")
	var known_in_form := ActorEffectiveState.character_known_spells(hero, content.magic, content.status_effects)
	_check(known_in_form.has("scenario.spell.bear_roar") and not known_in_form.has("classic.spell.1101"), "Dire Bear must grant Bear Roar and suppress sorcerer school.")
	_check(session.submit_intent(InventoryIntents.equip(cloak_inst.id, hero.id)).state == SessionStep.State.FAILED, "Dire Bear suppressEquipment must block equipping Oak Cloak.")
	_check(session.submit_intent(InventoryIntents.unequip(sword_inst.id, hero.id)).state == SessionStep.State.FAILED, "Dire Bear suppressEquipment must block unequipping Iron Blade.")

	# Save & reload .r2save v10 mid-form!
	var saved_wire := _encode_snapshot(session.snapshot())
	var decoded_snap := SaveEnvelope.from_data(saved_wire)
	_check(decoded_snap != null, "Mid-form .r2save v10 snapshot must decode cleanly.")
	var restored := GameSession.new()
	var restore_step := restored.restore(content, decoded_snap)
	_check(restore_step.state == SessionStep.State.COMPLETED, "Mid-form .r2save v10 must restore into fresh GameSession.")
	var r_hero := _first_character(restored)
	_check(r_hero.active_effects.size() == 1 and r_hero.active_effects[0].definition != null, "Restored active effect must bind its StatusEffectDefinition.")
	_check(_dict_str(r_hero.active_effects[0].payload, "formNote") == "ursine", "Restored active effect must retain its serialized payload.")
	var r_view := restored.view().party_members[0]
	_check(r_view.portrait_id == "cicn:8101" and r_view.brawn == 28 and r_view.armor == 16, "Restored session must project identical Dire Bear effective state.")
	_check(restored.submit_intent(InventoryIntents.equip(cloak_inst.id, r_hero.id)).state == SessionStep.State.FAILED, "Restored Dire Bear form must keep equipment suppressed.")

	# Dispel by tag "shapeshift" -> restores exact base character & fires onDispel!
	var dispel_step := restored.submit_intent(MagicIntents.cast("scenario.spell.dispel_form", r_hero.id, r_hero.id, 1))
	_check(dispel_step.state == SessionStep.State.COMPLETED, "Dispel Form cast must complete cleanly.")
	_check(r_hero.active_effects.is_empty(), "Dispel by tag 'shapeshift' must remove Dire Bear effect.")
	_check(_state_int(restored, "on_bear_dispel", "dispelledCount", 0) == 1, "onDispel lifecycle hook must run when dispelled by tag.")
	var after_view := restored.view().party_members[0]
	_check(after_view.portrait_id == base_portrait and after_view.combat_icon_id == base_icon and after_view.brawn == base_brawn and after_view.armor == base_armor, "Dispelling Dire Bear must restore exact base character art and stats.")
	_check(restored.submit_intent(InventoryIntents.equip(cloak_inst.id, r_hero.id)).state == SessionStep.State.COMPLETED, "Dispelling Dire Bear must unlock equipment slots.")
	var clean_wire := _encode_snapshot(restored.snapshot())
	var state_dict: Dictionary = clean_wire["gameState"]
	var party_dict: Dictionary = state_dict["party"]
	var chars_arr: Array = party_dict["characters"]
	var first_char_wire: Dictionary = chars_arr[0]
	_check(not first_char_wire.has("activeEffects"), "Clearing all activeEffects must omit activeEffects key from .r2save wire.")


func _check_3_composable_madness_and_combat_lifecycle(content: RealmzContent) -> void:
	var session := _start_session(content, 303)
	var hero := _first_character(session)
	var battle_step := session.apply_debug_command(SessionDebugCommand.start_battle(901))
	_check(battle_step.state == SessionStep.State.COMPLETED, "Madness test battle must start cleanly.")
	_check(_state_int(session, "on_battle_start", "startedCount", 0) >= 1, "onBattleStart hook must fire when battle begins.")
	var combat := session._context.state.combat
	var monster := combat.roster.monsters()[0]

	# Apply Eldritch Madness (impliesConditions: ["runs-away", "confused"], durationUnit: "rounds", defaultDuration: 2, onTurnStart deals 3 mental damage)
	# and a combatOnly aura on hero!
	var apply_events: Array[DomainEvent] = []
	var mad := session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.eldritch_madness", 2, 2, "mon:" + monster.id, session._context.rng, apply_events)
	var aura := session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.battle_aura", 10, 1, "char:" + hero.id, session._context.rng, apply_events)
	_check(mad != null and aura != null, "Eldritch Madness and Battle Aura must apply cleanly.")
	_check(hero.conditions.value(ConditionRules.RUNS_AWAY) == 0 and hero.conditions.value(ConditionRules.CONFUSED) == 0, "Implied madness conditions must not mutate underlying ConditionSet.")
	_check(ActorEffectiveState.has_character_condition(hero, ConditionRules.RUNS_AWAY, content.status_effects) and ActorEffectiveState.has_character_condition(hero, ConditionRules.CONFUSED, content.status_effects), "Eldritch Madness must imply both runs-away and confused.")

	# End Hero's round 1 turn -> monster passes via chooseAiAction -> round 2 starts for Hero -> triggers onTurnStart mental damage (-3 HP) AND confusion/fear forced activation!
	var hp_before := hero.current_health
	var round_events: Array[DomainEvent] = []
	session._context.rules.combat_flow.rounds.advance_turn(session._context.state, content, session._context.rng, round_events)
	var turn_res := session._context.rules.combat_flow.automation.process_monster_turns(session._context.state, content, session._context.rng, round_events)
	_check(turn_res.ok, "Advancing through monster turn to hero's madness activation must succeed.")
	var all_events: Array[DomainEvent] = []
	all_events.append_array(round_events)
	all_events.append_array(turn_res.events)
	var saw_mental_damage := _has_mental_damage(all_events, 3)
	_check(saw_mental_damage and hero.current_health <= hp_before - 3, "Eldritch Madness onTurnStart must deal 3 mental damage (hp %d -> %d)." % [hp_before, hero.current_health])
	var saw_confusion_or_flee := _has_event_kind(all_events, &"combat_confusion_resolved") or CombatActivationConditions.awaits_flee_question(combat, hero.id) or not CombatActivationConditions.accepts_commands(combat, hero, content.status_effects)
	_check(saw_confusion_or_flee, "Eldritch Madness implying runs-away + confused must drive automated confusion/fear activation.")
	# Finish any remaining round ticks so madness remaining_duration reaches 0 and expires!
	if session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.eldritch_madness"):
		var exp_events: Array[DomainEvent] = []
		for _i: int in 2:
			if session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.eldritch_madness"):
				session._context.rules.status_effects.tick_actor_turn_end(session._context.state, content, &"character", hero.id, session._context.rng, exp_events)
	_check(not session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.eldritch_madness"), "Eldritch Madness must expire cleanly after 2 rounds.")
	_check(_state_int(session, "on_madness_expire", "expiredCount", 0) >= 1, "onExpire lifecycle hook must fire when Eldritch Madness expires.")
	_check(not ActorEffectiveState.has_character_condition(hero, ConditionRules.RUNS_AWAY, content.status_effects) and not ActorEffectiveState.has_character_condition(hero, ConditionRules.CONFUSED, content.status_effects), "Expired Eldritch Madness must clear implied Fear and Confusion.")

	# End battle -> verify onBattleEnd fires AND combatOnly Battle Aura is cleared!
	if session._context.state.combat != null and not session._context.state.combat.completed:
		var win_step := session.apply_debug_command(SessionDebugCommand.win_battle())
		_check(win_step.state == SessionStep.State.COMPLETED or win_step.state == SessionStep.State.WAITING_FOR_INTERACTION, "Debug battle win must finish combat.")
	_check(_state_int(session, "on_battle_end", "endedCount", 0) >= 1, "onBattleEnd hook must fire when combat completes.")
	_check(not session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.battle_aura"), "combatOnly effects must automatically expire when battle ends.")


func _check_4_reentrancy_depth_cap(content: RealmzContent) -> void:
	var session := _start_session(content, 404)
	var hero := _first_character(session)
	hero.maximum_health = 200
	hero.current_health = 200
	var battle_step := session.apply_debug_command(SessionDebugCommand.start_battle(901))
	_check(battle_step.state == SessionStep.State.COMPLETED, "Thorns test battle must start.")
	var monster := session._context.state.combat.roster.monsters()[0]
	monster.maximum_health = 200
	monster.current_health = 200
	var setup_events: Array[DomainEvent] = []
	session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.thorns", 5, 1, "char:" + hero.id, session._context.rng, setup_events)
	session._context.rules.status_effects.apply_effect(session._context.state, content, "mon:" + monster.id, PREFIX + "effect.thorns", 5, 1, "mon:" + monster.id, session._context.rng, setup_events)

	# Trigger initial damage from hero -> monster via core.actor.damage; both sides retaliate until MAX_HOOK_DEPTH=4 caps it!
	var op := session._context.runtime_api.execute_safe("core.actor.damage", {"actor": "mon:" + monster.id, "amount": 5, "damageType": "physical", "source": "char:" + hero.id}, "test.thorns")
	_check(op.state == ScenarioRuntimeOperationResult.State.COMPLETED, "Retaliatory thorns chain must complete without crashing.")
	var saw_cap := _has_hook_depth_cap(op.events, 4)
	_check(saw_cap, "Retaliatory thorns loop must cap at MAX_HOOK_DEPTH=4 and emit hook_depth_capped.")
	_check(hero.current_health < 200 and monster.current_health < 195, "Both combatants must take bounded retaliatory thorns damage before capping (hero=%d, mon=%d)." % [hero.current_health, monster.current_health])
	_check(session._context.scenario_vm.execution_state().hook_depth == 0, "hook_depth must unwind cleanly back to 0 after capped chain.")


func _check_5_interactive_hooks_save_reload(content: RealmzContent) -> void:
	# 5A: Interactive on_spell_cast with core.ui.pick-list -> save/reload .r2save v10 mid-yield -> cancel+refund vs empower!
	var session := _start_session(content, 505)
	var hero := _first_character(session)
	hero.set_known_spells(["scenario.spell.arcane_choice"])
	hero.maximum_spell_points = 40
	hero.spell_points = 40
	var wait_step := session.submit_intent(MagicIntents.cast("scenario.spell.arcane_choice", hero.id, hero.id, 1))
	_check(wait_step.state == SessionStep.State.WAITING_FOR_INTERACTION and wait_step.interaction != null and wait_step.interaction.kind == &"scenario_choice", "Interactive on_spell_cast calling core.ui.pick-list must yield scenario_choice.")
	_check(hero.spell_points == 34, "Spell cost (6) must be deducted up front before interactive yield.")

	var wire_spell := _encode_snapshot(session.snapshot())
	var snap_cancel := SaveEnvelope.from_data(wire_spell)
	var snap_empower := SaveEnvelope.from_data(wire_spell)
	_check(snap_cancel != null and snap_empower != null, "Mid-yield on_spell_cast .r2save v10 must decode cleanly.")

	# Branch 1: Cancel & refund SP!
	var sess_cancel := GameSession.new()
	_check(sess_cancel.restore(content, snap_cancel).state == SessionStep.State.COMPLETED, "Mid-yield on_spell_cast must restore cleanly (cancel branch).")
	var req_cancel := sess_cancel.view().pending_interaction
	_check(req_cancel != null and req_cancel.kind == &"scenario_choice", "Restored on_spell_cast must retain pending scenario_choice request.")
	var res_cancel := sess_cancel.respond(InteractionResponse.indexed_choice(req_cancel, 0))
	_check(res_cancel.state == SessionStep.State.COMPLETED, "Responding choice 0 to restored on_spell_cast must complete.")
	_check(_first_character(sess_cancel).spell_points == 40, "cancel+refundSp outcome must refund exact SP (40).")
	_check(_first_character(sess_cancel).active_effects.is_empty(), "Cancelled spell must not apply Empowered buff.")

	# Branch 2: Empower & keep SP spent!
	var sess_empower := GameSession.new()
	_check(sess_empower.restore(content, snap_empower).state == SessionStep.State.COMPLETED, "Mid-yield on_spell_cast must restore cleanly (empower branch).")
	var req_empower := sess_empower.view().pending_interaction
	var res_empower := sess_empower.respond(InteractionResponse.indexed_choice(req_empower, 1))
	_check(res_empower.state == SessionStep.State.COMPLETED, "Responding choice 1 to restored on_spell_cast must complete.")
	_check(_first_character(sess_empower).spell_points == 34, "Non-cancelled spell must keep SP spent (34).")
	_check(sess_empower._context.rules.status_effects.has_effect(sess_empower._context.state, "char:" + hero.id, PREFIX + "effect.battle_aura"), "Choice 1 must apply Battle Aura effect.")

	# 5B: Interactive on_item_use with core.ui.pick-list -> save/reload .r2save v10 mid-yield -> cancel vs consumeCharge!
	var item_session := _start_session(content, 506)
	var i_hero := _first_character(item_session)
	var relic := content.items.item_by_id("scenario.item.relic_box")
	var relic_inst := item_session._context.rules.inventory.add_item(i_hero, relic, "inst.relic.1", true)
	_check(relic_inst.charges == 2, "Relic Box must start with 2 charges.")
	var item_wait := item_session.submit_intent(InventoryIntents.use(relic_inst.id, i_hero.id))
	_check(item_wait.state == SessionStep.State.WAITING_FOR_INTERACTION and item_wait.interaction != null and item_wait.interaction.kind == &"scenario_choice", "Interactive on_item_use calling core.ui.pick-list must yield scenario_choice.")

	var wire_item := _encode_snapshot(item_session.snapshot())
	var item_snap_keep := SaveEnvelope.from_data(wire_item)
	var item_snap_open := SaveEnvelope.from_data(wire_item)
	_check(item_snap_keep != null and item_snap_open != null, "Mid-yield on_item_use .r2save v10 must decode cleanly.")

	var sess_keep := GameSession.new()
	_check(sess_keep.restore(content, item_snap_keep).state == SessionStep.State.COMPLETED, "Mid-yield on_item_use must restore cleanly (cancel branch).")
	var req_keep := sess_keep.view().pending_interaction
	var res_keep := sess_keep.respond(InteractionResponse.indexed_choice(req_keep, 0))
	_check(res_keep.state == SessionStep.State.COMPLETED, "Responding choice 0 to restored on_item_use must complete.")
	_check(sess_keep._context.item_instance(_first_character(sess_keep), relic_inst.id).charges == 2, "Cancelled on_item_use must keep both charges.")

	var sess_open := GameSession.new()
	_check(sess_open.restore(content, item_snap_open).state == SessionStep.State.COMPLETED, "Mid-yield on_item_use must restore cleanly (consume branch).")
	var req_open := sess_open.view().pending_interaction
	var res_open := sess_open.respond(InteractionResponse.indexed_choice(req_open, 1))
	_check(res_open.state == SessionStep.State.COMPLETED, "Responding choice 1 to restored on_item_use must complete.")
	_check(sess_open._context.item_instance(_first_character(sess_open), relic_inst.id).charges == 1, "Confirmed on_item_use with consumeCharge=true must consume 1 charge.")
	_check(sess_open._context.rules.status_effects.has_effect(sess_open._context.state, "char:" + i_hero.id, PREFIX + "effect.battle_aura"), "Confirmed on_item_use must apply its effect.")


func _check_6_remaining_hooks_stacking_ticks_and_traits(content: RealmzContent) -> void:
	var session := _start_session(content, 606)
	var hero := _first_character(session)
	hero.set_known_spells(["scenario.spell.validated_spell", "scenario.spell.dire_bear"])

	# 6A: on_spell_validate blocking cast with custom reason.
	var blocked_cast := session.submit_intent(MagicIntents.cast("scenario.spell.validated_spell", hero.id, hero.id, 1))
	_check(blocked_cast.state == SessionStep.State.FAILED and blocked_cast.error_message == "Requires sacred ground.", "on_spell_validate must block cast with custom reason (got: %s)." % blocked_cast.error_message)

	# 6B: on_equip allow + on_unequip cancel rollback.
	var oath_ring := content.items.item_by_id("scenario.item.oath_ring")
	var ring_inst := session._context.rules.inventory.add_item(hero, oath_ring, "inst.oath.ring", true)
	var eq_ring := session.submit_intent(InventoryIntents.equip(ring_inst.id, hero.id))
	_check(eq_ring.state == SessionStep.State.COMPLETED and ring_inst.equipped, "Oath Ring onEquip must allow equipping (got: %s)." % eq_ring.error_message)
	_check(_state_int(session, "on_ring_equip", "equippedCount", 0) == 1, "onEquip hook must run on equip.")
	var unequip_step := session.submit_intent(InventoryIntents.unequip(ring_inst.id, hero.id))
	_check(unequip_step.state == SessionStep.State.FAILED and unequip_step.error_message == "Bound by oath." and ring_inst.equipped, "onUnequip returning cancel=true must block unequip with reason and keep item equipped.")

	# 6C: Deterministic listener ordering on on_before_damage:
	# Equipped Oath Ring (+10 amountDelta) MUST run BEFORE ActiveStatusEffect Double Damage (*200%) -> (10 + 10) * 200 / 100 = 40!
	var order_events: Array[DomainEvent] = []
	session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.double_damage", 5, 1, "char:" + hero.id, session._context.rng, order_events)
	var dmg_after := session._context.rules.hooks.on_before_damage(session._context.state, content, "char:" + hero.id, "char:" + hero.id, 10, &"physical", false, session._context.rng, order_events)
	var ring_owner: Variant = session._context.scenario_action_state.read("campaign", PREFIX + "action.on_ring_before_damage", "owner", "")
	var owner_is_carrier: bool = ring_owner is String and ring_owner == "char:" + hero.id
	_check(owner_is_carrier, "A rule hook must receive the actor that carries it as ctx.owner (got %s)." % str(ring_owner))
	session._context.rules.hooks.on_before_damage(session._context.state, content, "mon:absent", "char:" + hero.id, 10, &"physical", false, session._context.rng, order_events)
	ring_owner = session._context.scenario_action_state.read("campaign", PREFIX + "action.on_ring_before_damage", "owner", "")
	var owner_is_target: bool = ring_owner is String and ring_owner == "char:" + hero.id
	_check(owner_is_target, "ctx.owner must name the listening target when another actor strikes it (got %s)." % str(ring_owner))
	_check(dmg_after == 40, "Deterministic listener order (equipped item +10 BEFORE status effect *200%%) must yield 40 (got %d)." % dmg_after)

	# 6D: on_before_attack (toHitDelta + cancel).
	var atk_events: Array[DomainEvent] = []
	var pre_atk := session._context.rules.hooks.on_before_attack(session._context.state, content, "char:" + hero.id, "char:" + hero.id, "", false, 20, session._context.rng, atk_events)
	_check(_dict_int(pre_atk, "toHitDelta", 0) == 15 and not _dict_bool(pre_atk, "cancel", false), "Oath Ring onBeforeAttack must add +15 toHitDelta.")
	session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.pacify_attack", 3, 1, "char:" + hero.id, session._context.rng, atk_events)
	var cancelled_atk := session._context.rules.hooks.on_before_attack(session._context.state, content, "char:" + hero.id, "char:" + hero.id, "", false, 20, session._context.rng, atk_events)
	_check(_dict_bool(cancelled_atk, "cancel", false), "Pacify onBeforeAttack must cancel attack.")
	session._context.rules.status_effects.remove_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.pacify_attack", &"expire", session._context.rng, atk_events)

	# 6E: stackMode (add-stacks, max-intensity, independent) + minutes exploration tick + onTimeTick.
	var tick_events: Array[DomainEvent] = []
	var s1 := session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.stack_venom", 3, 2, "", session._context.rng, tick_events)
	var s2 := session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.stack_venom", 4, 2, "", session._context.rng, tick_events)
	_check(s1 == s2 and s1.stacks == 2 and s1.remaining_duration == 4, "add-stacks must increment stacks and refresh duration.")
	var m1 := session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.max_ward", 2, 3, "", session._context.rng, tick_events)
	var m2 := session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.max_ward", 5, 7, "", session._context.rng, tick_events)
	_check(m1 == m2 and m1.intensity == 7 and m1.remaining_duration == 5, "max-intensity must retain higher intensity and max duration.")
	var i1 := session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.indep_mark", 2, 1, "", session._context.rng, tick_events)
	var i2 := session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.indep_mark", 2, 1, "", session._context.rng, tick_events)
	_check(i1 != i2 and i1.instance_id != i2.instance_id, "independent stackMode must allocate distinct instances.")

	# Exploration minutes tick + onTimeTick!
	session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.travel_blessing", 2, 1, "", session._context.rng, tick_events)
	session._context.rules.clock.advance_minutes(session._context.state, content, 1)
	_check(_state_int(session, "on_time_tick", "tickCount", 0) == 1, "onTimeTick must fire during exploration minute advancement.")
	_check(session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.travel_blessing"), "2-minute effect must remain active after 1 minute.")
	session._context.rules.clock.advance_minutes(session._context.state, content, 1)
	_check(not session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.travel_blessing"), "2-minute effect must expire after second minute.")

	# 6F: berserk trait blocks spellcasting + onActorDowned fires BEFORE clearOnDeath!
	var berserk_events: Array[DomainEvent] = []
	session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.berserk_rage", 5, 1, "", session._context.rng, berserk_events)
	var berserk_cast := session.submit_intent(MagicIntents.cast("scenario.spell.dire_bear", hero.id, hero.id, 1))
	_check(berserk_cast.state == SessionStep.State.FAILED, "berserk trait must prevent spellcasting.")

	# core.actor.heal restores up to the effective maximum and reports nothing at full health.
	var healed := _first_character(session)
	var heal_maximum := ActorEffectiveState.character_stat(healed, &"maximum_health", content.status_effects)
	healed.current_health = heal_maximum - 5
	var partial_heal := session._context.runtime_api.execute_safe("core.actor.heal", {"actor": "char:" + healed.id, "amount": 3}, "test.heal")
	var partial_heal_applied: bool = partial_heal != null and partial_heal.state == ScenarioRuntimeOperationResult.State.COMPLETED and partial_heal.value == 3 and partial_heal.events.size() == 1
	_check(partial_heal_applied, "core.actor.heal must complete, return the applied amount, and emit actor_healed.")
	var capped_heal := session._context.runtime_api.execute_safe("core.actor.heal", {"actor": "character:" + healed.id, "amount": 999}, "test.heal")
	var heal_capped: bool = capped_heal != null and capped_heal.value == 2 and healed.current_health == heal_maximum
	_check(heal_capped, "core.actor.heal must stop at maximum health.")
	var idle_heal := session._context.runtime_api.execute_safe("core.actor.heal", {"actor": "char:" + healed.id, "amount": 4}, "test.heal")
	var idle_heal_quiet: bool = idle_heal != null and idle_heal.state == ScenarioRuntimeOperationResult.State.COMPLETED and idle_heal.value == 0 and idle_heal.events.is_empty()
	_check(idle_heal_quiet, "core.actor.heal at full health must complete without an event.")

	# core.actor.teach-spell adds a spell to a character's own spellbook exactly once.
	var student := _first_character(session)
	var book := student.known_spells()
	book.erase("scenario.spell.dire_bear")
	student.set_known_spells(book)
	var taught := session._context.runtime_api.execute_safe("core.actor.teach-spell", {"actor": "char:" + student.id, "spellId": "scenario.spell.dire_bear"}, "test.teach")
	var spell_taught: bool = taught != null and taught.state == ScenarioRuntimeOperationResult.State.COMPLETED and taught.value == true and taught.events.size() == 1 and student.known_spells().has("scenario.spell.dire_bear")
	_check(spell_taught, "core.actor.teach-spell must add the spell and emit spell_learned.")
	var retaught := session._context.runtime_api.execute_safe("core.actor.teach-spell", {"actor": "char:" + student.id, "spellId": "scenario.spell.dire_bear"}, "test.teach")
	var reteach_unchanged: bool = retaught != null and retaught.value == false and retaught.events.is_empty() and student.known_spells().count("scenario.spell.dire_bear") == 1
	_check(reteach_unchanged, "Teaching a known spell must change nothing.")
	var untaught := session._context.runtime_api.execute_safe("core.actor.teach-spell", {"actor": "char:" + student.id, "spellId": "scenario.spell.absent"}, "test.teach")
	_check(untaught != null and untaught.state == ScenarioRuntimeOperationResult.State.FAILED, "Teaching a spell the package lacks must fail.")

	# Persistent effect (clearOnDeath=false) vs clearOnDeath=true + onActorDowned firing before death cleanup.
	session._context.rules.status_effects.apply_effect(session._context.state, content, "char:" + hero.id, PREFIX + "effect.soul_mark", 10, 1, "", session._context.rng, berserk_events)
	var lethal_op := session._context.runtime_api.execute_safe("core.actor.damage", {"actor": "char:" + hero.id, "amount": 999, "damageType": "physical", "source": ""}, "test.downed")
	_check(lethal_op.state == ScenarioRuntimeOperationResult.State.COMPLETED, "Lethal core.actor.damage must complete.")
	_check(_state_int(session, "on_downed", "downedCount", 0) == 1, "onActorDowned must fire on lethal damage before clearOnDeath clears the effect.")
	_check(not session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.berserk_rage"), "clearOnDeath=true effects must clear on death.")
	_check(session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.soul_mark"), "clearOnDeath=false effects must persist through death.")

	# 6G: on_turn_start { skipTurn: true } skips turn cleanly in combat.
	var skip_session := _start_session(content, 607)
	var s_hero := _first_character(skip_session)
	var sb := skip_session.apply_debug_command(SessionDebugCommand.start_battle(901))
	_check(sb.state == SessionStep.State.COMPLETED, "Skip-turn test battle must start.")
	var s_events: Array[DomainEvent] = []
	skip_session._context.rules.status_effects.apply_effect(skip_session._context.state, content, "char:" + s_hero.id, PREFIX + "effect.skip_turn", 3, 1, "", skip_session._context.rng, s_events)
	var hook_turn := skip_session._context.rules.hooks.on_turn_start(skip_session._context.state, content, &"character", s_hero.id, 1, skip_session._context.rng, s_events)
	_check(_dict_bool(hook_turn, "skipTurn", false), "on_turn_start returning { skipTurn: true } must propagate skipTurn=true.")


func _scenario_battle_hooks(session: GameSession) -> ClassicBattleSafeHookActions:
	return ClassicBattleSafeHookActions.new(session._context.content, session._context.state, session._context.rng, session._context.rules)


## A scenario-owned battle answers its own interaction, so hooked casts and item uses reach
## ClassicBattleSafeHookActions instead of the intent path the earlier checks exercise.
func _check_7_hooks_inside_scenario_owned_battles(content: RealmzContent) -> void:
	var session := _start_session(content, 707)
	var hero := _first_character(session)
	hero.set_known_spells(["scenario.spell.dire_bear", "scenario.spell.arcane_choice", "classic.spell.1101"])
	hero.maximum_spell_points = 40
	hero.spell_points = 40
	var relic_inst := session._context.rules.inventory.add_item(hero, content.items.item_by_id("scenario.item.relic_box"), "inst.relic.battle", true)
	_check(session.apply_debug_command(SessionDebugCommand.start_battle(901)).state == SessionStep.State.COMPLETED, "Scenario-battle hook test battle must start.")
	var combat := session._context.state.combat
	_check(combat != null and combat.turns.active_actor_id() == hero.id, "The hero must hold the first turn of the hook test battle.")
	var hooks := _scenario_battle_hooks(session)

	# An untargeted hooked use still hands its hook a cell: the open one nearest the actor.
	var rules := session._context.rules
	var hero_cell: Vector2i = combat.battlefield.actors.actor_footprint(hero.id)[0]
	var near := CombatHookTargetCoordinate.resolve(session._context.state, content, rules, hero.id, CombatFlow.INVALID_COORDINATE)
	var near_distance := maxi(absi(near.x - hero_cell.x), absi(near.y - hero_cell.y))
	_check(near != CombatFlow.INVALID_COORDINATE and near_distance >= 1 and near_distance <= CombatHookTargetCoordinate.SEARCH_RADIUS, "An untargeted hooked battle action must resolve an open cell near the actor (got %s from %s)." % [near, hero_cell])
	_check(CombatHookTargetCoordinate.resolve(session._context.state, content, rules, hero.id, Vector2i(3, 4)) == Vector2i(3, 4), "A chosen hook target cell must pass through unchanged.")
	var idle_session := _start_session(content, 708)
	_check(CombatHookTargetCoordinate.resolve(idle_session._context.state, content, idle_session._context.rules, _first_character(idle_session).id, CombatFlow.INVALID_COORDINATE) == CombatFlow.INVALID_COORDINATE, "Outside battle an untargeted hook must receive no target cell.")

	var plain := InteractionResponse.CombatBody.new(&"cast_spell", hero.id, hero.id)
	plain.spell_id = "classic.spell.1101"
	plain.power = 1
	hooks.replay([], "probe.question.0")
	_check(hooks.cast_spell(plain) == null, "A spell without onCast must stay on the Classic combat path.")

	var before_choice := session._context.state.to_data()
	var choice := InteractionResponse.CombatBody.new(&"cast_spell", hero.id, hero.id)
	choice.spell_id = "scenario.spell.arcane_choice"
	choice.power = 1
	var before_rng := session._context.rng.checkpoint()
	hooks.replay([], "probe.question.1")
	var choice_result := hooks.cast_spell(choice)
	_check(hooks.asked(choice_result), "An onCast hook that asks the player must stop on its question inside a scenario-owned battle.")
	var fate := hooks.question
	_check(fate != null and fate.kind == &"scenario_choice" and fate.request_id == "probe.question.1", "The hook's question must carry the request ID the battle supplied.")
	_check(session._context.state.to_data() == before_choice and _first_character(session).spell_points == 40, "A hooked cast waiting on its question must leave spell points and battle state untouched.")

	# An answer that does not fit the question is refused and changes nothing.
	hooks.replay([InteractionResponse.new("probe.question.1", &"scenario_choice", InteractionResponse.ChoiceBody.new(9))], "probe.question.2")
	var misfit := hooks.cast_spell(choice)
	_check(misfit != null and not misfit.ok and hooks.answer_rejection != null and session._context.state.to_data() == before_choice, "An answer outside the question's options must be refused with the battle restored.")

	# Replaying with the answer runs the script to its end from the same battle state.
	hooks.replay([InteractionResponse.indexed_choice(fate, 1)], "probe.question.2")
	var empowered := hooks.cast_spell(choice)
	_check(empowered != null and empowered.ok and hooks.question == null, "A hooked cast must finish once its question is answered (got: %s)." % ("" if empowered == null else empowered.error_message))
	_check(_first_character(session).spell_points == 34 and session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.battle_aura"), "The answered cast must keep its 6 spell points spent and apply Battle Aura.")
	_check(session._context.state.restore_from_data(before_choice) and session._context.rng.rollback(before_rng), "The probe must return to the battle before the answered cast.")
	hooks.replay([InteractionResponse.indexed_choice(fate, 0)], "probe.question.2")
	var refunded := hooks.cast_spell(choice)
	_check(refunded != null and refunded.ok and _first_character(session).spell_points == 40 and _first_character(session).active_effects.is_empty(), "Answering with the cancelling choice must refund the cast and apply nothing.")
	_check(session._context.state.restore_from_data(before_choice) and session._context.rng.rollback(before_rng), "The probe must return to the battle before the cancelled cast.")

	var relic := InteractionResponse.CombatBody.new(&"use_item", hero.id)
	relic.item_instance_id = relic_inst.id
	hooks.replay([], "probe.question.3")
	var relic_result := hooks.use_item(relic)
	_check(hooks.asked(relic_result) and hooks.question.kind == &"scenario_choice", "An onUse hook that asks the player must stop on its question inside a scenario-owned battle.")
	_check(session._context.state.to_data() == before_choice and session._context.item_instance(_first_character(session), relic_inst.id).charges == 2, "A hooked item use waiting on its question must keep its charges and battle state.")
	hooks.replay([InteractionResponse.indexed_choice(hooks.question, 1)], "probe.question.4")
	var unleashed := hooks.use_item(relic)
	_check(unleashed != null and unleashed.ok and session._context.item_instance(_first_character(session), relic_inst.id).charges == 1, "An answered hooked item use must finish and spend its charge.")
	_check(session._context.state.restore_from_data(before_choice) and session._context.rng.rollback(before_rng), "The probe must return to the battle before the answered item use.")

	# The held action survives a save: its continuation encodes and decodes to the same bytes.
	var held := ScenarioCombatContinuations.hook_question(ScenarioRuntimeContinuation.SAFE_COMBAT, combat.battle_id, ScenarioBattleCaller.safe_continue(), relic, [InteractionResponse.new("", &"scenario_choice", InteractionResponse.ChoiceBody.new(1))])
	var held_wire := held.to_data()
	var reheld := ScenarioRuntimeContinuation.from_data(held_wire, 0)
	_check(reheld != null and reheld.kind == ScenarioRuntimeContinuation.SAFE_COMBAT_HOOK and reheld.to_data() == held_wire and reheld.combat().hook_action.item_instance_id == relic_inst.id and reheld.combat().hook_answers.size() == 1, "A held hooked action must round-trip through the continuation codec.")
	var bad_wire := held_wire.duplicate(true)
	var bad_data: Dictionary = bad_wire["data"]
	bad_data["hookAction"] = {"actorId": hero.id, "action": "move", "targetId": ""}
	_check(ScenarioRuntimeContinuation.from_data(bad_wire, 0) == null, "A held action that is not a hooked spell or item use must not decode.")

	var bear := InteractionResponse.CombatBody.new(&"cast_spell", hero.id, hero.id)
	bear.spell_id = "scenario.spell.dire_bear"
	bear.power = 1
	# Rejections restore the battle from its checkpoint, which replaces the live state objects.
	hero = _first_character(session)
	combat = session._context.state.combat
	var round_before := combat.turns.round_number
	hooks.replay([], "probe.question.5")
	var bear_result := hooks.cast_spell(bear)
	_check(bear_result != null and bear_result.ok, "A non-yielding onCast hook must run inside a scenario-owned battle (got: %s)." % ("" if bear_result == null else bear_result.error_message))
	_check(bear_result != null and _has_event_kind(bear_result.events, &"spell_cast_hook_completed"), "The hooked battle cast must report its hook completion.")
	_check(hero.spell_points == 35 and session._context.rules.status_effects.has_effect(session._context.state, "char:" + hero.id, PREFIX + "effect.dire_bear"), "The hooked battle cast must spend 5 spell points and apply Dire Bear Form.")
	_check(combat.turns.active_actor_id() != hero.id or combat.turns.round_number > round_before or combat.turns.active_turn.spell_cast_count == 1, "The hooked battle cast must spend the caster's turn budget (round %d -> %d, casts %d)." % [round_before, combat.turns.round_number, combat.turns.active_turn.spell_cast_count])


func _report_and_exit_code() -> int:
	if _completed_checks != 7 and _failures.is_empty():
		_failures.append("Probe aborted early after %d/7 checks." % _completed_checks)
	if not _failures.is_empty():
		for message: String in _failures:
			printerr("FAIL: %s" % message)
		printerr("STAGE_C_DOMAIN_HOOKS_PROBE_FAILED count=%d completed=%d" % [_failures.size(), _completed_checks])
		return 1
	print("STAGE_C_DOMAIN_HOOKS_PROBE_OK checks=7")
	return 0


func run_all() -> int:
	var loaded := _load_base_fixture()
	if loaded == null:
		return _report_and_exit_code()
	var content := _build_stage_c_content(loaded)
	if content == null:
		return _report_and_exit_code()
	_check_1_schema_v8_decoders_and_yield_validation(content)
	_completed_checks += 1
	_check_2_dire_bear_shapeshift_journey(content)
	_completed_checks += 1
	_check_3_composable_madness_and_combat_lifecycle(content)
	_completed_checks += 1
	_check_4_reentrancy_depth_cap(content)
	_completed_checks += 1
	_check_5_interactive_hooks_save_reload(content)
	_completed_checks += 1
	_check_6_remaining_hooks_stacking_ticks_and_traits(content)
	_completed_checks += 1
	_check_7_hooks_inside_scenario_owned_battles(content)
	_completed_checks += 1
	return _report_and_exit_code()
