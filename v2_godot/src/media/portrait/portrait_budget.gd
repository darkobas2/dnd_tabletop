class_name PortraitBudget
extends RefCounted
## The per-session spending cap on AI tokens (decision D8): what this run of the app spent and the cap (setting
## "portrait_budget_usd", $2 by default). A call is refused when its price would go over the cap.

const DEFAULT_CAP_USD := 2.0
const SETTING := "portrait_budget_usd"
const MAX_CAP_USD := 50.0

static var spent_usd := 0.0
static var cap_usd := DEFAULT_CAP_USD
## Paid calls made this session.
static var calls := 0


static func set_cap(usd: float) -> void:
	cap_usd = clampf(usd, 0.0, MAX_CAP_USD)


static func remaining() -> float:
	return maxf(0.0, cap_usd - spent_usd)


static func allows(cost_usd: float) -> bool:
	return cost_usd >= 0.0 and spent_usd + cost_usd <= cap_usd + 0.0001


static func add(cost_usd: float) -> void:
	if cost_usd > 0.0:
		spent_usd += cost_usd
	calls += 1


static func text() -> String:
	return "Spent this session: $%.2f of $%.2f" % [spent_usd, cap_usd]


## Why a call costing [param cost_usd] is refused ("" = allowed).
static func problem(cost_usd: float) -> String:
	if allows(cost_usd):
		return ""
	return "This would go over the session's AI budget (%s, %s left). Raise the cap to continue." % [text(),
		PortraitCatalog.format_usd(remaining())]


static func reset() -> void:
	spent_usd = 0.0
	calls = 0
	cap_usd = DEFAULT_CAP_USD
