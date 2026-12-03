## Carries one active synchronous-hook dispatch scope through pure combat and magic rules.

class_name RuleHookContext
extends RefCounted

var state: GameState
var content: RealmzContent
var hooks: RuleHookPort
var events: Array[DomainEvent]


func _init(game_state: GameState, content_library: RealmzContent, hook_port: RuleHookPort, committed_events: Array[DomainEvent]) -> void:
	state = game_state
	content = content_library
	hooks = hook_port
	events = committed_events


static func active(game_state: GameState, content_library: RealmzContent, hook_port: RuleHookPort, committed_events: Array[DomainEvent]) -> RuleHookContext:
	if hook_port == null or not hook_port.is_active() or game_state == null or content_library == null:
		return null
	return RuleHookContext.new(game_state, content_library, hook_port, committed_events)
