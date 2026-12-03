## Decodes schema-v8 StatusEffect definitions and record script-hook bindings.

class_name PackageStatusEffectDecoder
extends PackageDecoderBase

const MAX_STATUS_EFFECTS := 1024
const VALID_KINDS: Array[String] = ["buff", "debuff", "form", "passive", "hidden"]
const VALID_DURATION_UNITS: Array[String] = ["rounds", "minutes", "permanent"]
const VALID_STACK_MODES: Array[String] = ["refresh", "add-stacks", "max-intensity", "independent"]
const VALID_MODIFIER_OPS: Array[String] = ["add", "mul-pct", "set-min", "set-max"]
const VALID_TRAITS: Array[String] = [
	"runs-away", "helpless", "tangled", "cursed", "slow", "speedy",
	"invisible", "petrified", "blind", "confused", "silenced", "charmed", "berserk",
]
const VALID_SPELL_SCHOOLS: Array[String] = ["sorcerer", "priest", "enchanter", "special"]
const VALID_LOCKED_SLOTS: Array[String] = [
	"ring", "accessory", "weapon", "shield", "armor", "helm", "gauntlets", "cloak",
	"belt", "boots", "quiver", "bracers", "necklace", "scroll-case", "instrument", "missile",
	"all",
]
const EFFECT_HOOK_KEYS: Array[String] = [
	"onApply", "onBattleStart", "onBattleEnd", "onTurnStart", "onTurnEnd", "onBeforeAttack",
	"onBeforeDamage", "onAfterDamage", "onActorDowned", "onTimeTick", "onExpire", "onDispel",
]
const SPELL_HOOK_KEYS: Array[String] = ["onValidate", "onCast"]
const ITEM_HOOK_KEYS: Array[String] = [
	"onUse", "onEquip", "onUnequip", "onBattleStart", "onBattleEnd",
	"onTurnStart", "onTurnEnd", "onBeforeAttack", "onBeforeDamage", "onAfterDamage", "onActorDowned",
]
const MONSTER_HOOK_KEYS: Array[String] = [
	"chooseAiAction", "onBattleStart", "onBattleEnd", "onTurnStart",
	"onTurnEnd", "onBeforeAttack", "onBeforeDamage", "onAfterDamage", "onActorDowned",
]
const RECORD_FIELDS: Array[String] = [
	"id", "name", "description", "iconResource", "kind", "tags", "combatOnly",
	"clearOnDeath", "durationUnit", "defaultDuration", "stackMode", "maxStacks",
	"formPriority", "impliesConditions", "formOverlay", "modifiers", "hooks",
]


func decode_status_effects(value: Variant, campaign_id: String, allow_rule_hooks: bool) -> Variant:
	if not value is Array:
		_reject("Content statusEffects must be an array.")
		return null
	var records: Array = value
	if records.size() > MAX_STATUS_EFFECTS:
		_reject("Content statusEffects exceeds %d definitions." % MAX_STATUS_EFFECTS)
		return null
	var prefix := "scenario.%s.effect." % campaign_id
	var definitions: Dictionary = {}
	for entry: Variant in records:
		var decoded := _decode_effect_record(entry, prefix, definitions, allow_rule_hooks)
		if decoded == null:
			return null
		definitions[decoded.id] = decoded
	return definitions


func decode_script_hooks(value: Variant, allowed_keys: Array[String], label: String) -> Variant:
	if not value is Dictionary:
		_reject("%s scriptHooks must be an object." % label)
		return null
	var source: Dictionary = value
	var hooks: Dictionary = {}
	for raw_key: Variant in source.keys():
		if not raw_key is String:
			_reject("%s scriptHooks contains a non-string hook key." % label)
			return null
		var key: String = raw_key
		if not allowed_keys.has(key):
			_reject("%s scriptHooks contains unknown hook '%s'." % [label, key])
			return null
		var raw_action: Variant = source[key]
		if raw_action == null:
			continue
		if not raw_action is String:
			_reject("%s scriptHooks.%s must be an action ID or null." % [label, key])
			return null
		var action_id: String = raw_action
		if action_id.is_empty() or action_id.length() > 255:
			_reject("%s scriptHooks.%s must be a non-empty action ID." % [label, key])
			return null
		hooks[key] = action_id
	return hooks


func _decode_effect_record(entry: Variant, prefix: String, seen: Dictionary, allow_rule_hooks: bool) -> StatusEffectDefinition:
	if not entry is Dictionary:
		_reject("StatusEffect definition is not an object.")
		return null
	var record: Dictionary = entry
	if not _exact_fields(record, RECORD_FIELDS):
		_reject("StatusEffect definition has missing or unknown fields.")
		return null
	var scalars := _validate_effect_scalars(record, prefix, seen)
	if scalars.is_empty():
		return null
	var tags_value: Variant = _decode_slug_array(record["tags"], 16, "StatusEffect tags")
	var traits_value: Variant = _decode_traits(record["impliesConditions"])
	var modifiers_value: Variant = _decode_modifiers(record["modifiers"])
	var hooks_value: Variant = decode_script_hooks(record["hooks"], EFFECT_HOOK_KEYS, "StatusEffect")
	if tags_value == null or traits_value == null or modifiers_value == null or hooks_value == null:
		return null
	var hooks: Dictionary = hooks_value
	if not hooks.is_empty() and not allow_rule_hooks:
		_reject("StatusEffect hooks require the realmz.scenario.rule-hooks-v1 capability.")
		return null
	var effect_id: String = scalars["id"]
	var effect_name: String = scalars["name"]
	var effect_kind: String = scalars["kind"]
	var duration_unit: String = scalars["durationUnit"]
	var stack_mode: String = scalars["stackMode"]
	var default_duration: int = scalars["defaultDuration"]
	var max_stacks: int = scalars["maxStacks"]
	var form_priority: int = scalars["formPriority"]
	var combat_only: bool = record["combatOnly"]
	var clear_on_death: bool = record["clearOnDeath"]
	var tags: Array = tags_value
	var traits: Array = traits_value
	var modifiers: Array = modifiers_value
	var effect := StatusEffectDefinition.new(effect_id, effect_name, StringName(effect_kind))
	effect.description = scalars["description"]
	effect.icon_resource = scalars["iconResource"]
	effect.tags.assign(tags)
	effect.combat_only = combat_only
	effect.clear_on_death = clear_on_death
	effect.duration_unit = StringName(duration_unit)
	effect.default_duration = default_duration
	effect.stack_mode = StringName(stack_mode)
	effect.max_stacks = max_stacks
	effect.form_priority = form_priority
	effect.implies_conditions.assign(traits)
	effect.modifiers.assign(modifiers)
	effect.hooks = hooks
	if record["formOverlay"] != null:
		if effect.kind != &"form":
			_reject("Only kind 'form' StatusEffect definitions may define formOverlay.")
			return null
		effect.form_overlay = _decode_form_overlay(record["formOverlay"])
		if effect.form_overlay == null:
			return null
	return effect


func _validate_effect_scalars(record: Dictionary, prefix: String, seen: Dictionary) -> Dictionary:
	if not record["id"] is String or not record["name"] is String or not record["description"] is String or not record["iconResource"] is String:
		_reject("StatusEffect identity or text fields are malformed.")
		return {}
	var effect_id: String = record["id"]
	var effect_name: String = record["name"]
	var description: String = record["description"]
	var icon_resource: String = record["iconResource"]
	if not effect_id.begins_with(prefix) or effect_id.length() > 255 or seen.has(effect_id) or effect_name.is_empty() or effect_name.length() > 128 or description.length() > 1024 or icon_resource.length() > 255:
		_reject("StatusEffect '%s' has an invalid, out-of-namespace, or duplicate identity." % effect_id)
		return {}
	if not record["kind"] is String or not record["durationUnit"] is String or not record["stackMode"] is String or not record["combatOnly"] is bool or not record["clearOnDeath"] is bool:
		_reject("StatusEffect '%s' enum or boolean fields are malformed." % effect_id)
		return {}
	var kind: String = record["kind"]
	var duration_unit: String = record["durationUnit"]
	var stack_mode: String = record["stackMode"]
	if not VALID_KINDS.has(kind) or not VALID_DURATION_UNITS.has(duration_unit) or not VALID_STACK_MODES.has(stack_mode):
		_reject("StatusEffect '%s' uses an unsupported kind, durationUnit, or stackMode." % effect_id)
		return {}
	var ints_value: Variant = _validated_integer_fields(record, ["defaultDuration", "maxStacks", "formPriority"], "StatusEffect")
	if ints_value == null:
		return {}
	var ints: Dictionary = ints_value
	var default_duration: int = ints["defaultDuration"]
	var max_stacks: int = ints["maxStacks"]
	var form_priority: int = ints["formPriority"]
	if default_duration < 0 or default_duration > 32767 or max_stacks < 1 or max_stacks > 64 or form_priority < -32768 or form_priority > 32767:
		_reject("StatusEffect '%s' numeric fields are out of bounds." % effect_id)
		return {}
	return {
		"id": effect_id, "name": effect_name, "description": description, "iconResource": icon_resource,
		"kind": kind, "durationUnit": duration_unit, "stackMode": stack_mode,
		"defaultDuration": default_duration, "maxStacks": max_stacks, "formPriority": form_priority,
	}


func _decode_slug_array(value: Variant, max_items: int, label: String) -> Variant:
	if not value is Array:
		_reject("%s must be an array." % label)
		return null
	var items: Array = value
	if items.size() > max_items:
		_reject("%s exceeds %d entries." % [label, max_items])
		return null
	var result: Array[StringName] = []
	for entry: Variant in items:
		if not entry is String:
			_reject("%s contains a non-string entry." % label)
			return null
		var slug: String = entry
		if slug.is_empty() or slug.length() > 64 or slug != slug.to_lower() or result.has(StringName(slug)):
			_reject("%s contains an invalid or duplicate slug '%s'." % [label, slug])
			return null
		result.append(StringName(slug))
	return result


func _decode_traits(value: Variant) -> Variant:
	var slugs_value: Variant = _decode_slug_array(value, 16, "StatusEffect impliesConditions")
	if slugs_value == null:
		return null
	var slugs: Array[StringName] = slugs_value
	for slug: StringName in slugs:
		if not VALID_TRAITS.has(String(slug)):
			_reject("StatusEffect impliesConditions contains unknown trait '%s'." % String(slug))
			return null
	return slugs


func _decode_modifiers(value: Variant) -> Variant:
	if not value is Array:
		_reject("StatusEffect modifiers must be an array.")
		return null
	var items: Array = value
	if items.size() > 64:
		_reject("StatusEffect modifiers exceed 64 entries.")
		return null
	var result: Array[StatusEffectDefinition.StatModifier] = []
	for entry: Variant in items:
		if not entry is Dictionary:
			_reject("StatusEffect modifier must be an object.")
			return null
		var record: Dictionary = entry
		if not _exact_fields(record, ["stat", "op", "value", "perStack"]) or not record["stat"] is String or not record["op"] is String or not _is_integer(record["value"]) or not record["perStack"] is bool:
			_reject("StatusEffect modifier is malformed.")
			return null
		var stat: String = record["stat"]
		var op: String = record["op"]
		var mod_value := _integer(record["value"])
		if stat.is_empty() or stat.length() > 64 or not VALID_MODIFIER_OPS.has(op) or mod_value < -32768 or mod_value > 32767:
			_reject("StatusEffect modifier has invalid stat, op, or integer range.")
			return null
		var per_stack: bool = record["perStack"]
		result.append(StatusEffectDefinition.StatModifier.new(StringName(stat), StringName(op), mod_value, per_stack))
	return result


func _decode_form_overlay(value: Variant) -> StatusEffectDefinition.FormOverlay:
	if not value is Dictionary:
		_reject("StatusEffect formOverlay must be an object.")
		return null
	var record: Dictionary = value
	var required: Array[String] = ["portraitResource", "combatIconResource", "suppressEquipment", "lockedSlots", "statOverrides", "attackOverrides", "grantedSpells", "suppressedSpellSchools"]
	var allowed := required.duplicate()
	if record.has("monsterIconId"):
		allowed.append("monsterIconId")
	if record.has("saveOverrides"):
		allowed.append("saveOverrides")
	if not _exact_fields(record, allowed) or not record["portraitResource"] is String or not record["combatIconResource"] is String or not record["suppressEquipment"] is bool:
		_reject("StatusEffect formOverlay is malformed.")
		return null
	var overlay := StatusEffectDefinition.FormOverlay.new()
	overlay.portrait_resource = record["portraitResource"]
	overlay.combat_icon_resource = record["combatIconResource"]
	var suppress_eq: bool = record["suppressEquipment"]
	overlay.suppress_equipment = suppress_eq
	if record.has("monsterIconId"):
		if not _is_integer(record["monsterIconId"]):
			_reject("StatusEffect formOverlay.monsterIconId must be an integer.")
			return null
		overlay.monster_icon_id = _integer(record["monsterIconId"])
	var locked_value: Variant = _decode_locked_slots(record["lockedSlots"])
	var schools_value: Variant = _decode_spell_schools(record["suppressedSpellSchools"])
	var spells_value: Variant = _string_list(record["grantedSpells"], "formOverlay.grantedSpells")
	var stats_value: Variant = _decode_int_map(record["statOverrides"], "formOverlay.statOverrides")
	var attacks_value: Variant = _decode_attack_overrides(record["attackOverrides"])
	if locked_value == null or schools_value == null or spells_value == null or stats_value == null or attacks_value == null:
		return null
	var locked_arr: Array = locked_value
	var schools_arr: Array = schools_value
	var spells_arr: Array = spells_value
	var attacks_arr: Array = attacks_value
	overlay.locked_slots.assign(locked_arr)
	overlay.suppressed_spell_schools.assign(schools_arr)
	overlay.granted_spells.assign(spells_arr)
	overlay.stat_overrides = stats_value
	overlay.attack_overrides.assign(attacks_arr)
	if record.has("saveOverrides"):
		var saves_value: Variant = _decode_int_map(record["saveOverrides"], "formOverlay.saveOverrides")
		if saves_value == null:
			return null
		overlay.save_overrides = saves_value
	return overlay


func _decode_locked_slots(value: Variant) -> Variant:
	var slugs_value: Variant = _decode_slug_array(value, VALID_LOCKED_SLOTS.size(), "formOverlay.lockedSlots")
	if slugs_value == null:
		return null
	var slugs: Array[StringName] = slugs_value
	for slug: StringName in slugs:
		if not VALID_LOCKED_SLOTS.has(String(slug)):
			_reject("formOverlay.lockedSlots contains unknown slot '%s'." % String(slug))
			return null
	return slugs


func _decode_spell_schools(value: Variant) -> Variant:
	var slugs_value: Variant = _decode_slug_array(value, 8, "formOverlay.suppressedSpellSchools")
	if slugs_value == null:
		return null
	var slugs: Array[StringName] = slugs_value
	for slug: StringName in slugs:
		if not VALID_SPELL_SCHOOLS.has(String(slug)):
			_reject("formOverlay.suppressedSpellSchools contains unknown school '%s'." % String(slug))
			return null
	return slugs


func _decode_int_map(value: Variant, label: String) -> Variant:
	if not value is Dictionary:
		_reject("%s must be an object." % label)
		return null
	var source: Dictionary = value
	if source.size() > 64:
		_reject("%s exceeds 64 entries." % label)
		return null
	var result: Dictionary = {}
	for raw_key: Variant in source.keys():
		if not raw_key is String or not _is_integer(source[raw_key]):
			_reject("%s must map strings to integers." % label)
			return null
		var key: String = raw_key
		var entry_value := _integer(source[key])
		if key.is_empty() or key.length() > 64 or entry_value < -32768 or entry_value > 32767:
			_reject("%s entry '%s' is out of bounds." % [label, key])
			return null
		result[StringName(key)] = entry_value
	return result


func _decode_attack_overrides(value: Variant) -> Variant:
	if not value is Array:
		_reject("formOverlay.attackOverrides must be an array.")
		return null
	var items: Array = value
	if items.size() > 16:
		_reject("formOverlay.attackOverrides exceeds 16 entries.")
		return null
	var result: Array[StatusEffectDefinition.AttackOverride] = []
	for entry: Variant in items:
		if not entry is Dictionary:
			_reject("formOverlay attack override must be an object.")
			return null
		var record: Dictionary = entry
		var fields: Array[String] = ["name", "attacks", "diceCount", "diceSides", "damageBonus", "range", "damageType"]
		if not _exact_fields(record, fields) or not record["name"] is String or not record["damageType"] is String:
			_reject("formOverlay attack override is malformed.")
			return null
		var ints_value: Variant = _validated_integer_fields(record, ["attacks", "diceCount", "diceSides", "damageBonus", "range"], "formOverlay attack override")
		if ints_value == null:
			return null
		var ints: Dictionary = ints_value
		var attack_name: String = record["name"]
		var damage_type: String = record["damageType"]
		var atk_count: int = ints["attacks"]
		var dice_count: int = ints["diceCount"]
		var dice_sides: int = ints["diceSides"]
		var dmg_bonus: int = ints["damageBonus"]
		var atk_range: int = ints["range"]
		if attack_name.is_empty() or damage_type.is_empty() or atk_count < 0 or atk_count > 32 or dice_count < 1 or dice_count > 64 or dice_sides < 1 or dice_sides > 1000 or atk_range < 1 or atk_range > 90:
			_reject("formOverlay attack override has out-of-range values.")
			return null
		result.append(StatusEffectDefinition.AttackOverride.new(attack_name, atk_count, dice_count, dice_sides, dmg_bonus, atk_range, StringName(damage_type)))
	return result
