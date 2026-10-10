class_name TokenBucket
extends RefCounted

## A rate limit: [member rate] tokens per second refill a bucket of [member burst]; each message takes one.

var rate := 1.0
var burst := 1.0
var tokens := 1.0
var _last_ms := -1


func _init(p_rate: float = 1.0, p_burst: float = 1.0) -> void:
	rate = p_rate
	burst = p_burst
	tokens = p_burst


## Takes one token when there is one; [param now_ms] -1 = the current time.
func take(now_ms: int = -1) -> bool:
	_refill(now_ms)
	if tokens >= 1.0:
		tokens -= 1.0
		return true
	return false


func available(now_ms: int = -1) -> float:
	_refill(now_ms)
	return tokens


func _refill(now_ms: int) -> void:
	var now := now_ms if now_ms >= 0 else Time.get_ticks_msec()
	if _last_ms >= 0 and now > _last_ms:
		tokens = minf(burst, tokens + (now - _last_ms) * rate / 1000.0)
	_last_ms = now
