## Detaches one mutable character into player-facing identity, status, inventory, and magic records.
class_name CharacterView
extends RefCounted


const CONDITION_NAMES: Array[String] = [
	"In Retreat", "Is Helpless", "Entangled", "Cursed", "Magic Aura", "Stupid", "Moving Slowly", "Shielded from Hits", "Missile Shield", "Poisoned",
	"Regenerating", "Fire Protection", "Cold Protection", "Electrical Protection", "Chemical Protection", "Psi Protection", "Protection from First Level", "Protection from Second Level", "Protection from Third Level", "Protection from Fourth Level",
	"Protection from Fifth Level", "Strong", "Protection from Foe", "Speedy", "Invisible", "Animated", "Turned to Stone", "Blind", "Is Diseased", "Confused",
	"Reflecting Spells", "Reflecting Attacks", "Bonus Damage", "Absorbing Energy", "Losing Energy", "Absorbing Spell Energy", "Hindered Attacks", "Hindered Defense", "Increased Defense", "Silenced",
]
const SAVE_NAMES: Array[String] = ["Charm", "Heat", "Cold", "Electrical", "Chemical", "Mental", "Magic", "Special"]
const SPECIAL_NAMES: Array[String] = [
	"Magic-using", "Undead", "Demonic", "Reptilian", "Evil Creature", "Intelligent", "Large Creature", "Non-Humanoid",
	"Classic special slot 9", "Classic special slot 10", "Classic special slot 11", "Classic special slot 12",
]
const ABILITY_NAMES: Array[String] = [
	"Sneak Attack", "Hide in Shadows", "Resurrection", "Major Wound", "Detect Secret", "Acrobatics", "Detect Trap", "Disable Trap",
	"Hear Noise", "Force Lock", "Move Silently", "Pick Lock", "Pick Pocket", "Turn Undead", "Classic ability 15",
]
const AGE_CHANGE_NAMES: Array[String] = [
	"Brawn", "Knowledge", "Judgment", "Agility", "Vitality", "Luck", "Magic Resistance", "Movement",
	"Charm Save", "Heat Save", "Cold Save", "Electrical Save", "Chemical Save", "Mental Save", "Magic Save",
]

var id: String
var name: String
var current_health: int
var maximum_health: int
var spell_points: int
var maximum_spell_points: int
var level: int
var experience: int
var age_days: int
var age_years: int
var age_group: int
var age_group_name: String
var race_id: String
var caste_id: String
var race_name: String
var caste_name: String
var race_description: String = ""
var caste_description: String = ""
var gender: int
var gender_name: String
var portrait_id: String
var combat_icon_id: String
var brawn: int
var knowledge: int
var judgment: int
var agility: int
var vitality: int
var luck: int
var armor: int
var to_hit: int
var attack_bonus: int
var defense_bonus: int
var dodge: int
var missile: int
var two_hand: int
var hand_to_hand: int
var damage_bonus: int
var magic_resistance: int
var normal_attacks: int
var attacks_per_round: String
var spellcaster_type: int
var movement: int
var maximum_movement: int
var carried_load: int
var maximum_load: int
var traitor: bool
var gold: int
var gems: int
var jewelry: int
var condition_values: Array[int]
var save_values: Array[int]
var conditions: Array[CharacterMetricView] = []
var saving_throws: Array[CharacterMetricView] = []
var special_modifiers: Array[CharacterMetricView] = []
var abilities: Array[CharacterMetricView] = []
var race_traits: Array[CharacterMetricView] = []
var caste_traits: Array[CharacterMetricView] = []
var age_bands: Array[CharacterAgeBandView] = []
var record_available: bool = true
var prestige: int
var prestige_penalty: int
var lifetime_record: CharacterLifetimeRecord
var items: Array[ItemView] = []
var spells: Array[SpellView] = []
var scrolls: Array[SpellScrollView] = []
var fast_spells: Array[FastSpellBindingView] = []
var implied_condition_mask: int = 0


func _init(character: CharacterState, content: RealmzContent = null, reusable: CharacterView = null, rebuild_inventory: bool = true, rebuild_magic: bool = true) -> void:
	if character == null:
		return
	var defs: Dictionary = content.status_effects if content != null else {}
	var can_reuse_static := reusable != null and character.active_effects.is_empty() and reusable.implied_condition_mask == 0 and reusable.id == character.id and reusable.race_id == character.race_id and reusable.caste_id == character.caste_id and reusable.age_group == character.age_group
	_populate_identity(character, content, defs, reusable, can_reuse_static)
	_populate_statistics(character, content, defs, reusable, can_reuse_static)
	_populate_traits(character, defs, reusable, can_reuse_static)
	_populate_items_and_magic(character, content, reusable, can_reuse_static, rebuild_inventory, rebuild_magic)


func _populate_identity(character: CharacterState, content: RealmzContent, defs: Dictionary, reusable: CharacterView, can_reuse_static: bool) -> void:
	var worn := _worn_definitions_if_suppressed(character, content, defs)
	id = character.id
	name = character.name
	current_health = character.current_health
	maximum_health = ActorEffectiveState.character_stat(character, &"maximum_health", defs, worn)
	spell_points = character.spell_points
	maximum_spell_points = ActorEffectiveState.character_stat(character, &"maximum_spell_points", defs, worn)
	level = character.level
	experience = character.experience
	age_days = character.age_days
	age_years = floori(float(character.age_days) / 365.0)
	age_group = character.age_group
	age_group_name = age_group_label(age_group)
	race_id = character.race_id
	caste_id = character.caste_id
	race_name = race_id.replace("_", " ").replace("-", " ").capitalize()
	caste_name = caste_id.replace("_", " ").replace("-", " ").capitalize()
	if can_reuse_static:
		race_name = reusable.race_name
		caste_name = reusable.caste_name
		race_description = reusable.race_description
		caste_description = reusable.caste_description
		race_traits.assign(reusable.race_traits)
		caste_traits.assign(reusable.caste_traits)
		age_bands.assign(reusable.age_bands)
	elif content != null:
		var race := content.characters.race_by_id(race_id)
		var caste := content.characters.caste_by_id(caste_id)
		if race != null:
			race_name = race.name
			race_description = race.description
			_populate_race_details(race)
		if caste != null:
			caste_name = caste.name
			caste_description = caste.description
			_populate_caste_details(caste)


func _populate_statistics(character: CharacterState, content: RealmzContent, defs: Dictionary, reusable: CharacterView, can_reuse_static: bool) -> void:
	var worn := _worn_definitions_if_suppressed(character, content, defs)
	gender = character.gender
	gender_name = "Male" if gender == 1 else "Female"
	portrait_id = ActorEffectiveState.character_portrait_id(character, defs)
	combat_icon_id = ActorEffectiveState.character_combat_icon_id(character, defs)
	brawn = ActorEffectiveState.character_stat(character, &"brawn", defs, worn)
	knowledge = ActorEffectiveState.character_stat(character, &"knowledge", defs, worn)
	judgment = ActorEffectiveState.character_stat(character, &"judgment", defs, worn)
	agility = ActorEffectiveState.character_stat(character, &"agility", defs, worn)
	vitality = ActorEffectiveState.character_stat(character, &"vitality", defs, worn)
	luck = ActorEffectiveState.character_stat(character, &"luck", defs, worn)
	armor = ActorEffectiveState.character_stat(character, &"armor", defs, worn)
	to_hit = ActorEffectiveState.character_stat(character, &"to_hit", defs, worn)
	dodge = ActorEffectiveState.character_stat(character, &"dodge", defs, worn)
	missile = ActorEffectiveState.character_stat(character, &"missile", defs, worn)
	two_hand = ActorEffectiveState.character_stat(character, &"two_hand", defs, worn)
	hand_to_hand = ActorEffectiveState.character_stat(character, &"hand_to_hand", defs, worn)
	damage_bonus = ActorEffectiveState.character_stat(character, &"damage_bonus", defs, worn)
	magic_resistance = ActorEffectiveState.character_stat(character, &"magic_resistance", defs, worn)
	normal_attacks = ActorEffectiveState.character_stat(character, &"normal_attacks", defs, worn)
	attacks_per_round = _attacks_per_round(normal_attacks + ActorEffectiveState.character_stat(character, &"attack_bonus", defs, worn))
	spellcaster_type = character.spellcaster_type
	movement = character.movement
	maximum_movement = ActorEffectiveState.character_stat(character, &"maximum_movement", defs, worn)
	carried_load = character.carried_load
	maximum_load = character.maximum_load
	traitor = character.traitor
	gold = character.money.gold
	gems = character.money.gems
	jewelry = character.money.jewelry
	lifetime_record = reusable.lifetime_record if can_reuse_static else CharacterLifetimeRecord.from_data(character.lifetime_record.to_data(), CharacterLifetimeRecord.new())
	prestige_penalty = character.prestige_penalty
	prestige = lifetime_record.prestige(prestige_penalty)
	condition_values = character.conditions.values()
	implied_condition_mask = _buildimplied_condition_mask(character, defs)
	_refresh_display_bonuses(0)
	for index: int in condition_values.size():
		var amount: int = condition_values[index]
		if amount != 0:
			conditions.append(CharacterMetricView.new(StringName("condition-%d" % index), index, _label_at(CONDITION_NAMES, index, "Classic condition %d" % (index + 1)), amount, "Permanent" if amount < 0 else "Value %d" % amount))


func _populate_traits(character: CharacterState, defs: Dictionary, reusable: CharacterView, can_reuse_static: bool) -> void:
	if can_reuse_static:
		save_values.assign(reusable.save_values)
		saving_throws.assign(reusable.saving_throws)
		special_modifiers.assign(reusable.special_modifiers)
		abilities.assign(reusable.abilities)
	else:
		for index: int in 8:
			var amount := ActorEffectiveState.character_save(character, index, defs)
			save_values.append(amount)
			saving_throws.append(CharacterMetricView.new(StringName("save-%d" % index), index, SAVE_NAMES[index], amount))
		for index: int in 12:
			var amount := character.special_value(index)
			if amount != 0:
				special_modifiers.append(CharacterMetricView.new(StringName("special-%d" % index), index, SPECIAL_NAMES[index], amount))
		for index: int in 15:
			var amount := character.ability_value(index)
			if amount != 0:
				var detail := "The original label is not recoverable from the pinned source tree; the Classic slot and value are preserved." if ABILITY_NAMES[index].begins_with("Classic ability") else ""
				abilities.append(CharacterMetricView.new(StringName("ability-%d" % index), index, ABILITY_NAMES[index], amount, detail))


func _populate_items_and_magic(character: CharacterState, content: RealmzContent, reusable: CharacterView, can_reuse_static: bool, rebuild_inventory: bool, rebuild_magic: bool) -> void:
	if can_reuse_static and not rebuild_inventory:
		items.assign(reusable.items)
	else:
		for item: ItemInstance in character.inventory():
			var definition := null if content == null else content.items.item_by_id(item.definition_id)
			var presentation_definition := InventoryRules.presentation_definition(item, definition, content.items if content != null else null)
			items.append(ItemView.new(item, definition, presentation_definition, content))
	if can_reuse_static and not rebuild_magic:
		spells.assign(reusable.spells)
		scrolls.assign(reusable.scrolls)
		fast_spells.assign(reusable.fast_spells)
	elif content != null:
		populate_magic(character, content, reusable if can_reuse_static else null)
	elif not can_reuse_static:
		for index: int in character.fast_spells().size():
			var binding := character.fast_spell_at(index)
			fast_spells.append(FastSpellBindingView.new(index, binding, null))


static func _spell_view_by_id(source: Array[SpellView], spell_id: String) -> SpellView:
	for spell: SpellView in source:
		if spell.id == spell_id:
			return spell
	return null


static func refreshed_status(character: CharacterState, content: RealmzContent, previous: CharacterView, equipment: CharacterCombatEquipment, refresh_magic: bool, structural_magic_refresh: bool = false) -> CharacterView:
	if previous == null or not character.active_effects.is_empty() or previous.implied_condition_mask != 0 or previous.race_id != character.race_id or previous.caste_id != character.caste_id or previous.age_group != character.age_group:
		var rebuilt := CharacterView.new(character, content, previous, false, refresh_magic)
		rebuilt.apply_equipment(equipment)
		return rebuilt
	var result := CharacterView.new(null)
	result.copy_from(previous)
	result.current_health = character.current_health
	result.maximum_health = character.maximum_health
	result.spell_points = character.spell_points
	result.maximum_spell_points = character.maximum_spell_points
	result.age_days = character.age_days
	result.age_years = floori(float(character.age_days) / 365.0)
	result.condition_values = character.conditions.values()
	var equipment_sensitive_status_changed := _equipment_sensitive_status_changed(previous.condition_values, result.condition_values)
	if result.condition_values != previous.condition_values:
		result.conditions = []
		for index: int in result.condition_values.size():
			var amount: int = result.condition_values[index]
			if amount != 0: result.conditions.append(CharacterMetricView.new(StringName("condition-%d" % index), index, _label_at(CONDITION_NAMES, index, "Classic condition %d" % (index + 1)), amount, "Permanent" if amount < 0 else "Value %d" % amount))
	if refresh_magic:
		if structural_magic_refresh:
			result.spells = []
			result.scrolls = []
			result.fast_spells = []
			result.populate_magic(character, content, previous)
		else:
			# Affordability refreshes copy only the component arrays. The projector
			# replaces the few spell/binding records whose threshold changed.
			result.spells = previous.spells.duplicate()
			result.scrolls = previous.scrolls
			result.fast_spells = previous.fast_spells.duplicate()
	# SP/HP recovery is the common hourly path and cannot alter equipment-derived
	# combat facts. Preserve the already-detached values unless a condition used
	# by the display modifier calculation actually changed.
	if equipment_sensitive_status_changed:
		result.apply_equipment(equipment)
	return result


static func _equipment_sensitive_status_changed(previous: Array[int], current: Array[int]) -> bool:
	for index: int in [ConditionRules.STRONG, ConditionRules.SLOW, ConditionRules.CONFUSED, ConditionRules.BLIND, ConditionRules.MAGIC_AURA, ConditionRules.CURSED, ConditionRules.TANGLED, ConditionRules.HINDERED_ATTACKS, ConditionRules.INVISIBLE, ConditionRules.HINDERED_DEFENSE, ConditionRules.DEFENSE_BONUS, ConditionRules.SHIELD_FROM_HITS]:
		if index >= previous.size() or index >= current.size() or previous[index] != current[index]:
			return true
	return false


func copy_from(source: CharacterView) -> void:
	_copy_identity_from(source)
	_copy_statistics_from(source)
	_copy_components_from(source)


func _copy_identity_from(source: CharacterView) -> void:
	id = source.id
	name = source.name
	current_health = source.current_health
	maximum_health = source.maximum_health
	spell_points = source.spell_points
	maximum_spell_points = source.maximum_spell_points
	level = source.level
	experience = source.experience
	age_days = source.age_days
	age_years = source.age_years
	age_group = source.age_group
	age_group_name = source.age_group_name
	race_id = source.race_id
	caste_id = source.caste_id
	race_name = source.race_name
	caste_name = source.caste_name
	race_description = source.race_description
	caste_description = source.caste_description
	gender = source.gender
	gender_name = source.gender_name
	portrait_id = source.portrait_id
	combat_icon_id = source.combat_icon_id


func _copy_statistics_from(source: CharacterView) -> void:
	brawn = source.brawn
	knowledge = source.knowledge
	judgment = source.judgment
	agility = source.agility
	vitality = source.vitality
	luck = source.luck
	armor = source.armor
	to_hit = source.to_hit
	attack_bonus = source.attack_bonus
	defense_bonus = source.defense_bonus
	dodge = source.dodge
	missile = source.missile
	two_hand = source.two_hand
	hand_to_hand = source.hand_to_hand
	damage_bonus = source.damage_bonus
	magic_resistance = source.magic_resistance
	normal_attacks = source.normal_attacks
	attacks_per_round = source.attacks_per_round
	spellcaster_type = source.spellcaster_type
	movement = source.movement
	maximum_movement = source.maximum_movement
	carried_load = source.carried_load
	maximum_load = source.maximum_load
	traitor = source.traitor
	gold = source.gold
	gems = source.gems
	jewelry = source.jewelry
	prestige = source.prestige
	prestige_penalty = source.prestige_penalty
	lifetime_record = source.lifetime_record
	record_available = source.record_available
	implied_condition_mask = source.implied_condition_mask


func _copy_components_from(source: CharacterView) -> void:
	# These detached component arrays are immutable after publication. Sharing the
	# unchanged arrays is the cheap aggregate boundary; a refresh replaces an
	# affected array before writing to it, so earlier GameView snapshots remain
	# unchanged.
	condition_values = source.condition_values
	save_values = source.save_values
	conditions = source.conditions
	saving_throws = source.saving_throws
	special_modifiers = source.special_modifiers
	abilities = source.abilities
	race_traits = source.race_traits
	caste_traits = source.caste_traits
	age_bands = source.age_bands
	items = source.items
	spells = source.spells
	scrolls = source.scrolls
	fast_spells = source.fast_spells


func populate_magic(character: CharacterState, content: RealmzContent, reusable: CharacterView = null) -> void:
	for spell_id: String in ActorEffectiveState.character_known_spells(character, content.magic, content.status_effects):
		var definition := content.magic.spell_by_id(spell_id)
		if definition != null:
			var previous_spell := _spell_view_by_id(reusable.spells, spell_id) if reusable != null else null
			spells.append(SpellView.new(definition, previous_spell))
	for index: int in character.scroll_case().size():
		var scroll := character.scroll_at(index)
		if reusable != null and (scroll == null or scroll.is_empty()) and index < reusable.scrolls.size(): scrolls.append(reusable.scrolls[index])
		else: scrolls.append(SpellScrollView.new(index, scroll, content.magic.spell_by_id(scroll.spell_id) if scroll != null and not scroll.is_empty() else null))
	for index: int in character.fast_spells().size():
		var binding := character.fast_spell_at(index)
		if reusable != null and (binding == null or binding.is_empty()) and index < reusable.fast_spells.size(): fast_spells.append(reusable.fast_spells[index])
		else: fast_spells.append(FastSpellBindingView.new(index, binding, content.magic.spell_by_id(binding.spell_id) if binding != null and not binding.is_empty() else null))


func apply_equipment(equipment: CharacterCombatEquipment) -> void:
	if equipment == null or not equipment.valid:
		return
	damage_bonus = equipment.effective_damage_bonus
	luck = equipment.effective_luck
	armor = equipment.effective_armor
	_refresh_display_bonuses(equipment.equipped_damage_bonus)


func _refresh_display_bonuses(equipped_damage: int) -> void:
	attack_bonus = to_hit + 5 * equipped_damage
	attack_bonus += 15 if _has_condition(ConditionRules.STRONG) else 0
	attack_bonus -= 15 if _has_condition(ConditionRules.SLOW) else 0
	attack_bonus -= 10 if _has_condition(ConditionRules.CONFUSED) else 0
	attack_bonus -= 15 if _has_condition(ConditionRules.BLIND) else 0
	attack_bonus += 5 if _has_condition(ConditionRules.MAGIC_AURA) else 0
	attack_bonus -= 5 if _has_condition(ConditionRules.CURSED) else 0
	attack_bonus -= _condition_magnitude(ConditionRules.TANGLED)
	attack_bonus -= _condition_magnitude(ConditionRules.HINDERED_ATTACKS)
	defense_bonus = armor
	defense_bonus += 10 if _has_condition(ConditionRules.INVISIBLE) else 0
	defense_bonus -= 15 if _has_condition(ConditionRules.SLOW) else 0
	defense_bonus -= 10 if _has_condition(ConditionRules.CONFUSED) else 0
	defense_bonus -= 15 if _has_condition(ConditionRules.BLIND) else 0
	defense_bonus += 5 if _has_condition(ConditionRules.MAGIC_AURA) else 0
	defense_bonus -= 5 if _has_condition(ConditionRules.CURSED) else 0
	defense_bonus -= _condition_magnitude(ConditionRules.TANGLED)
	defense_bonus -= _condition_magnitude(ConditionRules.HINDERED_DEFENSE)
	defense_bonus += _condition_magnitude(ConditionRules.DEFENSE_BONUS)
	defense_bonus += 2 * _condition_magnitude(ConditionRules.SHIELD_FROM_HITS)


func _condition(index: int) -> int:
	return condition_values[index] if index >= 0 and index < condition_values.size() else 0


func _has_condition(index: int) -> bool:
	return _condition(index) != 0 or (implied_condition_mask & (1 << index)) != 0


func _condition_magnitude(index: int) -> int:
	var raw := absi(_condition(index))
	if raw > 0:
		return raw
	return 1 if (implied_condition_mask & (1 << index)) != 0 else 0


static func _worn_definitions_if_suppressed(character: CharacterState, content: RealmzContent, defs: Dictionary) -> Array[ItemDefinition]:
	if content == null or not ActorEffectiveState.is_character_equipment_suppressed(character, defs):
		return []
	var worn: Array[ItemDefinition] = []
	for item: ItemInstance in character.inventory():
		if item != null and item.equipped:
			var definition := content.items.item_by_id(item.definition_id)
			if definition != null:
				worn.append(definition)
	return worn


static func _buildimplied_condition_mask(character: CharacterState, defs: Dictionary) -> int:
	if character == null or character.active_effects.is_empty():
		return 0
	var mask: int = 0
	for slot: int in 40:
		if ActorEffectiveState.has_character_condition(character, slot, defs) and not character.conditions.is_active(slot):
			mask |= (1 << slot)
	return mask


func _populate_race_details(race: RaceDefinition) -> void:
	race_traits = [
		CharacterMetricView.new(&"base-movement", 0, "Base Movement", race.base_movement),
		CharacterMetricView.new(&"magic-resistance", 1, "Magic Resistance", race.magic_resistance),
		CharacterMetricView.new(&"two-hand", 2, "Two-Hand Bonus", race.two_hand_bonus),
		CharacterMetricView.new(&"missile", 3, "Missile Bonus", race.missile_bonus),
		CharacterMetricView.new(&"base-attacks", 4, "Base Attacks", race.base_attacks),
		CharacterMetricView.new(&"maximum-attacks", 5, "Maximum Attacks", race.maximum_attacks),
		CharacterMetricView.new(&"maximum-age", 6, "Maximum Age", race.max_age, "Does not die of age" if race.does_not_die else ""),
		CharacterMetricView.new(&"regeneration", 7, "Regenerates", 1 if race.can_regenerate else 0, "Yes" if race.can_regenerate else "No"),
	]
	for band_index: int in 5:
		var age_range := race.age_range(band_index)
		var active := age_years >= age_range.x and age_years <= age_range.y
		age_bands.append(CharacterAgeBandView.new(band_index + 1, age_group_label(band_index + 1), age_range, active, race.age_change(band_index), AGE_CHANGE_NAMES))


func _populate_caste_details(caste: CasteDefinition) -> void:
	caste_traits = [
		CharacterMetricView.new(&"minimum-age-group", 0, "Minimum Age Group", caste.minimum_age_group, age_group_label(caste.minimum_age_group)),
		CharacterMetricView.new(&"movement-bonus", 1, "Movement Bonus", caste.movement_bonus),
		CharacterMetricView.new(&"magic-resistance-multiplier", 2, "Magic Resistance Multiplier", caste.magic_resistance_multiplier),
		CharacterMetricView.new(&"two-hand", 3, "Two-Hand Bonus", caste.two_hand_bonus),
		CharacterMetricView.new(&"maximum-stamina-bonus", 4, "Maximum Stamina Bonus", caste.maximum_stamina_bonus),
		CharacterMetricView.new(&"bonus-attacks", 5, "Bonus Attacks", caste.bonus_attacks),
		CharacterMetricView.new(&"maximum-attacks", 6, "Maximum Attacks", caste.maximum_attacks),
		CharacterMetricView.new(&"missile-use", 7, "Can Use Missile Weapons", 1 if caste.can_use_missile else 0, "Yes" if caste.can_use_missile else "No"),
		CharacterMetricView.new(&"missile-bonus", 8, "Receives Missile Bonus", 1 if caste.gets_missile_bonus else 0, "Yes" if caste.gets_missile_bonus else "No"),
	]


static func _attacks_per_round(total: int) -> String:
	if total >= 2 and total <= 19:
		return "%d/%d" % [floori(float(total) / 2.0) if total % 2 == 0 else total, 1 if total % 2 == 0 else 2]
	if total > 12:
		return ">/10"
	return "1/1"


static func _label_at(labels: Array[String], index: int, fallback: String) -> String:
	return fallback if index < 0 or index >= labels.size() else labels[index]


static func age_group_label(group: int) -> String:
	return CharacterAgingResult.age_group_name(group)
