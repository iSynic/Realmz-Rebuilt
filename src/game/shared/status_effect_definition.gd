## Defines an immutable status-effect or shapeshift-form record shared across gameplay features.

class_name StatusEffectDefinition
extends RefCounted


class AttackOverride extends RefCounted:
	var name: String = ""
	var attacks: int = 1
	var dice_count: int = 1
	var dice_sides: int = 1
	var damage_bonus: int = 0
	var range_cells: int = 1
	var damage_type: StringName = &"physical"

	func _init(attack_name: String = "", attack_count: int = 1, count_dice: int = 1, sides_dice: int = 1, bonus_damage: int = 0, attack_range: int = 1, kind_damage: StringName = &"physical") -> void:
		name = attack_name
		attacks = attack_count
		dice_count = count_dice
		dice_sides = sides_dice
		damage_bonus = bonus_damage
		range_cells = attack_range
		damage_type = kind_damage


class FormOverlay extends RefCounted:
	var portrait_resource: String = ""
	var combat_icon_resource: String = ""
	var monster_icon_id: int = -1
	var suppress_equipment: bool = false
	var locked_slots: Array[StringName] = []
	var stat_overrides: Dictionary = {}
	var save_overrides: Dictionary = {}
	var attack_overrides: Array[AttackOverride] = []
	var granted_spells: Array[String] = []
	var suppressed_spell_schools: Array[StringName] = []


class StatModifier extends RefCounted:
	var stat: StringName = &""
	var op: StringName = &"add"
	var value: int = 0
	var per_stack: bool = false

	func _init(target_stat: StringName = &"", operation: StringName = &"add", modifier_value: int = 0, scale_per_stack: bool = false) -> void:
		stat = target_stat
		op = operation
		value = modifier_value
		per_stack = scale_per_stack


var id: String = ""
var name: String = ""
var description: String = ""
var icon_resource: String = ""
var kind: StringName = &"buff"
var tags: Array[StringName] = []
var combat_only: bool = false
var clear_on_death: bool = true
var duration_unit: StringName = &"rounds"
var default_duration: int = 0
var stack_mode: StringName = &"refresh"
var max_stacks: int = 1
var form_priority: int = 0
var implies_conditions: Array[StringName] = []
var form_overlay: FormOverlay = null
var modifiers: Array[StatModifier] = []
var hooks: Dictionary = {}


func _init(effect_id: String = "", effect_name: String = "", effect_kind: StringName = &"buff") -> void:
	id = effect_id
	name = effect_name
	kind = effect_kind


func implies_condition_slot(condition_slot: int) -> bool:
	if condition_slot < 0:
		return false
	for slug: StringName in implies_conditions:
		if implied_condition_slot(slug) == condition_slot:
			return true
	return false


static func implied_condition_slot(trait_slug: StringName) -> int:
	match trait_slug:
		&"runs-away":
			return ConditionRules.RUNS_AWAY
		&"helpless":
			return ConditionRules.HELPLESS
		&"tangled":
			return ConditionRules.TANGLED
		&"cursed":
			return ConditionRules.CURSED
		&"slow":
			return ConditionRules.SLOW
		&"speedy":
			return ConditionRules.SPEEDY
		&"invisible":
			return ConditionRules.INVISIBLE
		&"charmed":
			return ConditionRules.ANIMATED
		&"petrified":
			return ConditionRules.TURNED_TO_STONE
		&"blind":
			return ConditionRules.BLIND
		&"confused":
			return ConditionRules.CONFUSED
		&"silenced":
			return ConditionRules.SILENCED
	return -1


static func spell_school_slug(spell: SpellDefinition) -> StringName:
	if spell == null:
		return &""
	match spell.classic_id / 1000:
		1:
			return &"sorcerer"
		2:
			return &"priest"
		3:
			return &"enchanter"
		4:
			return &"special"
	return &""


static func slot_for_item_type(item_type: int) -> StringName:
	match absi(item_type):
		0:
			return &"ring"
		1:
			return &"accessory"
		2:
			return &"weapon"
		3:
			return &"shield"
		4:
			return &"armor"
		5:
			return &"helm"
		6:
			return &"gauntlets"
		7:
			return &"cloak"
		8:
			return &"belt"
		9:
			return &"boots"
		10:
			return &"quiver"
		11:
			return &"bracers"
		12:
			return &"necklace"
		13:
			return &"scroll-case"
		14:
			return &"instrument"
		15:
			return &"missile"
	return &"wearable"
