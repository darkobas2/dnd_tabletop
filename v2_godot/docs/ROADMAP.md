# V2 roadmap: player characters, AI portraits, leveling, official campaigns, per-player views

Proposal for the DM, 2026-10-02.
- Built from research on per-player views, photo to portrait, rules and leveling, and official campaigns, plus a read-only check of the V1 and V2 code.
- Effort is in developer-days (d). Treat every number as ±40%.
- Nothing here is legal advice.

## 1. Summary

**The backbone.** One table-wide character store comes first. Three of the four features key on its character id: portraits, leveling and phone views. Before it, a 1–2 day safety pass.

**Recommended order:**
1. A0 Guardrails.
2. A1 Character backbone.
3. A2 Character setup and AI portrait at the DM laptop.
4. A3 Leveling, spells, slots and rests.
5. B1 Campaign hosting.
6. A4 Phones MVP.
7. A5 Phone actions and phone photo.
8. B2 Map import from your own PDFs and scans.
9. A6 Phone spells and level-up.
10. B3 Progress and sessions.
11. B4 AI stand-in maps.

Track B (campaigns) does not need A2–A6, so it can move earlier at no extra cost if you want to start an official adventure first (decision D1).

**Effort.**
- Total: about **65–90 dev-days** (13–18 weeks solo).
- First visible result, A0–A2 (characters with AI tokens that carry over between maps): about **14–22 d**.
- Leveling by the rules: about **20–30 d** cumulative.

**Money.**
- Portraits: about $0.07–0.15 per image, after a $0.30 A/B test on your own photo.
- AI stand-in maps: about $0.20–0.35 per map.
- You confirm every paid call at its price. Tests never call paid endpoints.

**Hard constraints that shape everything:**
- The repo github.com/darkobas2/dnd_tabletop is **public**, and `player_sprites/` (301 files) and `map_library/` (70 files) are tracked. Private data needs .gitignore rules before it exists.
- The player view runs over plain HTTP on the LAN. Browsers allow no in-page camera, PWA, push or Wake Lock there. Phones use their native camera through a file input instead.
- Gemini terms: users must be 18 or older, face photos need explicit consent, and Google keeps prompts and photos for 55 days for abuse monitoring.
- Official adventure text and maps are WotC copyright. V2 ships none and fetches none. It imports only maps you select from copies you own, and keeps them private.
- V1 drops unknown creature keys, and its sheet dialog rebuilds `character_sheet` with its own 11 keys. V2-owned data therefore lives outside config.json creatures.

## 2. Goals and non-goals

**Goals:**
- **G1 Player character setup.** A photo from your webcam or the player's phone, plus the chosen species and class, becomes an AI portrait and token in the house style.
- **G2 Official campaigns with maps ready.** Chapters and encounters, maps from your own PDFs, books or map packs (or AI stand-ins), and progress kept across sessions.
- **G3 Leveling by the rules:**
  - XP or milestone, HP, features, ASIs and feats;
  - spells known or prepared, spell slots (including multiclass and pact slots);
  - rests and concentration;
  - spells placed on the map as area effects.
- **G4 Each phone shows its own character:** sheet, dice, own token and spells. The DM keeps control.

**Non-goals:**
- Shipping or downloading WotC adventure content.
- Any D&D Beyond, Roll20, Foundry or Fantasy Grounds integration.
- Bypassing PDF restrictions.
- Accounts, internet play, or HTTPS by default. Play stays on the LAN; Tailscale only if a remote player ever joins.
- Automating every class feature. Numbers and resources are automated; features are shown as text.
- Truly secret per-player fog of war. The map image is shared by everyone; only hidden creatures and effects are really secret.

## 3. Rules every phase follows

- **V1 compatibility:**
  - Only V1 keys go into config.json creatures. The single addition is `character_sheet.character_id` (§5.3).
  - V2-only data lives in `_characters/`, in `campaigns/**/*.json` files other than config.json, and in `user://`.
  - All writes go through ConfigManager (atomic, with backups).
  - The V1 routes `/`, `/ws`, `/map` and `/token/*` keep their current bytes. The one exception: since A3 the client
    served at `/` draws a line effect's optional `width` key (additive: a state without it draws as before; the
    protocol is unchanged).
- **Privacy:**
  - .gitignore rules are added before any private data exists.
  - Raw photos stay in `user://`, are never served, and are deleted on accept or after 24 h.
  - Seat tokens live in `user://` with 0600 permissions.
- **Money.** Every paid Gemini call follows the same steps:
  1. The catalog price is shown.
  2. You confirm it. A stale confirmation is refused (VeoPipeline's `confirmed_cost_usd` pattern).
  3. A per-session budget cap applies.
  4. Requests are sent with `"store": false`.
  
  Tests use mock servers.
- **Legal:**
  - Ship only SRD 5.2.1 and 5.1 data (CC-BY-4.0). Include the exact attribution, a "reformatted into JSON" notice and the MIT notices of the datasets. No D&D trademarks as branding.
  - Non-SRD content stays local and git-ignored: Artificer, Aasimar, PHB options, official maps and text.
  - A map marked `rights: third-party-private` can never be sent to Google (Veo Animate, AI edits, style references).
- **Security:**
  - The server is authoritative. It rolls with DiceRoller, derives every number and checks ownership.
  - Phones get allowlist projections only, protected by a canary test.
  - Host and Origin checks, plus rate limits.

## 4. Phases in dependency order

```
A0 Guardrails ─> A1 Character backbone ─┬─> A2 Setup + AI portrait (DM laptop) ──────────┐
   │                                    ├─> A3 Leveling, spells, slots, rests ─────────────┼─> A6 Phone spells + level-up
   │                                    └─> A4 Phones MVP ─> A5 Phone actions + photo ─────┘   (A5 also needs A2)
   └─> B1 Campaign hosting ─┬─> B2 PDF / scan map import
                            ├─> B3 Progress & sessions (per-player handouts need A4)
                            └─> B4 AI stand-in maps (reuses A2's Gemini image client)
```

| Phase | What you get | Dev-days | Needs |
|---|---|---|---|
| A0 | Security fixes for today's player view, .gitignore rules, your first decisions | 1–2 | – |
| A1 | One character file per PC; SRD rules data; numbers derived and carried between maps | 5–7 | A0 |
| A2 | New-character wizard; webcam photo becomes an AI token and portrait | 8–13 | A1 |
| A3 | Level-up wizard, XP/milestone, slots, rests, concentration, spells as area effects | 6–8 | A1 |
| B1 | Campaign folders, Campaign tab, map-pack import, run and end encounters | 7–10 | A0 (A1 for party carry-over) |
| A4 | Phone pairing, own sheet (read-only), dice, own token, TV view | 7–10 | A1 |
| A5 | Phone edits under your policies with undo, turn actions, roll requests, phone photo | 8–11 | A4, A2 |
| B2 | Import maps from your own PDFs (scans and photos optional) | 7–10 (+2) | B1, one of your PDFs |
| A6 | Phone Spells tab, aimed spell areas you accept, level-up submissions | 8–12 | A3, A5 |
| B3 | Progress, sessions, read-aloud and handouts, player-version maps | 5–7 | B1 |
| B4 | AI stand-in maps with an exact grid | 2–3 | B1, A2 |
| | **Total** | **≈ 65–90** | |

**Milestones (cumulative effort):**
- M1 "Characters": A0–A3, about 20–30 d.
- M2 "Campaign night": adds B1, about 27–40 d.
- M3 "Phones": adds A4–A5, about 42–61 d.
- M4 "Maps from my books": adds B2.
- M5: adds A6, B3 and B4.

### A0 Guardrails (1–2 d)

**Scope:**
- .gitignore: `campaigns/`, `_characters/`, `_rules_custom/` and `player_sprites/pc_*.png`.
- Escape names in `web/player_client.html`, updateInitiativePanel. Line 438 inserts `c.name` into `innerHTML` unescaped. That is harmless while only you name creatures, but becomes stored XSS once players name their own characters.
- Host allowlist on every route: this machine's LAN IPs, 127.0.0.1, localhost and `<hostname>.local`.
- Origin check on `/ws` upgrades: Origin must be absent or the same host. Today a hostile page that knows the laptop's address can open ws:// to it, read the state and move PCs. Chrome's Local Network Access permission does not gate WebSockets yet.
- Response headers: `nosniff`, `no-referrer`, `frame-ancestors 'none'`.

**Deliverables:** tcp_probe tests for 403 and Origin rejection; an XSS regression test.

**Risks:** a legitimate hostname missing from the allowlist. A setting lets you add one.

**Decide:** D1–D6.

### A1 Character backbone (5–7 d)

**Scope:**
- **Rules importer.** `tools/rules_import/` is Python run at development time only, never at runtime, against pinned commits. It builds `res://data/rules/srd-5.2.1/` and `srd-5.1/`.
  - 2024 rules:
    - Open5e srd-2024 for scope, text and class tables. Its tables matched the 5.2.1 PDF for all 8 casters at all 20 levels.
    - Map fields from Foundry dnd5e spells24 (area, save, damage and scaling), limited to the 339 SRD spells with Foundry markup stripped.
  - 2014 rules: 5e-database, with area templates filled in from Foundry.
  - Hand-curated tables: choice steps per class level, resource recharge, subclass always-prepared spells.
  - The checks against the PDF tables become importer tests.
  - Ships with ATTRIBUTION.md and THIRD_PARTY_NOTICES.
- **Rules engine.** `src/core/rules/`, pure RefCounted:
  - `rules_db`;
  - `character_model` (derived numbers);
  - `spellcasting` (single class, multiclass and pact slots; Foundry's per-class rounding plus an edition switch);
  - `level_up_plan`;
  - `rest_rules`.
- **Store.** `src/io/character_store.gd` writes `BASE/_characters/<id>/character.json` (§5).
- **Linking and sync (§5.3).** The `character_sheet` mirror. RosterMerge matches PCs by `character_id`, then by sprite. Derived fields are pushed with `EncounterState.update_creature`; live state is written back to the store.
- **Adopt the party.** One record per existing party row (sprite file → character; name, level, HP and AC copied).

**Deliverables:**
- `tests/test_rules.gd` with known values:
  - 2024 Ranger 4 / Sorcerer 3 → slots 4/3/2;
  - Paladin 3 / Sorcerer 1, where the editions differ: 2014 gives three 1st-level slots, 2024 gives 4/2.
- A store round-trip test.
- A re-link test for a mirror that V1's dialog stripped.

**Risks:**
- No dataset is both correct and complete. 5e-database 2024 has 9 class-table errors; Open5e's spell geometry is sparse. Mitigated by pinned commits and the PDF-based tests.
- Godot parses JSON numbers as floats; use Coerce.
- Names are not identities: today three party rows are all called "Elf Cleric".

**Decide/provide:** D2, D4 and D5. For each PC: player name, character name, sprite, species, class and level (or create them in A2).

### A2 Character setup and AI portrait at the DM laptop (8–13 d)

**Scope, in this order:**
1. **De-risk first (about 2.5 d):**
   - a shared GeminiHttp helper extracted from VeoClient;
   - GeminiImageClient (`generateContent`, `"store": false`);
   - PortraitCatalog (priced models that also appear in the live model list);
   - PortraitPrompts;
   - PortraitKeyer (a port of the scored prototype);
   - mock `:generateContent` scenarios.
   
   Then **one paid A/B test on your own photo, about $0.30**: Pro at 1K, Nano Banana 2 at 1K, and Lite. It checks likeness, background flatness, the rim, real cost and latency. Go/no-go before any UI is built.
2. **New-character wizard (level 1):** species and lineage, class, background, abilities (standard array, point buy or manual), skills, HP, starting cantrips and spells, name and player. Starting above level 1 replays level-ups once A3 exists.
3. **Portrait pipeline and jobs** with the consent and cost gates (§7).
   - DM review: raw output plus the keyed token in the 3 outline modes, with free local re-key controls.
   - Accept writes `player_sprites/pc_<slug>_<id4>.png` and `_characters/<id>/portrait.png`, and updates the party row and the open creature.
4. **DM webcam dialog.** CameraServer, with three rules:
   - set `monitoring_feeds = true` first;
   - call `set_format` (MJPEG 1280×720) before activating the feed;
   - on close, disconnect the signals and stop monitoring. Leaving them on aborted Godot at exit in testing.
   
   Fallbacks: a one-frame ffmpeg capture, and "Import photo…".

**Deliverable:** a character created at the laptop gets an AI token in about a minute, for about $0.07–0.15 per image.

**Risks:**
- Likeness and art style are unproven until the A/B test. Chibi faces are stylised, and the Dragonborn, Kenku, Tabaxi and Tortle heads limit how recognisable a player is.
- Safety refusals arrive as HTTP 200 and may still be billed.
- The keyer needs the model to produce a flat key-colour background.
- Taking a still with `CameraTexture.get_image()` is untested; ffmpeg is the fallback.
- Gemini terms: 18+, and the "not for consumer use" clause is a grey area. The same applies to the existing Veo feature.
- Your token pack's licence may not allow sending its PNGs to Google as style references.

**Decide/provide:** D7–D15; your photo and about $0.30; a spend cap in AI Studio; AI Studio logging off (or 7-day retention).

### A3 Leveling, spells, slots and rests (6–8 d)

**Scope:**
- **V2 character sheet dialog.**
- **Level-up wizard:**
  - class choice, with the multiclass prerequisite check;
  - HP: roll with DiceRoller (logged) or take the fixed value;
  - features shown as text, plus the required choices;
  - ASI, feat, or Epic Boon at 19;
  - spells up to the table counts, +2 Wizard spellbook spells, and the edition's swap rules;
  - a before/after review, and Undo for the last level.
- **Advancement.** Award XP (split among the PCs who took part) or a milestone level-up; create a character at level N.
- **Cast spell.** Spends the slot (upcasting allowed) and tracks concentration. Spells with an area become a MapEffect built from the spell data:
  - sphere or cylinder → circle;
  - cube, cone;
  - line, with a new width field;
  - a new V2-only `emanation` shape anchored to the caster.
- **Resolve <spell>.** One damage roll; per target, tick or roll the save; half damage on a success; applied through `EncounterState.damage`.
- **Concentration.** Ends on a failed save, at 0 HP, or when an incapacitating condition is added. The DC is capped at 30 under 2024 rules.
- **Duration.** Spells expire by round (`InitiativeTracker.round_number`).
- **Rests.** Party Short and Long Rest dialogs. These fix two V1 bugs: a short rest recovering hit dice, and Warlock pact slots never being restored.

**Deliverables:** a PC levels by the rules, with undo. Slots, hit dice and resources are tracked. About 80–90 SRD area spells per edition can be placed, next to the 30 existing presets.

**Risks:**
- Scope creep: automate numbers and resources only.
- Multiclass half-caster rounding is ambiguous; round per class, as Foundry and D&D Beyond do.
- V1 draws emanations as circles and drops MapEffect extra keys.

**Decide:** D16–D20.

### B1 Campaign hosting and Campaign tab (7–10 d)

**Scope:**
- CampaignStore and CampaignScanner for `BASE/campaigns/` (§8).
- A Campaign tab in the launcher:
  - a chapter/encounter tree with a status per encounter;
  - a readiness checklist per encounter: map, grid, walls, creatures, read-aloud, player version;
  - Prepare, and Reset (which takes a backup first);
  - Run 2D/3D through `Session.start_encounter`;
  - End encounter: a summary from the in-memory log goes into `progress.json`, and PC state is written back to the store.
- RosterMerge rows gain `positions` and `hidden`.
- The party comes from the character ids in `campaign.json`.
- Map-pack folder import: match file names, detect variants, apply the existing "30x40" file-name rule.
- Stand-in maps: a library map is copied into the encounter folder.
- The `rights` gate on Veo and Gemini uploads.

**Deliverable:** run an official adventure from a bought map pack or hand-placed maps, one encounter at a time, with the party carried over.

**Risks:**
- `maps{}` is keyed by file name, so names must be unique across `campaigns/`.
- V1's launcher rewrites `campaigns/config.json`, so only V1 keys may go there.
- Each encounter needs its own folder, so creature lists don't mix.

**Decide/provide:** D32–D34 and D37.

### A4 Phones MVP (7–10 d)

**Scope:** protocol phase P1 (§6):
- the seat registry;
- join links and QR codes, with "Next ▶" pairing for the whole table;
- the `/play` app with Map, Sheet (read-only) and Dice tabs;
- rolls with visibility, including physical dice entered by hand;
- moving your own PC and summons;
- `/tv`;
- the Players popup with Connection | Seats | Requests tabs;
- hello/auth and rate limits;
- the projection canary test;
- a Chromium end-to-end test at phone size through `browser_probe.py`.

**Deliverable:** each phone shows its own character and can move only its own tokens.

**Risks:**
- iOS kills sockets in the background, so the page reconnects on visibilitychange and pageshow.
- iOS (ITP) wipes localStorage after 7 days without a visit, so the #k link is the credential.
- A DHCP change of the laptop's IP breaks bookmarks.
- Plain HTTP can be sniffed on open Wi-Fi.
- Testing on real phones is the slowest part.

**Decide/provide:** D21–D27 and D29–D31; one iPhone and one Android phone for testing; a DHCP reservation for the laptop.

### A5 Phone actions and phone photo (8–11 d)

**Scope:**
- Protocol phase P2:
  - sheet edits under per-seat policies, with a per-seat undo ring;
  - changes sent as deltas; absolute values carry `base` or `base_rev`; you always win;
  - initiative, death saves and End turn;
  - your roll requests, including blind rolls;
  - pings, whispers, the lobby claim, and the Requests inbox.
- Portrait phone path:
  - consent screen;
  - `<input type=file accept=image/* capture=user>`;
  - crop, downscale to ≤1024 px and re-encode as JPEG. This strips EXIF/GPS and turns iPhone HEIC into JPEG, which Godot cannot decode.
  - chunked upload on the seat's socket;
  - accept or retry on the phone.

**Risks:** two writers on HP (approval is the default); upload abuse (gated); proposals live in memory and are lost if V2 restarts (acceptable).

**Decide:** D12 and D21–D25, if not already decided.

### B2 Map import from your own PDFs (7–10 d; scan/photo import +2 d)

**Scope.** A PDF wizard that runs poppler through MediaProcess:
1. Check with `pdfinfo`. Refuse a password-protected or `copy:no` file. Never pass `-nodrm`.
2. Read the layout with `pdftohtml -xml` and `pdfimages -list`.
3. Find map candidates:
   - at least 4% of the page, and not repeated on 3 or more pages (ornaments);
   - a text-panel rule rejects sidebars;
   - captions and scale lines are read;
   - tiles are merged, "Maps X and Y" images are split at the gutter, and two-page spreads are stitched.
4. Your review: page thumbnails with editable boxes; chapters from the PDF bookmarks.
5. Render the crop with `pdftoppm` at native ppi (150–400, long side ≤ 8192 px). Optionally, Ghostscript `-dFILTERTEXT` makes a player version without live-text labels.
6. Register the map in `maps{}` at once.
7. Run GridDetector with your cols×rows hint. 10-ft squares become 2×2 cells.
8. Store where each map came from, so it can be re-rendered later.

Optional: scan or photo import with a four-corner perspective fix.

**Risks:**
- The thresholds were tuned only on a synthetic PDF and the SRD; budget 1–2 d of tuning on your file.
- Labels and secret doors baked into the image need another source for the player version.
- GridDetector sometimes picks double the cell size; the cols×rows hint fixes it.
- poppler (GPL) and Ghostscript (AGPL) run only as external programs, never linked in.

**You provide:** one PDF (or scans) of the first adventure that you own; D35 and D37.

### A6 Phone spells and level-up (8–12 d)

**Scope:** protocol phase P3:
- **Spells tab:** DC and attack, slot pips, concentration banner, prepared toggles, Cast with upcasting. Spell text comes from the static `/app/data/spells.json`.
- **Aimed areas** become proposals. The server checks slot, range and shape from its own data. You see a dashed ghost template on the 2D and 3D tables, with Accept, Adjust and Reject.
- **Level-up submissions,** validated by `level_up_plan` and approved by you.

**Risks:** per-player payloads on Godot's single main thread (send spell ids, not text); depends on A3's data.

**Decide:** D20 and D28.

### B3 Progress and sessions (5–7 d)

**Scope:**
- A session timeline written to `sessions/NNN <date>.md`.
- Editors for quests, NPCs, flags, loot and the in-game calendar.
- A Campaign panel on the HUD:
  - read-aloud cards and notes;
  - "Open book page", which renders a page of your own PDF into a `user://` cache;
  - XP and loot buttons.
- Handouts on the player view: to everyone, or per player once A4 exists.
- `<stem>.player.<ext>` served at `/map` when it exists.
- An optional AI recap with a cheap text model.

**Decide:** D36 and D39.

### B4 AI stand-in maps (2–3 d)

**Scope:**
- The prompt is built from your description plus the size in squares: "orthographic top-down battle map, no grid, no text".
- V2 picks the nearest supported aspect ratio, sets rows = round(cols / aspect) and writes an exact grid, so no detection is needed.
- Drafts on Lite 1K ($0.034 each). Final on Nano Banana 2 at 2K or 4K ($0.10 / $0.15), or Pro ($0.134 / $0.24). The Batch API halves the price for overnight preparation.
- Then hand-off to WallSuggester and Veo.

**Risks:** scale drift and perspective that is not truly top-down. Reference images may only be your own sketches or maps you have rights to.

**Decide:** D38.

## 5. Character data model (V1-compatible)

### 5.1 Where data lives

| Data | Location | In git | Written by |
|---|---|---|---|
| Character record | `BASE/_characters/<id>/character.json` | no (ignored) | V2 CharacterStore |
| Accepted stylised portrait | `BASE/_characters/<id>/portrait.png` | no | V2 |
| AI token | `BASE/player_sprites/pc_<slug>_<id4>.png` (top level, because both apps list only top-level files there) | no (`pc_*.png` ignored) | V2 |
| Encounter creature and V1 sheet mirror | `<map dir>/config.json` → `creatures[].character_sheet` | as today | V1 and V2 |
| Party rows | adventure `config.json` → `player_sprites{<file>: {enabled, name, level, hp, ac, size, familiar}}` | as today | V1 launcher, V2 |
| Seats, tokens, policies | `user://player_seats.json` (0600) | outside the repo | V2 |
| Portrait jobs and raw photos | `user://portrait_jobs/<job>/` | outside the repo | V2 |
| Rules data (SRD only) | `res://data/rules/<ruleset>/` | yes, with attribution | importer |
| Your custom rules (same schema) | `BASE/_rules_custom/*.json` | no | you |

Why `BASE/_characters` and not one store per adventure:
- `adventure_dir_for` returns `map_library/` for library maps and `campaigns/` for campaign maps, so a per-adventure store would split the party.
- Both the V1 and V2 scanners skip folders whose names start with `_`.

### 5.2 `character.json`: stored fields

```jsonc
{
  "format": "v2-character/1", "rev": 77,
  "id": "c_7f3a1c9e",                          // random; never derived from the name
  "ruleset": "srd-5.2.1",                      // or "srd-5.1"
  "name": "Mira", "player": "Ana",
  "sprite": "pc_mira_7f3a.png",                // join key to party rows and creatures (player_sprites/)
  "sprite_aliases": ["Elf_Cleric2.png"],       // earlier sprites, to re-link old encounters
  "portrait": {"file": "portrait.png", "model": "gemini-3-pro-image", "cost_usd": 0.15, "created": "…",
               "consent": {"at": "…", "text_version": 1, "adult": true}},
  "species": {"id": "elf", "lineage": "wood-elf"},
  "background": {"id": "sage", "increases": {"INT": 2, "WIS": 1}},   // 2024: origin bonuses come from the background
  "abilities": {"base": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10},
                "increases": [{"level": 4, "source": "feat:asi", "INT": 2}]},
  "advancement": {"mode": "milestone", "xp": 0},
  "classes": [{"id": "wizard", "subclass": "evoker"}],                 // class levels are counted from level_log
  "level_log": [{"n": 1, "class": "wizard", "hp": {"method": "max", "gain": 7},
                 "choices": {"skills": ["arcana", "history"]}, "at": "…"}],
  "proficiencies": {"skills": ["arcana", "history"], "expertise": [], "saves": ["INT", "WIS"],
                    "armor": [], "weapons": [], "tools": [], "languages": []},
  "feats": ["alert"],
  "spells": {"wizard": {"cantrips": ["fire-bolt"], "spellbook": ["magic-missile", "shield"], "prepared": ["shield"]}},
  "overrides": {"ac": 12, "speed": null, "hp_max": null, "hp_bonus_per_level": 0},
  "equipment": "…", "features_text": "…", "backstory": "",   // backstory is shared with V1's sheet; notes never leave the file
  "notes": "", "player_notes": "",
  "state": {"hp": 17, "hp_temp": 0, "hit_dice_used": {"d6": 1}, "slots_used": [1,0,0,0,0,0,0,0,0],
            "pact_used": 0, "arcanum_used": [], "resources_used": {"arcane-recovery": 0}, "exhaustion": 0,
            "concentration": null,   // {spell, slot, effect_ids, started_round, ends_round}
            "conditions": [],        // the ones that travel: Dead; Unconscious / Stable at 0 HP
            "death_saves": {"successes": 0, "failures": 0}, "updated": "…", "from": "map_library/Forest"},
  "links": {"map_library/Forest": {"creature": "…", "fields": {…}, "sheet": {…}, "state": {…}},  // that table's creature as V2 last wrote or read it
            "*": {"fields": {…}}}                                                // what the adopted party row gave every table
}
```

**Derived at runtime, never stored:**
- class levels and total level, proficiency bonus;
- ability scores (capped at 20) and modifiers;
- max HP from the level log, with CON applied retroactively;
- saves, skills, passive Perception, initiative modifier;
- spell DC and attack per class;
- slots (single class, multiclass and pact);
- cantrip and prepared/known limits, resource maximums, the hit-dice pool.

AC is entered (`overrides.ac`), because armour is not modelled. A snapshot is kept before each level-up for Undo.

### 5.3 Link to encounter creatures, and sync rules

The creature's `character_sheet` in config.json is a **mirror**. Its first 11 keys are exactly V1's `new_character_sheet()` keys, spelled the way V1 spells them:
- V1 race names such as "Elf (Wood)", otherwise "Custom";
- V1 skill names;
- the highest-level class;
- the total level.

```json
"character_sheet": {
  "race": "Elf (Wood)", "character_class": "Wizard", "level": 3,
  "ability_scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 17, "WIS": 12, "CHA": 10},
  "skill_proficiencies": ["Arcana", "History"], "save_proficiencies": ["INT", "WIS"],
  "spell_slots_used": [1, 0, 0, 0, 0, 0, 0, 0, 0], "hit_dice_used": 1,
  "features": "Arcane Recovery\nEvocation Savant", "equipment": "…", "backstory": "…",
  "character_id": "c_7f3a1c9e"
}
```

1. **Launch** (`Session.start_encounter` → RosterMerge):
   - Party rows are built from the characters: sprite, name, level, HP, AC.
   - A saved PC creature is matched by `character_sheet.character_id` first, then by `sprite` or `sprite_aliases`. A new sprite after a portrait therefore does not create a duplicate creature.
   - The derived fields are refreshed through `EncounterState.update_creature`: name, token_path, hp_max, ac, speed, initiative_modifier and the mirror.
   - With carry-over (D4), `hp` and `hp_temp` come from the store, unless the map changed them (or its lasting conditions or death saves) since V2 last wrote or read it there (`links[map].state`). Then the map's values go into the character when it was last played on that map, otherwise you are asked. Nothing is reverted without asking.
   - Launching is already a mutation, so the rule "loading never marks the file dirty" still holds.
2. **Play:** changes to HP, slots, hit dice, resources, exhaustion and concentration are written back to the store (debounced, atomic, with `state.from`). The next map starts from them.
3. **V1:**
   - V1 load and save keep `character_sheet` untouched, so `character_id` survives.
   - V1's sheet dialog rebuilds the sheet without `character_id`. At the next launch V2 re-links by sprite and imports the changed live fields (`spell_slots_used`, `hit_dice_used`). For structural edits (level, scores, class, race, proficiencies) it asks you line by line: take over or keep the character (config.json is backed up first). A class or race V1's dialog cannot show (an Artificer comes back as its first item, Barbarian) is not an edit.
   - Nothing else V2-specific goes into creatures, because V1 drops unknown creature keys.
   - Sessions played only in V1 reach the character at the next V2 launch of that map (HP, deaths, lasting conditions), as above.
4. **Identity:**
   - The character id is the key for seats, portraits and campaign parties.
   - The sprite file is the join key to V1 data.
   - Each character has its own sprite. If two characters want the same library art, the wizard copies it to a `pc_` file.
   - Names are for display only.

### 5.4 Rules data records (`res://data/rules/<ruleset>/`)

**Files:**
- `ruleset.json` holds the XP table, the proficiency table, the slot tables and the edition switches:
  - half-caster rounding and slots at level 1;
  - the prepared-spell model;
  - the subclass level;
  - ASI or ASI feat;
  - where origin bonuses come from;
  - long-rest hit dice;
  - the concentration DC cap;
  - the exhaustion model.
- `classes`, `subclasses`, `features`, `spells`, `feats`, `species` (2014: `races`), `backgrounds`.
- `ATTRIBUTION.md` and `THIRD_PARTY_NOTICES`.

**Spell record:**
```
{id:"fireball", name, level:3, school, classes:[…], cast:"action", range_ft:150, components, duration:{text, rounds},
 concentration:false, ritual:false, text, higher,
 area:{shape:"sphere", size_ft:20, width_ft:null, height_ft:null, moves_with_caster:false},
 save:{ability:"DEX", success:"half"}, attack:null,
 rolls:[{kind:"damage", dice:"8d6", type:"fire", per_slot:"1d6"}]}
```

**Class record:**
```
{id, hit_die, primary_abilities, saves, multiclass:{min, proficiencies},
 casting:{ability, progression:"full|half|third|pact|none", prepare:"known|long_rest_all|long_rest_one|spellbook"},
 subclass_level,
 levels:[{level, features:[ids], cantrips, prepared|known, slots:[…], pact:[count, level], resources:{…},
          choices:[{type:"subclass|asi_or_feat|fighting_style|expertise|invocations|metamagic|weapon_mastery", count}]}]}
```

## 6. Per-player protocol (v2)

The V1 protocol stays frozen and v2 sits next to it. Seats live in `user://` and proposals in memory, so nothing new is written to config.json.

### 6.1 HTTP routes (one port)

| Route | Status | Notes |
|---|---|---|
| `GET /`, `/ws`, `/map`, `/token/<id>[/original]`, `/living.js`, `/living/mask.png`, `/living/noise.png`, `/favicon.ico` | existing, same bytes | A0 adds the Host and Origin checks. Setting "classic page may move PCs": ON by default (today's behaviour), suggested OFF once links are in use (D29). |
| `GET /play` | new | player app (`web/play/`) |
| `GET /tv` | new | the same app as a spectator view, no input |
| `GET /app/<name>?v=` | new | allowlisted static files: js, css, icons, `data/spells.json` (SRD), `conditions.json`; long cache lifetime |
| `GET /v2/info` | new | `{app, protocols:[1,2], version, features}`, no secrets |
| `GET /v2/ws` | new | v2 WebSocket: JSON text frames, message type in `"t"` |
| `GET /portrait/<character_id>?v=` | new | accepted stylised portrait. Raw photos are never served. |
| `GET /portrait/draft/<job>/<random>.png` | new (A5) | unaccepted result, sent only to the owning seat; expires with the job |

**Checks on every route:**
- **Host allowlist,** otherwise 403. This blocks DNS rebinding.
- **WebSocket Origin:** absent, or `http://<allowed host>`.
- **Per-IP limits:** at most 8 sockets per IP; 10 failed hellos per minute block that IP for 60 s (429).
- **Headers:** `nosniff`, `no-referrer`, `frame-ancestors 'none'`.
- **CSP** for `/play` and `/tv`: `default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; media-src 'self'; connect-src 'self' ws://<host>; base-uri 'none'; form-action 'none'`.

### 6.2 Seats and pairing

**Seats:**
- A seat is one character plus the creatures it owns: its summons (`summoned_by`), or creatures you assign to it.
- Seats are created for the PCs of the open encounter and party.
- Each seat in `user://player_seats.json` holds `{id:"s_7f3a1c", character_id, player_label, token, created, rotated, policy, max_devices}`.

**Tokens:**
- `Crypto.generate_random_bytes(16)` encoded as base64url: 22 characters, 128 bits.
- Looked up by `sha256_text`, then confirmed with `Crypto.constant_time_compare`.
- Kept in plaintext on purpose, so you can show the QR code again. Re-pair rotates the token.

**Join link:** `http://<lan-ip>:<port>/play#k=<token>`.
- Browsers never send the fragment in requests or in Referer.
- The QR code is version 4 (33×33 modules).
- The link itself (bookmark or home-screen icon) is the credential. localStorage is only a cache.

**Lobby claim (A5).** The player opens `/play` and picks an unclaimed character. You see "iPhone (192.168.1.40) wants to play Mira [Allow] [Deny]". Allow sends the token once.

**Devices, kick and re-pair:**
- 2 devices per seat by default, with a toast "a 2nd device joined Mira". Option: 1 device, which closes the older one with 4009.
- Kick closes with 4001, and the page does not reconnect by itself.
- Re-pair closes the old sockets with 4003.

### 6.3 Handshake and server messages

**Handshake:**
- The client must send hello within 5 s, otherwise the server closes with 4000:
  `{"t":"hello","v":2,"k":"<token>","mode":"player|tv|lobby","inst":"<16 hex per page load>","last_seq":312,"dev":"Ana's phone"}`
- The server answers:
  `{"t":"welcome","v":2,"role":"player","seat":{"id":"s_7f3a1c","character_id":"c_7f3a1c9e","name":"Mira"},"policy":{"hp":"approve","conditions":"apply","resources":"apply","sheet":"approve","move":"free","end_turn":true,"roll_vis":["public","dm"]},"features":["roll","sheet","cast","ping","whisper","claim"],"seq":318}`
- It then sends `state`, then `me`, then every event newer than `last_seq` from a 100-event ring, filtered by audience.

**Server → client messages:**
- **state** is public, identical bytes for every v2 socket, and sent only when it changes. `map_id` lets the client notice a new map:
  `{"t":"state","rev":481,"map_id":"<first 16 hex of sha256(map key)>","snap":{…PlayerViewState.snapshot()…}}`
- **me** is private to the seat. Its sheet holds the derived values: modifiers, saves, skills, proficiency, spell DC and attack, slots (max and used), pact slots, hit dice, resources, spell ids with prepared flags, features, equipment and player_notes:
  `{"t":"me","rev":77,"creature_id":"…","on_map":true,"hidden":false,"my_turn":false,"next_up":true,"summons":["…"],"character":{"name":"Mira","hp":23,"hp_max":31,"hp_temp":5,"ac":15,"speed":30,"conditions":["Concentrating"],"death_saves":{"successes":0,"failures":0},"initiative":{"value":17,"mod":3,"pending":false},"sheet":{…}},"pending":[{"pid":"p_12","kind":"cast","spell":"fireball","slot":3,"status":"waiting"}],"requests":[{"rid":"r_5","kind":"check","key":"perception","vis":"blind"}]}`
- **event** goes only to its audience, and `seq` always increases. Kinds: roll, turn, ping, effect, proposal, whisper, notice, roll_request, portrait. Example:
  `{"t":"event","seq":319,"kind":"roll","by":{"seat":"s_7f3a1c","name":"Mira"},"label":"Perception","expr":"1d20+5","total":19,"detail":"[14]","crit":false,"fumble":false,"vis":"public","manual":false}`
- **ack**, one per action:
  - `{"t":"ack","re":42,"ok":true}`
  - `{"t":"ack","re":43,"ok":false,"code":"not_your_turn","msg":"…"}`
  - `{"t":"ack","re":44,"ok":true,"pid":"p_12"}`: the action went to you for approval.
- **tick** every 5 s: `{"t":"tick","rev":481,"me_rev":77,"seq":319}`. A client that hears nothing for 15 s treats the socket as dead.
- **paired:** `{"t":"paired","k":"…"}`, sent once after a lobby claim is allowed.
- **bye:** `{"t":"bye","code":4001,"reason":"kicked"}`, then the socket closes.

### 6.4 Client → server actions

Every action carries `"n"`, which increases within one page load. If a client resends the same (`inst`, `n`) after a reconnect, the server does not apply it twice and resends the original ack.

| Phase | Message |
|---|---|
| A4 | `{"t":"move","n":12,"id":"<own PC or summon>","cell":[8,4]}` |
| A4 | `{"t":"roll","n":13,"expr":"1d20+5","vis":"public"}` |
| A4 | `{"t":"roll","n":14,"check":{"kind":"skill\|save\|ability\|attack\|initiative\|death\|hit_die","key":"perception"},"adv":"adv\|dis","vis":"public\|dm\|self","manual":{"d20":14},"rid":"r_5"}` |
| A5 | `{"t":"hp","n":15,"op":"damage\|heal\|temp\|set","amount":7,"base":23}` |
| A5 | `{"t":"condition","n":16,"name":"Prone","on":true}` |
| A5 | `{"t":"resource","n":17,"key":"slot:3\|pact\|hit_die:d8\|<resource id>","delta":-1}` |
| A5 | `{"t":"sheet","n":18,"patch":{"player_notes":"…"},"base_rev":77}` |
| A5 | `{"t":"end_turn","n":21}` |
| A5 | `{"t":"ping","n":22,"cell":[12,7]}` |
| A5 | `{"t":"whisper","n":23,"text":"≤500 chars"}` |
| A5 | `{"t":"claim","n":1,"seat":"s_7f3a1c"}` (lobby only) |
| A5 | `{"t":"upload","n":30,"job":"j_ab12","seq":0,"last":false,"data":"<base64 ≤12 KB>"}`, then `{"t":"portrait","n":31,"job":"j_ab12","species":"elf","class":"wizard","style":"sticker","extra":"≤200 chars"}` |
| A6 | `{"t":"cast","n":19,"spell":"fireball","slot":3,"area":{"shape":"circle\|cone\|line\|cube\|emanation","center":[12.5,7.5],"radius":4,"rotation":0},"targets":["<id>"]}` |
| A6 | `{"t":"cancel","n":20,"pid":"p_12"}` |
| A6 | `{"t":"levelup","n":24,"base_rev":77,"plan":{"class":"wizard","hp":{"method":"fixed\|roll"},"choices":{"subclass":"evoker","asi":{"INT":2},"feat":null,"cantrips":["light"],"spells":{"add":["fireball"],"remove":[]}}}}` |

For a level-up, the server rolls HP once per pending level, and a resubmission reuses that roll. It validates the plan with `level_up_plan` and queues it for your approval.

**Limits:**
- Inbound frames on `/v2/ws` are at most 16 KB.
- Token buckets: overall 10/s (burst 30); rolls 2/s (burst 6); pings 1/s (burst 3); whispers 10 per minute; uploads 20 chunks/s and at most 2 MB per job.
- Persistent abuse closes the socket with 1008.

**Close codes:**

| Code | Meaning |
|---|---|
| 4000 | protocol error or hello timeout |
| 4001 | kicked by you |
| 4003 | unknown or revoked token |
| 4009 | replaced by another device |
| 4029 | too many failed hellos |
| 1008 | rate-limit abuse |
| 1001 | server stopping |

### 6.5 Who sees what, and your authority

**Projections:**
- **public:** exactly today's V1 snapshot. The classic page, the TV and `state.snap` get this.
- **owner:** the `me` message. Own creatures (hidden ones flagged as hidden), the full derived sheet, own proposals, requests and whispers.
- **party:** optional (D22).

**Never sent to any non-DM socket:**
- notes;
- file paths and raw map keys;
- hidden creatures and effects;
- monster stats;
- walls;
- the raw combat log, which contains lines like "Goblin takes 7 damage (3/10 HP)";
- other seats' tokens, IPs and devices;
- other players' dm, blind and self rolls, whispers and proposals.

This is built as `PlayerProjection.public/owner/party`. A canary test puts a sentinel string into every DM-only field and checks that it appears in no frame sent to a player, TV or classic socket.

**Authority:**
- You always win. Player changes are deltas. An absolute change with a stale `base` or `base_rev` is rejected, and the current value is sent back.
- Every player change is logged with `data.source = "player:<seat>"` and kept in a per-seat undo ring of 20.
- You can lock one seat or pause all player input.
- Your edits show on the player's phone, for example "The DM applied 7 damage".

**Versioning:**
- v2 is versioned by path and by `hello.v`. Changes within v2 are additive only, and unknown `"t"` values are ignored.
- A breaking change becomes `/v3/ws`.
- Later the new app can take over `/`, with the classic page moved to `/classic`.

## 7. Portrait pipeline (consent and cost gates)

```
capture ─> consent + 18+ ─> request card (you) ─> priced confirmation ─> Gemini generateContent ─> keyer
        ─> your review ─> (player accept / retry) ─> accept: token + portrait + links ─> raw photo deleted
```

**Capture:**
- **DM laptop (A2):** the webcam dialog, with ffmpeg and file import as fallbacks.
- **Phone (A5):** a file input with `capture="user"` over plain HTTP. In-page camera access (getUserMedia) needs HTTPS, which would mean a certificate warning on every device and broken secure WebSockets on iOS. The client crops, downscales to ≤1024 px and re-encodes as JPEG 0.85, then uploads in chunks over the seat's socket.

**Gates (all must pass):**
1. **Consent,** once per player, with versioned text (language per D15). It says:
   - one downscaled photo and the player's choices go to Google Gemini on your paid account;
   - it is not used for training;
   - Google keeps it 55 days for abuse monitoring, and you cannot delete that copy;
   - it is stored on your laptop only until the portrait is accepted;
   - the player can withdraw at any time;
   - players must be 18 or older; minors get the library picker instead.
   
   Stored as `{at, text_version, adult:true}` in the job, and after accept in `character.json`.
2. **Phone uploads** are accepted only from a paired seat and only while you have "portrait requests" switched on. At most 2 MB decoded, a JPEG/PNG signature check, decoding on a worker thread, one pending job per player.
3. **Request card:** thumbnail, choices, model, size and catalog price. A checkbox "I understand this costs about $0.15" is cleared after every call, and `start()` refuses a stale `confirmed_cost_usd`, as VeoPipeline does.
4. **Budget:** a per-session cap (for example $2) with a "spent" counter, plus a project spend cap you set in AI Studio.
5. **Model:** must be priced in PortraitCatalog and present in the live free model list. The app validates `imageSize` itself, because the API's token counting does not.
6. **No automatic retry** after an HTTP 200; safety blocks arrive as 200. A retry needs your click, or one of D12's pre-approved re-rolls.

**Request:** `POST …/models/<model>:generateContent`:
```json
{"store": false,
 "contents": [{"role": "user", "parts": [{"text": "…"}, {"inlineData": {"mimeType": "image/jpeg", "data": "<photo>"}},
                                         {"inlineData": {"mimeType": "image/png", "data": "<optional style reference>"}}]}],
 "generationConfig": {"responseModalities": ["IMAGE"], "imageConfig": {"aspectRatio": "1:1", "imageSize": "1K"}}}
```
- The key is read from the environment on each request and is never stored or logged.
- Timeout: 180 s.
- This request shape was checked against the free countTokens endpoint for Flash, Lite and Pro.

**Response:**
- Take the last `inlineData` image part that is not marked `thought`, and sniff whether it is PNG or JPEG.
- If there is no image, show the reason: `finishReason` (IMAGE_SAFETY, IMAGE_PROHIBITED_CONTENT, IMAGE_OTHER, NO_IMAGE, IMAGE_RECITATION), `promptFeedback.blockReason`, or the refusal text.
- Compute the actual cost from `usageMetadata`.

**Prompt:**
- **Identity:** keep the face shape, eyes, eyebrows, nose, mouth, skin tone, hairstyle and colour, facial hair and glasses from the photo; ignore its background, lighting and clothes.
- **Character:** "a {ancestry} {class} — {gear}", from phrase tables.
- **Style:** either the sticker look (chibi proportions, bold black ink, flat cel shading, thick white die-cut rim, seen from high at a 3/4 angle) or the painted look.
- **Composition:** one full-body character, centred, about 80% of the image height.
- **Background:** flat pure key colour. #00FF00, or #FF00FF for green-heavy characters (Half-Orc, Orc, Druid, Ranger). Never white: a white key ate the Aasimar's wings in testing.
- **Non-human heads** (Dragonborn, Kenku, Tabaxi, Tortle) carry over only eye colour, hair colour (as frill, feather or fur), expression, glasses and build. The player is warned that likeness will be limited.

**Models** (list prices, October 2026):

| Model | Price per 1K image | Notes |
|---|---|---|
| Nano Banana Pro `gemini-3-pro-image` | about $0.134, about $0.15 with thinking tokens | Default candidate. The only one documented to take style references; 5-character consistency. |
| Nano Banana 2 `gemini-3.1-flash-image` | about $0.067 | Cheaper option; the A/B test decides. |
| Nano Banana 2 Lite `gemini-3.1-flash-lite-image` | $0.034 | No character consistency, so weaker likeness. Budget only. |
| `gemini-2.5-flash-image` | – | Google's pricing page says it shuts down 2026-10-02. Do not use. |

Every output carries a SynthID watermark, and transparent output is not supported.

**Keyer:**
1. The key colour is the median of a 4-px border ring. If less than 85% of the ring matches, the keyer refuses and advises regenerating.
2. Flood-fill from the ring through pixels close to the key colour, and through darkened key colour (cast shadows).
3. Remove enclosed key-colour holes of 16 px or more.
4. Un-mix and despill a 2-px edge band.

At 1024 px it takes about 1.5–2 s on a worker thread. TokenArt then removes the white rim and draws the outline, at most 512 px. On simulated model outputs the prototype scored 0.998–0.9997 overlap with the true alpha.

**Accept:**
- The token goes to `player_sprites/pc_<slug>_<id4>.png` with the rim kept, so TokenArt's outline modes work and V1 can list it.
- The portrait goes to `_characters/<id>/portrait.png`.
- `sprite` and `portrait` in `character.json` are updated, plus `EncounterState.update_creature(id, {token_path})` and the party row.

**Deletion:**
- The raw photo is deleted on accept, reject or withdraw, or after 24 h at the latest.
- Unaccepted results are deleted on accept.
- Jobs are pruned after 7 days.
- "Delete my portrait" removes the token and the portrait. Google's own copy expires after 55 days.

**Tests (no paid calls):**
- Mock `:generateContent` scenarios: PNG, JPEG, IMAGE_SAFETY, blockReason, text refusal with STOP, 400, 429, 500, hang.
- Keyer unit tests built from simulated stickers.
- A `browser_probe` capture test: what arrives must be a JPEG of at most 1024 px without EXIF.
- A scan of every written file for the API key.

## 8. Campaign pack format

```
BASE/campaigns/                            git-ignored; V2's adventure dir for everything below
  config.json                              V1 keys only: maps{<file>:{w,h,scale,scan_data:{v2_grid}}}, tokens, player_sprites
  <Campaign>/campaign.json                 manifest (V2 only)
  <Campaign>/progress.json                 campaign state (V2 only)
  <Campaign>/sessions/NNN <date>.md        session timeline and notes
  <Campaign>/<NN Chapter>/<NN Encounter>/
     <CODE c.e Title>.jpg                  map; file name unique across campaigns/ (maps{} is keyed by name)
     <same>.player.jpg                     optional player version, same pixel size
     <same> (animated).mp4 + .poster.jpg   existing Veo flow, only for maps you have rights to
     encounter.json                        your encounter content
     config.json                           live state: V1 creatures/effects + V2 combat, combat_log, walls_by_map
```

**campaign.json.** The party is a list of character ids from `_characters/`:
```json
{"format": "v2-campaign/1", "code": "WWR", "title": "…", "private": true, "ruleset": "srd-5.2.1",
 "source": {"kind": "owned-pdf|owned-book|map-pack|homebrew", "product": "…", "pdf_sha256": "…", "pdf_hint": "…"},
 "advancement": "milestone|xp", "party": ["c_7f3a1c9e", "c_19be04d2"],
 "chapters": [{"id": "c1", "title": "…", "folder": "01 …", "pdf_pages": [6, 15], "encounters": ["01 …", "02 …"]}]}
```

**encounter.json:**
```json
{"format": "v2-encounter/1", "title": "…", "map": "….jpg", "player_map": "….player.jpg", "feet_per_square": 5,
 "rights": "third-party-private|own|cc-by|ai",
 "map_source": {"kind": "pdf|map-pack|scan|ai|library", "page": 7, "box_pt": [72, 90, 450, 600], "dpi": 300, "caption": "…"},
 "creatures": [{"token": "Goblin.png", "name": "Goblin", "count": 4, "hp": 7, "ac": 15, "srd": "Goblin Warrior",
                "positions": [[12, 3], [13, 3]], "hidden": true}],
 "read_aloud": [{"title": "…", "text": "(your own words)"}], "notes": "…", "pdf_page": 7, "xp": 200,
 "next": ["02 …"], "stand_in": {"prompt": "…", "model": "…", "size": "2K"}}
```

**progress.json:**
```json
{"current": "<chapter>/<encounter>",
 "encounters": {"<id>": {"status": "unvisited|ready|in_progress|cleared|skipped", "session": 3, "rounds": 4,
                         "defeated": [], "pcs_downed": [], "xp": 200, "summary": "…"}},
 "sessions": [{"n": 3, "date": "…", "present": ["c_7f3a1c9e"], "encounters": [], "notes": "sessions/003 ….md", "recap": "…"}],
 "quests": [], "npcs": [], "flags": {}, "calendar": {}, "loot": []}
```

**Rules:**
- **Ways to get maps,** best first:
  1. your own PDF;
  2. a map pack bought for the adventure;
  3. a scan or photo of your book;
  4. a stand-in: a copy of a library map, or an AI map from your own description.
- **Never:**
  - ship, download or share WotC maps or text;
  - integrate with DDB, Roll20, Foundry or Fantasy Grounds (D&D Beyond's terms ban extraction tools);
  - pass `-nodrm`;
  - import a whole book (Slovenian law ZASP Art. 50(4) excludes copying a whole book).
- **Restricted PDFs** (copy:no or password) are refused; their pages go through the scan route.
- **Register every imported map** in `campaigns/config.json` `maps{}` straight away (`ConfigManager.set_map_entry`). Otherwise V1 lists it as a token.
- **`rights: third-party-private`** blocks Veo Animate, AI edits and every upload to Google. Google's Prohibited Use Policy bans uploading other people's IP.
- **Export** is metadata only: no images, no book text, no buyer watermark data.
- **Monsters.** SRD 5.2.1 stat blocks can be bundled with attribution: Goblin, Bugbear, Owlbear, Young Green Dragon, Bandit and others are in it. Beholder, Mind Flayer, Displacer Beast and Nothic are not, so you type those in from your own book.
- **Rejected layouts:**
  - one flat map_library category per campaign: every encounter would share one creature list;
  - campaign folders nested inside map_library: an empty category in the launcher, and grid entries would share the library's namespace.

## 9. Decisions you need to make

For each question the recommended default is in [brackets]. You can answer "defaults OK except …". **Must answer: D7, D32 and D33.**

**Now (they block A0 and A1):**
- D1 Order: the recommended sequence (§1), or campaigns (Track B) before leveling? [as recommended; B1 can move up with no rework]
- D2 Ruleset: 2014 PHB, 2024 PHB, or a mix? [2024 (SRD 5.2.1); both ship as data, chosen per campaign]
- D3 Add .gitignore entries for `campaigns/`, `_characters/`, `_rules_custom/` and `player_sprites/pc_*.png`? The GitHub repo is public. [yes, in A0]
- D4 One table-wide character file per PC in `BASE/_characters/`, carrying HP, temp HP, slots, hit dice, resources and exhaustion from map to map until a rest? [yes; other conditions reset per encounter]
- D5 Enter the non-SRD options your table uses (Artificer, Aasimar, Tabaxi, Kenku, Firbolg, Tortle, PHB subclasses and spells) as local custom content in git-ignored `_rules_custom/`? [yes, plus "Custom…" in every picker]
- D6 Rules strictness: block illegal choices, or warn and let you override? [warn and override]

**A2, portraits:**
- D7 Are all your players 18 or older? Required by the Gemini API terms; minors would get the library picker only. [must answer]
- D8 Run the ≈ $0.30 A/B test on your photo (Nano Banana Pro ≈ $0.15 per image vs Nano Banana 2 ≈ $0.07)? Session budget cap in the app, plus a spend cap you set in AI Studio? [A/B first; $2 per session]
- D9 House style for AI tokens: sticker (white rim, chibi, high angle; about two thirds of player_sprites), painted (like the Aasimar, Goliath and Firbolg sprites), or each player picks? [sticker]
- D10 Does your token pack's licence allow sending its PNGs to Google as style references? [if unsure: text-only style description]
- D11 Capture with the phone camera through a file input over plain HTTP, plus your eMeet webcam at the laptop, with no HTTPS mode? [yes]
- D12 Who approves results? Do players accept or retry on their phone, with any pre-approved re-rolls? [you approve every paid call; 0 pre-approved]
- D13 Also generate a head-and-shoulders portrait (one more paid call per character)? [not until the A/B test shows good quality]
- D14 Delete the original photo on accept, or after 24 h at the latest, and never keep it in the library or config.json? [yes]
- D15 Consent text in English, Slovenian, or both? [both]

**A3, leveling:**
- D16 XP or milestone? Award XP from defeated monsters after combat? [milestone, with an optional XP award]
- D17 Level-up HP: roll (logged) or the fixed average; player's choice? [player's choice; the app rolls]
- D18 Are multiclassing and feats allowed? [yes; 2024 makes feats core]
- D19 Area spells: roll damage once and apply half to creatures you mark as saved? Auto-roll monster saves once their save bonuses are known? [yes; auto-roll later]
- D20 Who runs level-ups: you on the DM screen (A3), later players on phones with your approval (A6)? [yes]

**A4–A6, phones:**
- D21 HP changes from phones: you only, players freely, or players with your one-tap approval? [approval for damage and healing; temp HP direct]
- D22 May party members see each other's full sheets, or only name, HP and conditions? [only name, HP and conditions, as the shared view shows today]
- D23 Do players roll physical dice, needing an "I rolled 14" entry next to digital rolls? [yes, both]
- D24 Roll visibility: public, DM-only, self; blind checks you request? [public and DM-only; blind on request; no self]
- D25 Moving tokens from phones: free (as today), own turn only, or within speed? [own tokens any time, with an "own turn only" switch]
- D26 One device per character, or two (phone and tablet)? [two, with a "new device" notice]
- D27 Is there a TV or second screen at the table? May anyone on the Wi-Fi open the spectator view? [yes, anyone on the LAN]
- D28 When a player aims a Fireball, preview it to the caster and you only, or also to the party and TV? [caster and you]
- D29 Once every player has a link, make the old shared page (/) read-only? [yes]
- D30 Will anyone ever join from outside your home? [no; if yes, Tailscale/WireGuard, never port forwarding]
- D31 Can the laptop get a fixed IP (DHCP reservation)? Do you want printable join cards per character? [yes; yes]

**Track B, campaigns:**
- D32 Which official adventures first, and how do you own each one: physical book, D&D Beyond, DMs Guild PDF, or a Roll20/Foundry/Fantasy Grounds purchase? This decides the import route. [must answer]
- D33 Confirm you are in Slovenia/the EU and that campaign folders stay private: never shared, never on a public cloud or git, player view on the LAN only. [must answer]
- D34 Layout `BASE/campaigns/<Campaign>/<Chapter>/<Encounter>/` next to map_library (which stays your generic library)? Must V1 open campaign encounters? [yes; V1 works unchanged]
- D35 Separate player-version maps without labels on the web view while you see the DM map, with Ghostscript as an optional dependency? [yes]
- D36 Read-aloud and notes: type your own text, or have V2 render the right page of your own PDF on demand (nothing copied into the pack)? [PDF page on demand, plus your own short notes]
- D37 Is it OK that V2 refuses copy-restricted or password-protected PDFs, even ones you bought? Those pages would go through the scan route. [yes; this keeps V2 clear of anti-circumvention rules]
- D38 AI stand-in maps at about $0.20–0.35 per map; may a photo of your own sketch be the layout reference? [yes; yes]
- D39 What to track per session (attendance, loot, quests, NPC attitudes, in-game calendar)? Handouts to everyone, or to individual players? [attendance, loot and quests; handouts to all, per player once phones exist]

## 10. Where the reports disagreed, and what this roadmap chose

1. **Character store location.** The leveling report proposed `<adventure_dir>/_characters/`, the campaign report `<Campaign>/party.json`, and the portrait report `characters/<id>/`. Chosen: one `BASE/_characters/<id>/`, because a per-adventure store would split the party between map_library and campaigns. `campaign.json` lists member ids.
2. **AI token file.** The portrait report proposed `player_sprites/<Character Name>.png`. Chosen: `player_sprites/pc_<slug>_<id4>.png` plus a gitignore rule, because player_sprites/ is tracked in a public repo and names repeat.
3. **Photo upload transport.** The player-views report proposed `POST /v2/upload`, the portrait report chunked WebSocket messages. Chosen: chunks of at most 12 KB on the seat's `/v2/ws` socket. They fit the 16 KB inbound frame limit, and the hand-written HTTP server needs no request-body parsing.
4. **Gemini API.** Chosen: `generateContent` with `"store": false`, verified for free with countTokens. Not the Interactions API, which stores requests for 55 days by default.
5. **Nano Banana (`gemini-2.5-flash-image`).** The campaign report listed it at $0.039 and it is still in today's model list, but Google's pricing page says it shuts down on 2026-10-02. Excluded.
6. **SRD version for shipped data and attribution.** Chosen: 5.2.1, the current version. The campaign report quoted the 5.2 text.
7. **Security fixes.** The XSS fix and the Origin/Host checks moved from the phones phase into A0. They are cheap and protect today's player view.

## 11. Key sources

**Rules and licensing:**
- SRD 5.2.1 (CC-BY-4.0): https://media.dndbeyond.com/compendium-images/srd/5.2/SRD_CC_v5.2.1.pdf and https://www.dndbeyond.com/srd
- SRD 5.1: https://media.wizards.com/2023/downloads/dnd/SRD_CC_v5.1.pdf
- 2014 → 2024 conversion guide: https://media.dndbeyond.com/compendium-images/srd/guide/converting-to-srd-5.2.1.pdf
- Datasets, pinned: 5e-bits/5e-srd-api `e6edf9a51fad`, open5e/open5e-api `91971c14227b`, foundryvtt/dnd5e `7bfb3f1c03e1`.

**Gemini:**
- Pricing and deprecations: https://ai.google.dev/gemini-api/docs/pricing
- Image generation: https://ai.google.dev/gemini-api/docs/image-generation
- Terms: https://ai.google.dev/gemini-api/terms
- 55-day retention: https://ai.google.dev/gemini-api/docs/usage-policies
- `store`: https://ai.google.dev/gemini-api/docs/logs-datasets
- Billing: https://ai.google.dev/gemini-api/docs/billing
- Prohibited use: https://policies.google.com/terms/generative-ai/use-policy

**Web platform:**
- Secure-context features: https://developer.mozilla.org/en-US/docs/Web/Security/Secure_Contexts/features_restricted_to_secure_contexts
- `capture` attribute: https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Attributes/capture
- OWASP WebSocket cheat sheet: https://cheatsheetseries.owasp.org/cheatsheets/WebSocket_Security_Cheat_Sheet.html
- RFC 6455: https://www.rfc-editor.org/rfc/rfc6455
- WebKit ITP: https://webkit.org/blog/10218/full-third-party-cookie-blocking-and-more/
- Chrome Local Network Access: https://developer.chrome.com/blog/local-network-access
- Foundry roll modes: https://foundryvtt.com/article/dice/

**Campaigns and law:**
- Fan Content Policy: https://company.wizards.com/en/legal/fancontentpolicy
- D&D Beyond terms: https://www.dndbeyond.com/en/terms-conditions
- ZASP Art. 50: https://zakonodaja.com/zakon/zasp/50-clen-privatno-in-drugo-lastno-reproduciranje
- CJEU C-435/12: https://ipcuria.eu/case?reference=C-435%2F12
- Metadata-only precedent: https://github.com/MrPrimate/ddb-meta-data

**Code checked (read-only):**
- V1: `core/character.py` (`new_character_sheet`), `ui/widgets/character_sheet.py` (the 11-key rebuild), `core/game_state.py` (`CreatureState.to_dict` and `from_dict`).
- Scanners: `scanner.py` and V2 `asset_scanner.gd` (both skip `_` folders and list player_sprites top level only).
- V2: `docs/ARCHITECTURE.md` §0, §9, §13; `web/player_client.html` L438/L451.
- `map_library/config.json` party rows.
- `git ls-files` and the GitHub API (repo is public).
