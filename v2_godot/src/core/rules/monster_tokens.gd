class_name MonsterTokens
extends RefCounted

## Picks a token image for a monster by name from the DM's token folders ("Adult Red Dragon" -> Dragon_Red.png).

const FOLDERS: PackedStringArray = ["monster_tokens", "summon_tokens"]
const IMAGE_EXTENSIONS: PackedStringArray = ["png", "webp", "jpg", "jpeg"]
const STOP_WORDS: PackedStringArray = ["of", "the", "and", "a"]
## Words that name a creature's role rather than what it is ("Goblin Boss" is a goblin).
const ROLE_WORDS: PackedStringArray = ["boss", "captain", "warrior", "minion", "infantry", "acolyte", "fanatic", "familiar",
	"spawn", "lord", "chief", "mob", "scout", "archer", "shaman", "leader", "elite"]
## Words that make a token a bigger or older kind of the monster ("Giant Rat" for "Rat"), not another creature.
const MODIFIER_WORDS: PackedStringArray = ["giant", "dire", "young", "adult", "ancient", "elder", "greater", "lesser",
	"wyrmling"]

static var _word_re: RegEx = null


## The best of [param files] (names or paths, in order of preference) for [param monster_name]; "" when none fits or
## only a shared main word fits several ("Stone Giant" with three other giants).
static func suggest(monster_name: String, files: PackedStringArray) -> String:
	var m := words(monster_name)
	var best := ""
	var best_score := 0
	var tied := false
	for f in files:
		var s := score(m, words(f.get_file().get_basename()))
		if s > best_score:
			best = f
			best_score = s
			tied = false
		elif s == best_score and s > 0 and f.get_file().to_lower() != best.get_file().to_lower():
			tied = true
	# A shared word alone that fits two tokens tells nothing.
	return "" if best_score < 40 and tied else best


## How well a token's words fit a monster's: the token names part of the monster (more words better), then the token is
## the monster with an adjective or role ("Dire Wolf" for "Wolf"), then only their main word is the same; 0 for no fit.
static func score(monster: PackedStringArray, token: PackedStringArray) -> int:
	if monster.is_empty() or token.is_empty():
		return 0
	var shared := 0
	for w in token:
		if w in monster:
			shared += 1
	if shared == 0:
		return 0
	var head := _head(monster)
	if shared == token.size():
		# "Ogre" fits "Ogre Zombie", but "Fire Giant" is no "Giant Fire Beetle".
		if token.size() > 1 and not head in token:
			return 0
		return 100 + 10 * token.size() + (5 if _head(token) == head else 0)
	if _head(token) != head:
		return 0
	var all_monster := true
	for w in monster:
		all_monster = all_monster and w in token
	if not all_monster:
		return 25 - (token.size() - shared)
	for w in token:
		if not w in monster and not w in MODIFIER_WORDS and not w in ROLE_WORDS:
			return 0
	return 50 - (token.size() - shared)


## Lower-case singular words without "of" / "the" and digits: "Swarm of Rats" -> [swarm, rat], "Goblin_Mob1" ->
## [goblin, mob].
static func words(text: String) -> PackedStringArray:
	if _word_re == null:
		_word_re = RegEx.create_from_string("[a-z]+")
	var out := PackedStringArray()
	for m in _word_re.search_all(text.to_lower().replace("'", "").replace("\u2019", "")):
		var w := m.get_string()
		if w in STOP_WORDS:
			continue
		if w.ends_with("ies") and w.length() > 4:
			w = w.left(-3) + "y"
		elif w.ends_with("ves") and w.length() > 4:
			w = w.left(-3) + "f"
		elif w.ends_with("s") and not w.ends_with("ss") and w.length() > 3:
			w = w.left(-1)
		out.append(w)
	return out


## Every token image of BASE/monster_tokens, then BASE/summon_tokens (absolute paths, natural order).
static func files_in(base_dir: String = "") -> PackedStringArray:
	var base := ConfigManager.get_base_dir() if base_dir == "" else base_dir
	var out := PackedStringArray()
	for folder in FOLDERS:
		var dir := base.path_join(folder)
		if not DirAccess.dir_exists_absolute(dir):
			continue
		var files := Array(DirAccess.get_files_at(dir)).filter(func(f: String) -> bool:
			return not f.begins_with(".") and f.get_extension().to_lower() in IMAGE_EXTENSIONS)
		files.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
		for f: String in files:
			out.append(dir.path_join(f))
	return out


## The absolute path of the best token for [param monster_name] in the DM's folders; "" when none fits.
static func find(monster_name: String, base_dir: String = "") -> String:
	return suggest(monster_name, files_in(base_dir))


## The main word: the last one that is no role or age ("Red Dragon Wyrmling" -> dragon).
static func _head(w: PackedStringArray) -> String:
	for i in range(w.size() - 1, -1, -1):
		if not w[i] in ROLE_WORDS and not w[i] in MODIFIER_WORDS:
			return w[i]
	return w[w.size() - 1]
