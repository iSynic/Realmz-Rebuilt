## Describes the resolved effective attack profile for a character or monster.

class_name ActorAttackProfile
extends RefCounted


var name: String = "Unarmed"
var weapon_id: String = ""
var attack_count: int = 1
var dice_count: int = 1
var dice_sides: int = 1
var damage_min: int = 1
var damage_max: int = 1
var damage_bonus: int = 0
var range_cells: int = 1
var damage_type: StringName = &"physical"
var uses_form_override: bool = false


func _init(profile_name: String = "Unarmed", active_weapon_id: String = "", attacks: int = 1, count_dice: int = 1, sides_dice: int = 1, min_damage: int = 1, max_damage: int = 1, bonus_damage: int = 0, attack_range: int = 1, kind_damage: StringName = &"physical", form_override: bool = false) -> void:
	name = profile_name
	weapon_id = active_weapon_id
	attack_count = attacks
	dice_count = count_dice
	dice_sides = sides_dice
	damage_min = min_damage
	damage_max = max_damage
	damage_bonus = bonus_damage
	range_cells = attack_range
	damage_type = kind_damage
	uses_form_override = form_override
