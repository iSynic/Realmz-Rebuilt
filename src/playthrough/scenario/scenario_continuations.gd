## Creates scenario application-hook and interactive Phase 3 hook session continuations.

class_name ScenarioContinuations
extends RefCounted


static func application_hook(body: ScenarioApplicationContinuationBody) -> SessionContinuation:
	return SessionContinuation.new(&"application-hook", body)


static func safe_hook(body: SafeHookContinuationBody) -> SessionContinuation:
	return SessionContinuation.new(&"safe-hook-resume", body)
