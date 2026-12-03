## Runs the Stage C domain hook checks once the session graph has compiled from its root.
##
## Godot 4.7 keeps GDScript resources alive at exit when this project's cyclic script graph is
## first compiled from a domain leaf, such as an InteractionResponse inner class or
## ScenarioCombatContinuations, instead of from GameSession as the application and
## tests/test_runner.gd do. No object outlives the checks, but the retained scripts fail the
## teardown gate in tools/verify.ps1. The checks therefore live in their own script, which is
## loaded only after GameSession.

extends SceneTree

const SESSION_SCRIPT_PATH: String = "res://src/playthrough/session/game_session.gd"
const CHECKS_SCRIPT_PATH: String = "res://tools/stage_c_domain_hooks_checks.gd"


func _run_checks() -> int:
	if load(SESSION_SCRIPT_PATH) == null:
		printerr("STAGE_C_DOMAIN_HOOKS_PROBE_FAILED cannot load %s" % SESSION_SCRIPT_PATH)
		return 1
	var checks_script := load(CHECKS_SCRIPT_PATH) as GDScript
	if checks_script == null:
		printerr("STAGE_C_DOMAIN_HOOKS_PROBE_FAILED cannot load %s" % CHECKS_SCRIPT_PATH)
		return 1
	var checks: Object = checks_script.new()
	var exit_code: Variant = checks.call(&"run_all")
	return exit_code if exit_code is int else 1


func _quit_cleanly(exit_code: int) -> void:
	quit(exit_code)


func _initialize() -> void:
	var exit_code := _run_checks()
	call_deferred("_quit_cleanly", exit_code)
