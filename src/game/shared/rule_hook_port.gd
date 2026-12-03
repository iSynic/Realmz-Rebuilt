## Defines the pure port invoked by game rules to dispatch synchronous Phase 3 hooks.

class_name RuleHookPort
extends RefCounted


func is_active() -> bool:
	return false


func on_battle_start(_state: GameState, _content: RealmzContent, _rng: RealmzRng, _events: Array[DomainEvent]) -> void:
	pass


func on_battle_end(_state: GameState, _content: RealmzContent, _outcome: StringName, _rng: RealmzRng, _events: Array[DomainEvent]) -> void:
	pass


func on_turn_start(_state: GameState, _content: RealmzContent, _actor_kind: StringName, _actor_id: String, _round_number: int, _rng: RealmzRng, _events: Array[DomainEvent]) -> Dictionary:
	return {"skipTurn": false}


func on_turn_end(_state: GameState, _content: RealmzContent, _actor_kind: StringName, _actor_id: String, _round_number: int, _rng: RealmzRng, _events: Array[DomainEvent]) -> void:
	pass


func on_before_attack(_state: GameState, _content: RealmzContent, _attacker_handle: String, _target_handle: String, _weapon_id: String, _is_missile: bool, _to_hit_bonus: int, _rng: RealmzRng, _events: Array[DomainEvent]) -> Dictionary:
	return {"toHitDelta": 0, "cancel": false}


func on_before_damage(_state: GameState, _content: RealmzContent, _source_handle: String, _target_handle: String, amount: int, _damage_type: StringName, _is_spell: bool, _rng: RealmzRng, _events: Array[DomainEvent]) -> int:
	return amount


func on_after_damage(_state: GameState, _content: RealmzContent, _source_handle: String, _target_handle: String, _amount_applied: int, _damage_type: StringName, _downed: bool, _rng: RealmzRng, _events: Array[DomainEvent]) -> void:
	pass


func on_spell_validate(_state: GameState, _content: RealmzContent, _caster_handle: String, _spell: SpellDefinition, _targets: Array[String], _power_level: int, _in_combat: bool, _rng: RealmzRng, _events: Array[DomainEvent]) -> Dictionary:
	return {"allow": true, "reason": ""}


## Runs a spell onCast or item onUse hook to completion without yielding, for callers that cannot
## suspend the scenario VM. `ok` is false when the hook is unavailable, failed, or needed a player answer.
func run_action_hook(_state: GameState, _content: RealmzContent, _action_id: String, _calling_context: StringName, _hook_name: String, _fields: Dictionary, _events: Array[DomainEvent]) -> Dictionary:
	return {"ok": false, "outcome": {}}


## Runs the same hook while replaying `answers` to the questions its script asks, in order. When
## the script asks one more, `question` holds that request under `question_request_id` and `ok` is
## false. `rejection` holds the refusal when the newest answer does not fit its question. The caller
## owns restoring game and script state after any run that is not `ok`.
func run_interactive_action_hook(_state: GameState, _content: RealmzContent, _action_id: String, _calling_context: StringName, _hook_name: String, _fields: Dictionary, _answers: Array[InteractionResponse], _question_request_id: String, _events: Array[DomainEvent]) -> Dictionary:
	return {"ok": false, "outcome": {}, "question": null, "rejection": null}


## Scenario script variables as they stand, for a caller that may need to undo a hook.
func script_state_checkpoint() -> Dictionary:
	return {}


func restore_script_state(_checkpoint: Dictionary) -> bool:
	return true


func on_equip_change(_state: GameState, _content: RealmzContent, _hook_key: String, _actor_handle: String, _item: ItemDefinition, _slot: StringName, _rng: RealmzRng, _events: Array[DomainEvent]) -> Dictionary:
	return {"cancel": false, "reason": ""}


func choose_ai_action(_state: GameState, _content: RealmzContent, _monster: MonsterState, _definition: MonsterDefinition, _round_number: int, _visible_enemies: Array[String], _visible_allies: Array[String], _hp_pct: int, _rng: RealmzRng, _events: Array[DomainEvent]) -> Dictionary:
	return {"kind": "fallback"}


func on_effect_lifecycle(_state: GameState, _content: RealmzContent, _hook_key: String, _actor_handle: String, _effect: ActiveStatusEffect, _definition: StatusEffectDefinition, _rng: RealmzRng, _events: Array[DomainEvent]) -> void:
	pass
