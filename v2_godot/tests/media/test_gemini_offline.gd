extends "res://tests/lib/assertions.gd"

## A test run never reaches Google: while DND_ASSETS_READONLY is set the Gemini and Veo clients refuse every address but
## a local one before anything is sent, and the Gemini mock points both APIs at itself and leaves a closed local address
## behind.

const Mock := preload("res://tests/media/gemini_mock.gd")
## TEST-NET-1 (RFC 5737): never routed, so even a request that slipped through would reach nobody.
const UNROUTED := "https://192.0.2.1/v1beta"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	OS.set_environment(ConfigManager.ASSETS_READONLY_ENV, "1")
	OS.set_environment(GeminiHttp.ENV_KEY, "TEST-KEY-offline-check")
	section("addresses a test run may call")
	check(GeminiHttp.refusal(GeminiHttp.DEFAULT_BASE_URL + "/models").contains("generativelanguage.googleapis.com")
		and GeminiHttp.refusal(UNROUTED) != "" and GeminiHttp.refusal("http://example.com/v1beta") != "",
		"Google's API and any other host are refused")
	check(GeminiHttp.refusal(Mock.DEAD_URL) == "" and GeminiHttp.refusal("http://localhost:8123/v1beta/models") == "",
		"a local mock is allowed")

	section("the clients refuse before anything is sent")
	var veo := VeoClient.new()
	root.add_child(veo)
	veo.base_url = UNROUTED
	veo.request_timeout_s = 3.0
	var t0 := Time.get_ticks_msec()
	var lm: Dictionary = await veo.list_models()
	check(not lm["ok"] and lm.get("refused", false) and str(lm["error"]).contains("192.0.2.1") and Time.get_ticks_msec() - t0 < 1000,
		"Veo's model list: refused at once (%s)" % lm["error"])
	var sub: Dictionary = await veo.submit("veo-3.1-lite-generate-preview", "rain", PackedByteArray([0xff, 0xd8, 0xff]), "image/jpeg", {})
	check(not sub["ok"] and sub.get("refused", false) and not sub.get("maybe_sent", true), "a video request: refused, nothing sent")
	veo.download_timeout_s = 3.0
	var dl: Dictionary = await veo.download(UNROUTED + "/files/x:download", sandbox_abs("offline/x.mp4"))
	check(not dl["ok"] and str(dl["error"]).contains("Refused") and not FileAccess.file_exists(sandbox_abs("offline/x.mp4.part")),
		"a video download: refused (%s)" % dl["error"])
	var img := GeminiImageClient.new()
	root.add_child(img)
	img.base_url = UNROUTED
	img.images_required = false
	var gen: Dictionary = await img.generate("gemini-3.1-flash-image", "a battle map", [], "1K")
	check(not gen["ok"] and gen.get("refused", false) and gen.get("billed") == "no", "an image: refused, nothing billed")
	veo.queue_free()
	img.queue_free()

	section("the Gemini mock points both APIs at itself")
	var mock: RefCounted = Mock.new()
	if check(await mock.call("start", self, sandbox_abs("offline_mock")), "the local Gemini mock started (python3)"):
		var at := str(mock.get("base"))
		check(GeminiHttp.base_url_from_env(GeminiImageClient.ENV_BASE_URL) == at and VeoClient.default_base_url() == at,
			"images and videos go to the mock (%s)" % at)
		mock.call("stop")
		check(GeminiHttp.base_url_from_env(GeminiImageClient.ENV_BASE_URL) == Mock.DEAD_URL
			and VeoClient.default_base_url() == Mock.DEAD_URL, "stopped: both on a closed local port")
	Mock.offline()
	check(not GeminiHttp.has_api_key() and VeoClient.default_base_url() == Mock.DEAD_URL
		and GeminiHttp.base_url_from_env(GeminiImageClient.ENV_BASE_URL) == Mock.DEAD_URL, "offline(): no key, closed local addresses")
	reset_sandbox()
	finish()
