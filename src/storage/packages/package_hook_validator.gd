## Validates schema-v8 Phase 3 hook bindings, contexts, capabilities, and yield classes.

class_name PackageHookValidator
extends PackageDecoderBase

const YIELDING_CAPABILITIES: Array[String] = [
	"core.combat.start",
	"core.economy.grant-treasure",
	"core.presentation.choice",
	"core.time.advance",
	"core.presentation.acknowledge",
	"core.party.pick-character",
	"core.input.ask-number",
	"core.service.open-shop",
	"core.service.open-temple",
	"core.ui.pick-list",
	"core.ui.pick-companion",
]
const PHASE2_EXPLORATION_CAPABILITIES: Array[String] = [
	"core.trigger.keep",
	"core.trigger.disable",
	"core.world.push-back",
	"core.world.teleport",
	"core.world.set-tile",
	"core.presentation.acknowledge",
	"core.presentation.sound",
	"core.presentation.picture",
	"core.party.pick-character",
	"core.input.ask-number",
	"core.party.members",
	"core.character.add-condition",
	"core.character.clear-condition",
	"core.inventory.has-item",
	"core.inventory.take-item",
	"core.rng.roll",
	"core.character.check-stat",
	"core.character.check-skill",
	"core.quest.read",
	"core.quest.write",
	"core.service.open-shop",
	"core.service.open-temple",
]
const STATUS_EFFECT_CAPABILITIES: Array[String] = [
	"core.effect.apply",
	"core.effect.remove",
	"core.effect.dispel-tag",
	"core.effect.has",
	"core.effect.expire",
	"core.effect.read-payload",
	"core.effect.write-payload",
]
const PHASE3_ACTOR_CAPABILITIES: Array[String] = [
	"core.actor.name",
	"core.actor.stat",
	"core.actor.hp",
	"core.actor.max-hp",
	"core.actor.damage",
	"core.actor.heal",
	"core.actor.teach-spell",
	"core.ui.pick-list",
]
const COMPANION_CAPABILITIES: Array[String] = [
	"core.companion.list",
	"core.companion.recruit",
	"core.companion.release",
	"core.companion.summon",
	"core.companion.dismiss",
	"core.companion.is-active",
	"core.companion.hp",
	"core.companion.heal",
	"core.companion.grant-xp",
	"core.companion.transform",
	"core.ui.pick-companion",
]


func validate(scenario: ScenarioDefinition, spells: Array[SpellDefinition], items: Array[ItemDefinition], monsters: Array[MonsterDefinition], status_effects: Dictionary, schema_version: int, has_status_effects_cap: bool, has_rule_hooks_cap: bool, has_companions_cap: bool = false, has_safe_exploration_cap: bool = false) -> bool:
	if scenario == null:
		return true
	if not _validate_action_capabilities(scenario, schema_version, has_status_effects_cap, has_rule_hooks_cap, has_companions_cap, has_safe_exploration_cap):
		return false
	var spell_ids := _definition_ids(spells)
	var yielding_actions := _compute_yielding_actions(scenario)
	if not _validate_status_effects(scenario, status_effects, spell_ids, yielding_actions, has_rule_hooks_cap):
		return false
	if not _validate_spell_hooks(scenario, spells, yielding_actions, has_rule_hooks_cap):
		return false
	if not _validate_item_hooks(scenario, items, yielding_actions, has_rule_hooks_cap):
		return false
	return _validate_monster_hooks(scenario, monsters, yielding_actions, has_rule_hooks_cap)


func _validate_action_capabilities(scenario: ScenarioDefinition, schema_version: int, has_status_effects_cap: bool, has_rule_hooks_cap: bool, has_companions_cap: bool, has_safe_exploration_cap: bool) -> bool:
	for action_id: String in scenario.action_ids():
		var action := scenario.action_by_id(action_id)
		if action == null:
			continue
		for capability: String in action.required_capabilities():
			if PHASE2_EXPLORATION_CAPABILITIES.has(capability):
				if schema_version < 8 or not has_safe_exploration_cap:
					return _reject("Scenario Action '%s' uses '%s' without schema v8 and realmz.scenario.safe-exploration-v1." % [action.id, capability])
			elif COMPANION_CAPABILITIES.has(capability):
				if schema_version < 8 or not has_companions_cap:
					return _reject("Scenario Action '%s' uses '%s' without schema v8 and realmz.scenario.companions-v1." % [action.id, capability])
			elif STATUS_EFFECT_CAPABILITIES.has(capability):
				if schema_version < 8 or not has_status_effects_cap:
					return _reject("Scenario Action '%s' uses '%s' without schema v8 and realmz.scenario.status-effects-v1." % [action.id, capability])
			elif PHASE3_ACTOR_CAPABILITIES.has(capability):
				if schema_version < 8 or (not has_rule_hooks_cap and not has_status_effects_cap and not has_companions_cap):
					return _reject("Scenario Action '%s' uses Phase 3 capability '%s' without schema v8 Phase 3 capabilities." % [action.id, capability])
	return true


func _validate_status_effects(scenario: ScenarioDefinition, status_effects: Dictionary, spell_ids: Dictionary, yielding_actions: Dictionary, has_rule_hooks_cap: bool) -> bool:
	for effect_id: Variant in status_effects.keys():
		var effect: StatusEffectDefinition = status_effects[effect_id]
		if effect.form_overlay != null:
			for granted_spell: String in effect.form_overlay.granted_spells:
				if not spell_ids.has(granted_spell):
					return _reject("StatusEffect '%s' grants missing spell '%s'." % [effect.id, granted_spell])
		for hook_key: Variant in effect.hooks.keys():
			var key_text: String = hook_key if hook_key is String else ""
			if not has_rule_hooks_cap:
				return _reject("StatusEffect '%s' binds hook '%s' without realmz.scenario.rule-hooks-v1." % [effect.id, key_text])
			var action_id: String = effect.hooks[hook_key]
			if not _validate_hook_binding(scenario, action_id, &"rule-modifier", false, yielding_actions, "StatusEffect '%s' hook '%s'" % [effect.id, key_text]):
				return false
	return true


func _validate_spell_hooks(scenario: ScenarioDefinition, spells: Array[SpellDefinition], yielding_actions: Dictionary, has_rule_hooks_cap: bool) -> bool:
	for spell: SpellDefinition in spells:
		for hook_key: Variant in spell.script_hooks.keys():
			if not has_rule_hooks_cap:
				return _reject("Spell '%s' binds scriptHooks without realmz.scenario.rule-hooks-v1." % spell.id)
			var key: String = hook_key
			var action_id: String = spell.script_hooks[key]
			var allows_yield := key == "onCast"
			if not _validate_hook_binding(scenario, action_id, &"spell", allows_yield, yielding_actions, "Spell '%s' hook '%s'" % [spell.id, key]):
				return false
	return true


func _validate_item_hooks(scenario: ScenarioDefinition, items: Array[ItemDefinition], yielding_actions: Dictionary, has_rule_hooks_cap: bool) -> bool:
	for item: ItemDefinition in items:
		for hook_key: Variant in item.script_hooks.keys():
			if not has_rule_hooks_cap:
				return _reject("Item '%s' binds scriptHooks without realmz.scenario.rule-hooks-v1." % item.id)
			var key: String = hook_key
			var action_id: String = item.script_hooks[key]
			var context := &"item" if key in ["onUse", "onEquip", "onUnequip"] else &"rule-modifier"
			var allows_yield := key == "onUse"
			if not _validate_hook_binding(scenario, action_id, context, allows_yield, yielding_actions, "Item '%s' hook '%s'" % [item.id, key]):
				return false
	return true


func _validate_monster_hooks(scenario: ScenarioDefinition, monsters: Array[MonsterDefinition], yielding_actions: Dictionary, has_rule_hooks_cap: bool) -> bool:
	for monster: MonsterDefinition in monsters:
		for hook_key: Variant in monster.script_hooks.keys():
			if not has_rule_hooks_cap:
				return _reject("Monster '%s' binds scriptHooks without realmz.scenario.rule-hooks-v1." % monster.id)
			var key: String = hook_key
			var action_id: String = monster.script_hooks[key]
			var context := &"monster-ai" if key == "chooseAiAction" else &"rule-modifier"
			if not _validate_hook_binding(scenario, action_id, context, false, yielding_actions, "Monster '%s' hook '%s'" % [monster.id, key]):
				return false
	return true


func _validate_hook_binding(scenario: ScenarioDefinition, action_id: String, required_context: StringName, allows_yield: bool, yielding_actions: Dictionary, label: String) -> bool:
	var action := scenario.action_by_id(action_id)
	if action == null:
		return _reject("%s references missing Scenario Action '%s'." % [label, action_id])
	if not action.allows_context(required_context):
		return _reject("%s references action '%s' which does not allow context '%s'." % [label, action_id, String(required_context)])
	if not allows_yield and yielding_actions.get(action_id, false) == true:
		return _reject("%s is a synchronous hook and cannot call yielding action '%s'." % [label, action_id])
	return true


func _compute_yielding_actions(scenario: ScenarioDefinition) -> Dictionary:
	var direct_yield: Dictionary = {}
	var calls: Dictionary = {}
	for action_id: String in scenario.action_ids():
		var action := scenario.action_by_id(action_id)
		if action == null:
			continue
		var yields_directly := false
		for capability: String in action.required_capabilities():
			if YIELDING_CAPABILITIES.has(capability):
				yields_directly = true
				break
		var callees: Array[String] = []
		for index: int in action.program.instruction_count():
			var instruction := action.program.instruction_at(index)
			if instruction.kind == SafeInstructionDefinition.Kind.OPERATION and YIELDING_CAPABILITIES.has(instruction.capability):
				yields_directly = true
			elif instruction.kind == SafeInstructionDefinition.Kind.CALL_ACTION and not callees.has(instruction.action_id):
				callees.append(instruction.action_id)
		direct_yield[action.id] = yields_directly
		calls[action.id] = callees
	var changed := true
	while changed:
		changed = false
		for action_id: Variant in calls.keys():
			if direct_yield.get(action_id, false) == true:
				continue
			var callees: Array[String] = calls[action_id]
			for callee_id: String in callees:
				if direct_yield.get(callee_id, false) == true:
					direct_yield[action_id] = true
					changed = true
					break
	return direct_yield
