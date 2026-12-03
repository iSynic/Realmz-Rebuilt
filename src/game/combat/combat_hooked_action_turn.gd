## Charges the active character's turn for a spell or item whose Safe hook replaced the Classic effect.

class_name CombatHookedActionTurn
extends RefCounted


## Spends the same turn budget as a Classic cast, then advances the battle exactly as a committed action does.
static func finish(state: GameState, content: RealmzContent, flow: CombatFlow, rng: RealmzRng, actor: CharacterState, is_spell: bool, events: Array[DomainEvent]) -> CombatFlowResult:
	var combat := state.combat
	flow.actions.prepare_character_turn(combat, actor, content.status_effects)
	combat.turns.invalidate_undo()
	if is_spell:
		combat.turns.active_turn.spell_cast_count += 1
		actor.lifetime_record.record_spell_cast()
	combat.classic_blank_rounds = 0
	actor.attacks_remaining = RealmzArithmetic.new().signed_16(actor.attacks_remaining - 2)
	actor.movement = maxi(0, actor.movement - 12)
	var combat_events: Array[DomainEvent] = []
	combat_events.assign(events)
	if not flow.actions.character_can_continue(actor):
		flow.rounds.advance_turn(state, content, rng, combat_events)
	if flow.rounds.finish_if_resolved(state, content, combat_events):
		return CombatFlowResult.from_combat(combat, combat_events, true)
	return flow.automation.process_monster_turns(state, content, rng, combat_events)
