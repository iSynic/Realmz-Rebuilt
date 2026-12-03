## Implements deterministic Realmz rules without presentation dependencies.

class_name RealmzRules
extends RefCounted

var arithmetic: RealmzArithmetic
var characters: CharacterRules
var conditions: ConditionRules
var inventory: InventoryRules
var equipment: EquipmentRules
var economy: EconomyRules
var temple: TempleRules
var combat: CombatRules
var magic: MagicRules
var monsters: MonsterRules
var clock: ClockRules
var battlefield: BattlefieldRules
var spell_areas: SpellAreaRules
var hooks: RuleHookPort
var status_effects: StatusEffectRules
var combat_flow: CombatFlow
var companions: CompanionRules


func _init(native_values: bool = false) -> void:
	arithmetic = RealmzArithmetic.new()
	characters = CharacterRules.new(native_values)
	conditions = ConditionRules.new()
	inventory = InventoryRules.new()
	equipment = EquipmentRules.new(inventory, characters)
	economy = EconomyRules.new()
	temple = TempleRules.new(equipment)
	combat = CombatRules.new(conditions, characters)
	monsters = MonsterRules.new()
	magic = MagicRules.new(characters, arithmetic, monsters, equipment)
	hooks = RuleHookPort.new()
	status_effects = StatusEffectRules.new(hooks)
	clock = ClockRules.new(conditions, characters, inventory, status_effects)
	battlefield = BattlefieldRules.new()
	spell_areas = SpellAreaRules.new()
	combat_flow = CombatFlow.new(self)
	companions = CompanionRules.new(monsters, battlefield, combat_flow.summoning.companions)


func bind_hook_port(port: RuleHookPort) -> void:
	hooks = port if port != null else RuleHookPort.new()
	status_effects.set_hook_port(hooks)
	combat_flow.set_hook_port(hooks)
