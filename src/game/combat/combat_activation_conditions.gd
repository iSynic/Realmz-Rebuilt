## Applies Castle getup.c start-of-activation conditions and runs forced party activations.

class_name CombatActivationConditions
extends RefCounted

const CONTINUE := &"continue"
const BREAK := &"break"
const RETURN := &"return"
const ANIMATED_ACTION := &"advance"
const FLEEING_ACTION := &"retreat"
## Castle canflee asks Embrace Cowardice or Stay and Fight; the activation waits for the player's answer.
const FLEE_QUESTION_ACTION := &"flee_question"
## After Stay and Fight the player controls the rest of the activation, even for a charmed character.
const STAY_ACTION := &"stay"
const REACTION_WAITING := 1
const REACTION_DEATH_MACRO := 2
const REACTION_MOVER_DEFEATED := 3
## Bounds repeated zero jukes, which Castle leaves to chance; each choice otherwise spends movement or attacks.
const ANIMATED_CHOICE_LIMIT := 10_000
const CONFUSION_UNCHANGED := &"unchanged"
const CONFUSION_TURNED := &"turned"
const CONFUSION_RECOVERED := &"recovered"
const CONFUSION_FLEEING := &"fleeing"
const CONFUSION_HELPLESS := &"helpless"

var failure_result: CombatFlowResult
var _context: CombatContext
var _animated: CombatCharmedCharacterAutomation


func _init(context: CombatContext, monster_actions: CombatMonsterActions) -> void:
	_context = context
	_animated = CombatCharmedCharacterAutomation.new(context, monster_actions)


## True while charm, berserk, confusion or fear owns the active party actor's activation.
static func automates(combat: CombatState, character: CharacterState, definitions: Dictionary = {}) -> bool:
	if combat == null or character == null or combat.turns.active_actor_id() != character.id:
		return false
	if ActorEffectiveState.has_character_trait(character, &"berserk", definitions):
		return true
	var turn := combat.turns.active_turn
	if turn != null and turn.action in [FLEE_QUESTION_ACTION, STAY_ACTION]:
		return false
	return character.traitor or ActorEffectiveState.has_character_trait(character, &"charmed", definitions) or turn != null and turn.action in [ANIMATED_ACTION, FLEEING_ACTION]


## True while the active character waits for its Embrace Cowardice or Stay and Fight answer.
static func awaits_flee_question(combat: CombatState, actor_id: String) -> bool:
	var turn := combat.turns.active_turn if combat != null else null
	return turn != null and combat.turns.active_actor_id() == actor_id and turn.action == FLEE_QUESTION_ACTION


## True when the player may command the active character: a loyal one outside the flee question, or a charmed
## one that chose Stay and Fight (Castle clears its animation for the rest of the activation).
static func accepts_commands(combat: CombatState, character: CharacterState, definitions: Dictionary = {}) -> bool:
	if combat == null or character == null or awaits_flee_question(combat, character.id):
		return false
	if ActorEffectiveState.has_character_trait(character, &"berserk", definitions):
		return false
	var turn := combat.turns.active_turn
	var charmed := character.traitor or ActorEffectiveState.has_character_trait(character, &"charmed", definitions)
	return not charmed or turn != null and combat.turns.active_actor_id() == character.id and turn.action == STAY_ACTION


## Runs the active character's forced activation, or prepares it for manual control.
func process_character(state: GameState, content: RealmzContent, character: CharacterState, rng: RealmzRng, events: Array[DomainEvent]) -> StringName:
	failure_result = null
	var combat := state.combat
	var defs: Dictionary = content.status_effects if content != null else {}
	if combat.turns.active_turn == null:
		if not _begin_character(state, content, character, rng, events):
			return _finish_activation(state, content, rng, events)
		# A confused last loyal character defects before acting, as Castle's partyloss check runs first.
		if character.traitor and _context.rounds().finish_if_resolved(state, content, events):
			return BREAK
	var berserk := ActorEffectiveState.has_character_trait(character, &"berserk", defs)
	var charmed := character.traitor or ActorEffectiveState.has_character_trait(character, &"charmed", defs)
	var action := combat.turns.active_turn.action
	if not berserk and action in [FLEE_QUESTION_ACTION, STAY_ACTION]:
		return BREAK
	if berserk or charmed or action in [ANIMATED_ACTION, FLEEING_ACTION]:
		return _run_animated(state, content, character, rng, events, action == FLEEING_ACTION and not berserk, berserk)
	return BREAK


## Castle getup.c:284-299 confusion; true when the monster loses this activation.
func confused_monster_loses_turn(state: GameState, monster: MonsterState, rng: RealmzRng, events: Array[DomainEvent], definitions: Dictionary = {}) -> bool:
	if not ActorEffectiveState.has_monster_condition(monster, ConditionRules.CONFUSED, definitions):
		return false
	var outcome := _roll_confusion(monster.id, monster.traitor, monster.conditions, true, rng, events)
	if outcome == CONFUSION_TURNED:
		monster.classic_traitor = 1
	elif outcome == CONFUSION_RECOVERED:
		monster.classic_traitor = 0
	state.combat.reconcile_classic_counters(state.party)
	return outcome == CONFUSION_HELPLESS


func _begin_character(state: GameState, content: RealmzContent, character: CharacterState, rng: RealmzRng, events: Array[DomainEvent]) -> bool:
	var defs: Dictionary = content.status_effects if content != null else {}
	if _context.hooks != null and _context.hooks.is_active():
		var hook_turn := _context.hooks.on_turn_start(state, content, &"character", character.id, state.combat.turns.round_number, rng, events)
		if character.current_health <= 0:
			_context.actions().mark_character_bleeding(state, character, true)
			CombatOccupancyRules.remove_defeated_position(state.combat, character.id, true)
			return false
		if hook_turn.get("skipTurn", false) == true:
			events.append(DomainEvent.new(&"combat_turn_passed", {"actorId": character.id, "action": "hook-skipped"}))
			return false
	# Castle getup.c:209-210 skips a helpless character before charm, fear, confusion or setup.
	if ActorEffectiveState.has_character_condition(character, ConditionRules.HELPLESS, defs):
		events.append(DomainEvent.new(&"combat_turn_passed", {"actorId": character.id, "action": "incapacitated"}))
		return false
	# getup.c:211-231 animates charmed and already-frightened characters before confusion.
	var berserk := ActorEffectiveState.has_character_trait(character, &"berserk", defs)
	var charmed := character.traitor or ActorEffectiveState.has_character_trait(character, &"charmed", defs)
	var animated := charmed or berserk or ActorEffectiveState.has_character_condition(character, ConditionRules.RUNS_AWAY, defs)
	if (charmed or ActorEffectiveState.character_condition_value(character, ConditionRules.ANIMATED, defs) > -1) and ActorEffectiveState.has_character_condition(character, ConditionRules.CONFUSED, defs):
		var outcome := _roll_confusion(character.id, character.traitor, character.conditions, false, rng, events)
		if outcome == CONFUSION_HELPLESS:
			events.append(DomainEvent.new(&"combat_turn_passed", {"actorId": character.id, "action": "incapacitated"}))
			return false
		if outcome == CONFUSION_TURNED:
			character.classic_traitor = 1
			animated = true
		elif outcome == CONFUSION_RECOVERED:
			# Castle leaves this activation animated, so the restored character acts automatically.
			character.classic_traitor = 0
		state.combat.reconcile_classic_counters(state.party)
	_context.actions().prepare_character_turn(state.combat, character, defs)
	if animated:
		# Fear newly rolled here waits for the next activation unless charm already animated it.
		state.combat.turns.active_turn.action = ANIMATED_ACTION if berserk else (FLEEING_ACTION if ActorEffectiveState.has_character_condition(character, ConditionRules.RUNS_AWAY, defs) else ANIMATED_ACTION)
	return true


func _roll_confusion(actor_id: String, hostile: bool, conditions: ConditionSet, monster: bool, rng: RealmzRng, events: Array[DomainEvent]) -> StringName:
	var roll := rng.draw(100, &"combat.confusion.roll")
	var outcome := CONFUSION_UNCHANGED
	if roll > 60:
		outcome = CONFUSION_FLEEING
		conditions.add(ConditionRules.RUNS_AWAY, 1)
	elif roll >= 40:
		outcome = CONFUSION_HELPLESS
		conditions.add(ConditionRules.HELPLESS, 1)
	elif rng.draw(2, &"combat.confusion.turn") == 1 and not hostile:
		outcome = CONFUSION_TURNED
	# The second draw happens whenever the first test fails; Castle compares 2 for characters, 1 for monsters.
	elif rng.draw(2, &"combat.confusion.recover") == (1 if monster else 2) and hostile:
		outcome = CONFUSION_RECOVERED
	events.append(DomainEvent.new(&"combat_confusion_resolved", {"actorId": actor_id, "outcome": String(outcome), "roll": roll}))
	return outcome


## Castle combat.c:962-967 calls combatchoice, then ends the activation once fewer than two half-attacks remain.
## Fear runs the same choice with its step reversed (combatinfo-combatchoice.c:1569-1573).
func _run_animated(state: GameState, content: RealmzContent, character: CharacterState, rng: RealmzRng, events: Array[DomainEvent], fleeing: bool, berserk: bool = false) -> StringName:
	var attacked := false
	for _choice: int in ANIMATED_CHOICE_LIMIT:
		if not fleeing and not berserk and not character.traitor and not ActorEffectiveState.has_character_trait(character, &"charmed", content.status_effects):
			var duty := _animated.process_loyal_duties(state, content, character, rng, events)
			if _animated.failure_result != null:
				failure_result = _animated.failure_result
				return RETURN
			if duty == CombatCharmedCharacterAutomation.DUTY_TURNED:
				if not state.combat.death_macros.pending_id().is_empty():
					return RETURN
				if state.combat.turns.active_actor_id() != character.id:
					return BREAK if _context.rounds().finish_if_resolved(state, content, events) else CONTINUE
				attacked = true
				continue
			if duty == CombatCharmedCharacterAutomation.DUTY_BANDAGED:
				break
		var shot := CombatCharmedCharacterAutomation.NO_TARGET if berserk else _animated.process_charmed_missile(state, content, character, rng, events)
		if _animated.failure_result != null:
			failure_result = _animated.failure_result
			return RETURN
		if shot == CombatCharmedCharacterAutomation.MACRO_SEQUENCE:
			return RETURN
		if shot == CombatCharmedCharacterAutomation.DEATH_MACRO:
			_context.rounds().advance_turn(state, content, rng, events)
			return RETURN
		if shot == CombatCharmedCharacterAutomation.ATTACKED:
			attacked = true
		else:
			var approach := _animated.advance_charmed_character(state, content, character, rng, events, fleeing)
			if _animated.failure_result != null:
				failure_result = _animated.failure_result
				return RETURN
			if approach in [REACTION_WAITING, REACTION_DEATH_MACRO]:
				return RETURN
			if approach == CombatCharmedCharacterAutomation.APPROACH_FLEE_QUESTION:
				return BREAK
			if approach == CombatCharmedCharacterAutomation.APPROACH_FLED:
				return BREAK if state.combat.completed or _context.rounds().finish_if_resolved(state, content, events) else CONTINUE
			if approach in [REACTION_MOVER_DEFEATED, CombatCharmedCharacterAutomation.APPROACH_GUARDED]:
				break
			if approach == CombatCharmedCharacterAutomation.APPROACH_NO_TARGET:
				if not attacked:
					events.append(DomainEvent.new(&"combat_monster_action_unavailable", {"actorId": character.id, "action": "retreat" if fleeing else "advance", "reason": "no-legal-contact"}))
				break
			if approach == CombatCharmedCharacterAutomation.APPROACH_CONTACT:
				var attack := _animated.process_charmed_character_turn(state, content, character, _animated.contact_target_id, rng, events)
				if _animated.failure_result != null:
					failure_result = _animated.failure_result
					return RETURN
				if attack == CombatCharmedCharacterAutomation.DEATH_MACRO:
					_context.rounds().advance_turn(state, content, rng, events)
					return RETURN
				if attack == CombatCharmedCharacterAutomation.NO_TARGET:
					break
				attacked = true
		if not CombatFlowActions.character_can_continue(character):
			break
	return _finish_activation(state, content, rng, events)


func _finish_activation(state: GameState, content: RealmzContent, rng: RealmzRng, events: Array[DomainEvent]) -> StringName:
	return BREAK if _context.rounds().advance_turn_and_check_resolved(state, content, rng, events) else CONTINUE
