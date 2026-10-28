extends "res://tests/lib/assertions.gd"

## The download-site account (SiteAccount) against the local mock: signing in, the day's usage, and AI portraits through
## the site without an own key (a Bearer token on /api/gemini, the site's limit message as it is); an own key still wins
## and animated maps never go through the site.

const Mock := preload("res://tests/media/gemini_mock.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	OS.set_environment(ConfigManager.ASSETS_READONLY_ENV, "1")
	var mock: RefCounted = Mock.new()
	if not check(await mock.call("start", self, sandbox_abs("site_mock")), "the local Gemini mock started (python3)"):
		finish()
		return
	var site := str(mock.get("base")).trim_suffix("/v1beta")
	OS.set_environment(SiteAccount.ENV_URL, site)
	OS.unset_environment(GeminiHttp.ENV_KEY)
	OS.unset_environment(SiteAccount.ENV_TOKEN)

	section("signing in")
	check(not SiteAccount.signed_in() and not GeminiHttp.can_make_images(), "no key, not signed in: no AI portraits")
	var bad: Dictionary = await SiteAccount.sign_in(root, "gjp", "wrong")
	check(not bad.ok and str(bad.error) == "Wrong user or password.", "a wrong password: the site's message")
	OS.set_environment(SiteAccount.ENV_TOKEN, "5e_mocktoken")
	check(SiteAccount.signed_in() and GeminiHttp.can_make_images() and GeminiImageClient.via_site(),
		"signed in: portraits go through the site")
	var me: Dictionary = await SiteAccount.me(root)
	check(me.ok and int(me.used.portrait) == 3 and int(me.limits.portrait) == 10, "today's usage: 3 of 10")

	section("a portrait through the site")
	var img := GeminiImageClient.new()
	root.add_child(img)
	var png_path := sandbox_abs("answer.png")
	var im := Image.create(32, 32, false, Image.FORMAT_RGB8)
	im.fill(Color.DARK_GREEN)
	im.save_png(png_path)
	var png := FileAccess.get_file_as_bytes(png_path)
	await _scenario(site, {"mode": "png", "image": png_path})
	var gen: Dictionary = await img.generate("gemini-3.1-flash-image", "an elf", [{"mime": "image/png", "data": png}], "1K")
	var reqs: Array = (await _get_json(site + "/__mock/image_requests")).get("requests", [])
	check(gen.ok and not reqs.is_empty() and bool((reqs.back() as Dictionary).get("via_site", false)),
		"the image came back through /api/gemini with the token (%s)" % gen.get("error", ""))
	await _scenario(site, {"mode": "site_limit"})
	gen = await img.generate("gemini-3.1-flash-image", "an elf", [{"mime": "image/png", "data": png}], "1K")
	check(not gen.ok and str(gen.error).begins_with("You have made today's 10 AI portraits"), "the daily limit: the site's words (%s)" % gen.error)

	section("an own key wins; animated maps need one")
	OS.set_environment(GeminiHttp.ENV_KEY, str(mock.get("key")))
	check(not GeminiImageClient.via_site(), "an own key: straight to Google")
	OS.unset_environment(GeminiHttp.ENV_KEY)
	check(not VeoClient.has_api_key(), "signed in without a key: no Veo")
	img.queue_free()
	OS.unset_environment(SiteAccount.ENV_TOKEN)
	OS.unset_environment(SiteAccount.ENV_URL)
	mock.call("stop")
	Mock.offline()
	finish()


func _scenario(site: String, cfg: Dictionary) -> void:
	var h := HTTPRequest.new()
	root.add_child(h)
	h.request(site + "/__mock/image_scenario", PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST,
		JSON.stringify(cfg))
	await h.request_completed
	h.queue_free()


func _get_json(url: String) -> Dictionary:
	var h := HTTPRequest.new()
	root.add_child(h)
	h.request(url)
	var res: Array = await h.request_completed
	h.queue_free()
	var parsed: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	return parsed if parsed is Dictionary else {}
