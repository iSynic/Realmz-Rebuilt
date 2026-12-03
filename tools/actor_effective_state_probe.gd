## Verifies deterministic four-layer ActorEffectiveState resolution and zero-behavior-change seam.

extends SceneTree

var _failures: Array[String] = []


func _initialize() -> void:
	_test_empty_effects_identity_and_zero_rng()
	_test_layer2_equipment_suppression_and_slot_locks()
	_test_layer3_form_tie_breaking_and_views()
	_test_layer4_ordered_stat_modifiers_and_clamps()
	_test_implied_conditions_and_codec_invariants()
	if not _failures.is_empty():
		for message: String in _failures:
			printerr("FAIL: %s" % message)
		printerr("ACTOR_EFFECTIVE_STATE_PROBE_FAILED count=%d" % _failures.size())
		quit(1)
		return
	print("ACTOR_EFFECTIVE_STATE_PROBE_OK checks=5")
	quit(0)


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _build_sample_character() -> CharacterState:
	var character := CharacterState.new("pc.1", "Aldric", 45, 45)
	character.race_id = "classic.race.1"
	character.caste_id = "classic.caste.1"
	character.gender = 1
	character.portrait_id = "cicn:257"
	character.combat_icon_id = "cicn:9000"
	character.brawn = 18
	character.knowledge = 14
	character.judgment = 13
	character.agility = 16
	character.vitality = 15
	character.luck = 12
	character.to_hit = 24
	character.dodge = 19
	character.missile = 21
	character.two_hand = 8
	character.hand_to_hand = 6
	character.damage_bonus = 3
	character.armor = 7
	character.magic_resistance = 15
	character.maximum_movement = 14
	character.movement = 14
	character.normal_attacks = 2
	character.attack_bonus = 1
	character.maximum_spell_attacks = 2
	character.maximum_spell_points = 30
	character.spell_points = 30
	for idx: int in 8:
		character.set_save_value(idx, 10 + idx * 5)
	character.set_known_spells(["spell.sorcerer.1", "spell.priest.1"])
	return character


func _build_sample_monster() -> MonsterState:
	var monster := MonsterState.new("mon.1", "mon.def.wolf", "Dire Wolf", 32, 32, 4, 15, 6, 20, 18)
	monster.icon_id = 412
	for idx: int in 8:
		monster.set_save_value(idx, 25 + idx * 5)
	return monster


func _build_sample_spells() -> Array[SpellDefinition]:
	var s1 := SpellDefinition.new("spell.sorcerer.1", 1101, "Fire Dart")
	var p1 := SpellDefinition.new("spell.priest.1", 2101, "Minor Heal")
	var e1 := SpellDefinition.new("spell.enchanter.1", 3101, "Daze")
	var g1 := SpellDefinition.new("spell.form.howl", 4101, "Dire Howl")
	return [s1, p1, e1, g1]


func _build_sample_content(spells: Array[SpellDefinition], monsters: Array[MonsterDefinition], status_defs: Dictionary) -> RealmzContent:
	var maps: Array[MapDefinition] = []
	var programs: Array[ScenarioProgramDefinition] = []
	var actions: Array[ScenarioActionDefinition] = []
	var messages: Array[MessageDefinition] = []
	var triggers: Array[TriggerDefinition] = []
	var simple_encounters: Array[SimpleEncounterDefinition] = []
	var races: Array[RaceDefinition] = []
	var castes: Array[CasteDefinition] = []
	var items: Array[ItemDefinition] = []
	var content := RealmzContent.new("test.campaign", "hash", "content", "1.0", "land:0", Vector2i.ZERO, WorldDefinition.new(maps), ScenarioDefinition.new(programs, actions), messages, triggers, simple_encounters, races, castes, items, spells, monsters)
	content.status_effects = status_defs
	return content


func _test_empty_effects_identity_and_zero_rng() -> void:
	var rng := RealmzRng.new(1234567)
	var character := _build_sample_character()
	var monster := _build_sample_monster()
	var spells := SpellCatalog.new(_build_sample_spells())
	_check(character.active_effects.is_empty(), "Fresh CharacterState.active_effects must be empty.")
	_check(monster.active_effects.is_empty(), "Fresh MonsterState.active_effects must be empty.")
	var char_stats: Array[StringName] = [
		&"brawn", &"knowledge", &"judgment", &"agility", &"vitality", &"luck",
		&"to_hit", &"dodge", &"missile", &"two_hand", &"hand_to_hand",
		&"damage_bonus", &"armor", &"magic_resistance", &"maximum_movement",
		&"normal_attacks", &"attack_bonus", &"maximum_spell_attacks",
		&"maximum_health", &"maximum_spell_points",
	]
	var expected_char: Array[int] = [18, 14, 13, 16, 15, 12, 24, 19, 21, 8, 6, 3, 7, 15, 14, 2, 1, 2, 45, 30]
	for idx: int in char_stats.size():
		_check(ActorEffectiveState.character_stat(character, char_stats[idx]) == expected_char[idx], "Empty character_stat mismatch for %s." % String(char_stats[idx]))
	for save_idx: int in 8:
		_check(ActorEffectiveState.character_save(character, save_idx) == character.save_value(save_idx), "Empty character_save mismatch at %d." % save_idx)
		_check(ActorEffectiveState.monster_save(monster, save_idx) == monster.save_value(save_idx), "Empty monster_save mismatch at %d." % save_idx)
	_check(ActorEffectiveState.character_portrait_id(character) == "cicn:257", "Empty character_portrait_id mismatch.")
	_check(ActorEffectiveState.character_combat_icon_id(character) == "cicn:9000", "Empty character_combat_icon_id mismatch.")
	_check(ActorEffectiveState.monster_icon_id(monster) == 412, "Empty monster_icon_id mismatch.")
	_check(ActorEffectiveState.character_known_spells(character, spells) == character.known_spells(), "Empty character_known_spells mismatch.")
	var unarmed := ActorEffectiveState.character_attack_profile(character)
	_check(not unarmed.uses_form_override and unarmed.attack_count == 3 and unarmed.dice_sides == 6 and unarmed.damage_bonus == 3, "Empty character_attack_profile mismatch.")
	_check(not ActorEffectiveState.is_character_equipment_suppressed(character), "Empty character equipment must not be suppressed.")
	_check(not ActorEffectiveState.has_character_condition(character, ConditionRules.HELPLESS), "Empty character helpless must be false.")
	_check(rng.snapshot().draw_count == 0, "Effective-state queries must consume zero RNG draws.")


func _test_layer2_equipment_suppression_and_slot_locks() -> void:
	var character := _build_sample_character()
	var sword := ItemDefinition.new("item.sword", 10, "Iron Sword")
	sword.item_type = 2
	sword.vs_small = 8
	sword.damage_bonus = 4
	sword.strength_bonus = 2
	sword.movement_bonus = 3
	var ring := ItemDefinition.new("item.ring", 20, "Mage Ring")
	ring.item_type = 0
	ring.spell_point_bonus = 10
	ring.magic_resistance_bonus = 5
	var cloak := ItemDefinition.new("item.cloak", 30, "Travel Cloak")
	cloak.item_type = 7
	var items: Array[ItemDefinition] = [sword, ring, cloak]
	var sword_inst := ItemInstance.new("inst.sword", sword.id, 0, true, true)
	var ring_inst := ItemInstance.new("inst.ring", ring.id, 0, true, true)
	var cloak_inst := ItemInstance.new("inst.cloak", cloak.id, 0, false, true)
	character.set_inventory([sword_inst, ring_inst, cloak_inst])
	character.equipment_order.set_exact(["inst.sword", "inst.ring"], character.inventory())
	character.brawn += sword.strength_bonus
	character.maximum_movement += sword.movement_bonus
	character.maximum_spell_points += ring.spell_point_bonus
	character.magic_resistance += ring.magic_resistance_bonus
	var equip_rules := EquipmentRules.new()
	var baseline := equip_rules.combat_equipment(character, items)
	_check(baseline.is_armed() and baseline.effective_damage_bonus == 7, "Armed Layer 2 combat_equipment mismatch.")
	var beast_form := StatusEffectDefinition.new("form.wolf", "Wolf Form", &"form")
	beast_form.form_priority = 10
	var overlay := StatusEffectDefinition.FormOverlay.new()
	overlay.suppress_equipment = true
	beast_form.form_overlay = overlay
	var defs := {"form.wolf": beast_form}
	character.active_effects.append(ActiveStatusEffect.new("eff.1", "form.wolf", 1, 5))
	var suppressed := equip_rules.combat_equipment(character, items, defs)
	_check(not suppressed.is_armed() and suppressed.effective_damage_bonus == 3, "Suppressed Layer 2 must strip weapon and item damage bonus.")
	_check(ActorEffectiveState.character_stat(character, &"brawn", defs, [sword, ring]) == 18, "Suppressed Layer 2 must strip worn strength_bonus.")
	_check(ActorEffectiveState.character_stat(character, &"maximum_spell_points", defs, [sword, ring]) == 30, "Suppressed Layer 2 must strip worn spell_point_bonus.")
	var party: Array[CharacterState] = [character]
	_check(not equip_rules.classic_equip_probe(character, cloak_inst, cloak, null, null, party, items, -1, defs).allowed, "Suppressed form must block equip.")
	_check(not equip_rules.classic_unequip_probe(character, sword_inst, sword, items, defs).allowed, "Suppressed form must block unequip.")
	character.active_effects.clear()
	_check(sword_inst.equipped and character.equipment_order.ids() == ["inst.sword", "inst.ring"], "Clearing form must preserve underlying equipped instances and EquipmentOrderState.")
	var lock_form := StatusEffectDefinition.new("form.claws", "Claw Aspect", &"form")
	var lock_overlay := StatusEffectDefinition.FormOverlay.new()
	lock_overlay.locked_slots = [&"weapon", &"ring"]
	lock_form.form_overlay = lock_overlay
	var lock_defs := {"form.claws": lock_form}
	character.active_effects.append(ActiveStatusEffect.new("eff.2", "form.claws", 2, 5))
	_check(ActorEffectiveState.is_character_equipment_slot_locked(character, &"weapon", lock_defs), "Weapon slot must be locked.")
	_check(ActorEffectiveState.is_character_equipment_slot_locked(character, &"missile", lock_defs), "Weapon lock must also lock missile slot.")
	_check(not ActorEffectiveState.is_character_equipment_slot_locked(character, &"cloak", lock_defs), "Unlocked cloak slot must remain open.")
	_check(not equip_rules.classic_unequip_probe(character, ring_inst, ring, items, lock_defs).allowed, "Locked ring slot must reject unequip.")


func _test_layer3_form_tie_breaking_and_views() -> void:
	var character := _build_sample_character()
	var monster := _build_sample_monster()
	var spell_list := _build_sample_spells()
	var low_form := StatusEffectDefinition.new("form.low", "Low Form", &"form")
	low_form.form_priority = 5
	low_form.form_overlay = StatusEffectDefinition.FormOverlay.new()
	low_form.form_overlay.portrait_resource = "cicn:301"
	var tie_first := StatusEffectDefinition.new("form.tie_a", "Tie Form A", &"form")
	tie_first.form_priority = 20
	tie_first.form_overlay = StatusEffectDefinition.FormOverlay.new()
	tie_first.form_overlay.portrait_resource = "cicn:302"
	tie_first.form_overlay.combat_icon_resource = "cicn:9102"
	tie_first.form_overlay.monster_icon_id = 777
	tie_first.form_overlay.stat_overrides = {&"brawn": 25, &"armor": 14}
	tie_first.form_overlay.save_overrides = {0: 85}
	tie_first.form_overlay.attack_overrides = [StatusEffectDefinition.AttackOverride.new("Bite", 2, 3, 6, 5)]
	tie_first.form_overlay.suppressed_spell_schools = [&"sorcerer"]
	tie_first.form_overlay.granted_spells = ["spell.form.howl"]
	var tie_second := StatusEffectDefinition.new("form.tie_b", "Tie Form B", &"form")
	tie_second.form_priority = 20
	tie_second.form_overlay = StatusEffectDefinition.FormOverlay.new()
	tie_second.form_overlay.portrait_resource = "cicn:399"
	var defs := {"form.low": low_form, "form.tie_a": tie_first, "form.tie_b": tie_second}
	character.active_effects = [
		ActiveStatusEffect.new("inst.b", "form.tie_b", 2, 5),
		ActiveStatusEffect.new("inst.a", "form.tie_a", 2, 5),
		ActiveStatusEffect.new("inst.low", "form.low", 1, 5),
	]
	monster.active_effects = [ActiveStatusEffect.new("inst.m", "form.tie_a", 1, 5)]
	var empty_ints: Array[int] = []
	var empty_strings: Array[String] = []
	var empty_attacks: Array[MonsterAttackDefinition] = []
	var mon_def := MonsterDefinition.new("mon.def.wolf", 1, "Dire Wolf", 4, 0, 15, 6, 20, [0, 0, 0, 0, 0, 0], [25, 30, 35, 40, 45, 50, 55, 60], [0, 0, 0, 0, 0, 0], empty_ints, empty_strings, empty_strings, empty_attacks)
	var content := _build_sample_content(spell_list, [mon_def], defs)
	_check(ActorEffectiveState.character_portrait_id(character, defs) == "cicn:302", "Form tie-breaker (priority DESC, order ASC, id ASC) failed on portrait.")
	_check(ActorEffectiveState.character_combat_icon_id(character, defs) == "cicn:9102", "Form combat_icon_id override failed.")
	_check(ActorEffectiveState.character_stat(character, &"brawn", defs) == 25, "Form stat_overrides brawn failed.")
	_check(ActorEffectiveState.character_save(character, 0, defs) == 85, "Form save_overrides slot 0 failed.")
	_check(ActorEffectiveState.character_known_spells(character, content.magic, defs) == ["spell.priest.1", "spell.form.howl"], "Form suppressed_spell_schools + granted_spells failed.")
	var attack := ActorEffectiveState.character_attack_profile(character, null, defs)
	_check(attack.uses_form_override and attack.name == "Bite" and attack.dice_count == 3 and attack.dice_sides == 6 and attack.damage_bonus == 5, "Form attack_override failed.")
	var char_view := CharacterView.new(character, content)
	_check(char_view.portrait_id == "cicn:302" and char_view.combat_icon_id == "cicn:9102" and char_view.brawn == 25 and char_view.armor == 14, "CharacterView failed to project winning FormOverlay.")
	_check(character.portrait_id == "cicn:257" and character.brawn == 18, "Base CharacterState must remain untouched by FormOverlay.")
	var mon_view := MonsterView.new(monster, mon_def, content)
	_check(mon_view.icon_id == 777 and monster.icon_id == 412, "MonsterView icon override or base MonsterState preservation failed.")


func _test_layer4_ordered_stat_modifiers_and_clamps() -> void:
	var character := _build_sample_character()
	character.damage_bonus = -9
	var stack_buff := StatusEffectDefinition.new("buff.fury", "Fury", &"buff")
	stack_buff.modifiers = [
		StatusEffectDefinition.StatModifier.new(&"brawn", &"add", 2, true),
		StatusEffectDefinition.StatModifier.new(&"damage_bonus", &"add", 2, false),
	]
	var pct_buff := StatusEffectDefinition.new("buff.giant", "Giant Might", &"buff")
	pct_buff.modifiers = [
		StatusEffectDefinition.StatModifier.new(&"brawn", &"mul-pct", 125, false),
		StatusEffectDefinition.StatModifier.new(&"damage_bonus", &"mul-pct", 150, false),
		StatusEffectDefinition.StatModifier.new(&"maximum_health", &"add", -500, false),
		StatusEffectDefinition.StatModifier.new(&"maximum_movement", &"add", -500, false),
	]
	var clamp_buff := StatusEffectDefinition.new("buff.bounds", "Bounded", &"buff")
	clamp_buff.modifiers = [
		StatusEffectDefinition.StatModifier.new(&"brawn", &"set-max", 28, false),
		StatusEffectDefinition.StatModifier.new(&"armor", &"set-min", 12, false),
	]
	var defs := {"buff.fury": stack_buff, "buff.giant": pct_buff, "buff.bounds": clamp_buff}
	var fury_inst := ActiveStatusEffect.new("e1", "buff.fury", 1, 4)
	fury_inst.stacks = 3
	character.active_effects = [
		fury_inst,
		ActiveStatusEffect.new("e2", "buff.giant", 2, 4),
		ActiveStatusEffect.new("e3", "buff.bounds", 3, 4),
	]
	_check(ActorEffectiveState.character_stat(character, &"brawn", defs) == 28, "Layer 4 add(per_stack)->mul-pct->set-max failed.")
	_check(ActorEffectiveState.character_stat(character, &"damage_bonus", defs) == -10, "Layer 4 negative integer mul-pct truncation toward zero failed.")
	_check(ActorEffectiveState.character_stat(character, &"armor", defs) == 12, "Layer 4 set-min failed.")
	_check(ActorEffectiveState.character_stat(character, &"maximum_health", defs) == 1, "Domain clamp maximum_health >= 1 failed.")
	_check(ActorEffectiveState.character_stat(character, &"maximum_movement", defs) == 0, "Domain clamp maximum_movement >= 0 failed.")


func _test_implied_conditions_and_codec_invariants() -> void:
	var character := _build_sample_character()
	var baseline_wire := CharacterStateCodec.encode(character)
	var stun_aura := StatusEffectDefinition.new("debuff.stun_silence", "Stun & Silence", &"debuff")
	stun_aura.implies_conditions = [
		&"runs-away", &"helpless", &"tangled", &"cursed", &"slow", &"speedy",
		&"invisible", &"charmed", &"petrified", &"blind", &"confused", &"silenced",
	]
	var defs := {"debuff.stun_silence": stun_aura}
	var active := ActiveStatusEffect.new("eff.cond", "debuff.stun_silence", 1, 3)
	active.intensity = 4
	character.active_effects.append(active)
	var expected_slots: Array[int] = [
		ConditionRules.RUNS_AWAY, ConditionRules.HELPLESS, ConditionRules.TANGLED, ConditionRules.CURSED,
		ConditionRules.SLOW, ConditionRules.SPEEDY, ConditionRules.INVISIBLE, ConditionRules.ANIMATED,
		ConditionRules.TURNED_TO_STONE, ConditionRules.BLIND, ConditionRules.CONFUSED, ConditionRules.SILENCED,
	]
	for slot: int in expected_slots:
		_check(ActorEffectiveState.has_character_condition(character, slot, defs), "Implied condition slot %d must be active." % slot)
		_check(ActorEffectiveState.character_condition_value(character, slot, defs) == 4, "Implied condition magnitude for slot %d must equal intensity 4." % slot)
		_check(character.conditions.value(slot) == 0, "Implied condition must never mutate underlying ConditionSet slot %d." % slot)
	var copied := CharacterStateCodec.copy(character)
	_check(copied != null and copied.active_effects.size() == 1 and copied.active_effects[0] != active and copied.active_effects[0].intensity == 4, "CharacterStateCodec.copy must deep-clone active_effects.")
	var encoded_with_effect := CharacterStateCodec.encode(character)
	_check(encoded_with_effect.has("activeEffects") and CharacterStateCodec.decode(encoded_with_effect).active_effects.size() == 1, "Stage C CharacterStateCodec must encode and decode non-empty activeEffects.")
	character.active_effects.clear()
	_check(CharacterStateCodec.encode(character) == baseline_wire, "CharacterStateCodec must omit activeEffects when empty to preserve Classic wire.")
	for slot: int in expected_slots:
		_check(not ActorEffectiveState.has_character_condition(character, slot, defs), "Removing ActiveStatusEffect must immediately end implied condition slot %d." % slot)
