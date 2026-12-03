## Lists the weight, combat and bonus facts Treasure shows for one reward item. An unidentified
## item shows its weight and hands, marks its damage, armor and charges unknown, and omits bonuses.

class_name ClassicRewardItemFacts
extends RefCounted


static func project(item: ItemInstance, definition: ItemDefinition) -> Array[Dictionary]:
	var hidden := not item.identified
	var facts: Array[Dictionary] = [{"label": "Weight", "value": str(definition.instance_weight(item.charges))}]
	if definition.hands != 0:
		facts.append({"label": "Hands", "value": str(definition.hands)})
	if definition.vs_small != 0:
		facts.append({"label": "Damage", "value": "?" if hidden else "%d–%d" % [1 + definition.damage_bonus, definition.damage_bonus + definition.vs_small]})
	if definition.vs_large != 0:
		facts.append({"label": "Large damage", "value": "?" if hidden else "%d–%d" % [1 + definition.damage_bonus, definition.damage_bonus + definition.vs_large]})
	if definition.armor_bonus != 0:
		facts.append({"label": "Armor", "value": "?" if hidden else "%+d" % definition.armor_bonus})
	if not hidden:
		_append_nonzero(facts, "Damage bonus", definition.damage_bonus)
		_append_nonzero(facts, "Strength", definition.strength_bonus)
		_append_nonzero(facts, "Luck", definition.luck_bonus)
		_append_nonzero(facts, "Movement", definition.movement_bonus)
		_append_nonzero(facts, "Magic resistance", definition.magic_resistance_bonus)
		_append_nonzero(facts, "Spell points", definition.spell_point_bonus)
		_append_nonzero(facts, "Heat damage", definition.heat)
		_append_nonzero(facts, "Cold damage", definition.cold)
		_append_nonzero(facts, "Electrical damage", definition.electric)
		_append_nonzero(facts, "Versus undead", definition.vs_undead)
		_append_nonzero(facts, "Versus demons/devils", definition.vs_demon_devil)
		_append_nonzero(facts, "Versus evil", definition.vs_evil)
	if item.charges > 0:
		facts.append({"label": "Charges", "value": "?" if hidden else str(item.charges)})
	return facts


static func _append_nonzero(facts: Array[Dictionary], label: String, value: int) -> void:
	if value != 0:
		facts.append({"label": label, "value": "%+d" % value})
