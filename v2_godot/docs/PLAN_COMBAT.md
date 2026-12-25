# Plan: undo, one roll window, correct character numbers

Written 2026-12-25 from the code and the nine characters in `_characters/`. Phase 1 is built (ARCHITECTURE §2a).

## Phase 1: global undo (done)

Today only some things can be undone, each in its own place: phone changes, the AI DM's creature changes, the last level.

- ↶ **Undo** and ↷ **Redo** in the top bar, Ctrl+Z / Ctrl+Shift+Z. The tooltip names the step ("Undo: Goblin 2 takes 9
  damage"); ⋯ "Undo back to…" lists the last steps.
- New `TableHistory` (src/core, owned by Session). One DM action is one step: an attack with its log line, damage and
  Unconscious condition goes back together, and so does a fireball on six creatures.
- Covers: HP, temp HP, conditions, buffs, moves, adding and removing creatures, areas, walls, cover, initiative and turns, what
  a turn has spent, spell slots, resources and Concentration (the character files).
- Does not cover: messages already read on a phone, narration already spoken, files such as maps and tokens.
- Undo puts back only what the step changed. If something changed it again since, that part stays and a toast says so.
  The log keeps the entry and adds "Undone: …".
- Phone and AI DM changes are steps in the same list; their own Undo buttons use it.
- Tests: every action kind there and back, the saved config and character files equal to before.

## Phase 2: one roll window

Built: the attack window in two steps, and a phone's attack opening in it for the DM to confirm (ARCHITECTURE §18.3). Still to do:
several attacks with their own targets, spells and areas in the same window (also those from phones), badges, only what a creature has.
Also asked: weapon swaps are free now; warn when the rules give no more (2024: one draw or stow per attack, plus one free object
interaction; 2014: one interaction a turn; a shield takes an action).

What is wrong now (`attack_dialog.gd`, `cast_spell_dialog.gd`, `resolve_spell_dialog.gd`):

- Three windows with three different ways to do the same thing.
- What to type differs: the number on the d20 for an attack, the total for a save, dice plus modifier for damage. The
  attack window has two damage fields ("their damage" and "Damage").
- A targeted spell takes no real dice at all: Cast rolls and applies at once.
- Resolve starts with the average damage filled in, so Apply without rolling deals the average. Attack's Apply rolls
  without showing the result first.
- Everything shows at once: damage before there is a hit, cover, count, mode, hints.
- An area spell needs a cast, a placement and then a right click to find Resolve.

The new window, used for attacks, spells and areas:

```
 Odile → Goblin 2                          [ Longsword ▾ ]
 ----------------------------------------------------------
 1  TO HIT     d20 + 5  against AC 15       Advantage ✎
    ( Game rolls | Dice on the table )      attack 1 of 2
    [ 🎲 Roll ]            or  number on the d20: [ 14 ]
               19  HIT
 ----------------------------------------------------------
 2  DAMAGE     1d8 + 3 slashing             (only after a hit)
    [x] Divine Smite 2d8 radiant (1st-level slot)
    [ 🎲 Roll ]            or  dice on the table: [ 6 ]
               9 slashing → 4   Goblin 2 resists
 ----------------------------------------------------------
            [ Cancel ]            [ Deal 4 to Goblin 2 ]
```

- One rule for real dice: type what the dice show, the game adds the bonuses. A save with an unknown bonus asks for it once.
- Game rolls or dice on the table is remembered separately for players and monsters (players: table, monsters: game).
- One main button at a time, and it says what it will do. Nothing is applied before its number is on the screen.
- Advantage, cover and range are worked out and shown as short tags; ✎ changes them.
- Several attacks go one after the other, each with its own target.
- Saves: the same window with one row per creature. "Roll the monsters" does all of them; players' rows wait for a number or
  their phone's roll.
- Spells: pick the spell and the slot, pick targets or place the area, and the roll window opens by itself.
  Rays and darts (Scorching Ray, Eldritch Blast, Magic Missile) are shared out over targets.
- Healing and spells without a roll use the same window with only the part they need.
- The phone's attack and spell sheets get the same two steps and words.
- **What a spell asks for is always visible**, as one badge on every row of the spell list, on the spell itself and in the
  roll window (table and phone):
  `DEX save · DC 15 · half on success` / `Spell attack +7 vs AC` / `Hits by itself` / `No roll`. The DC is the caster's own.
  In the roll window each target's row says what happens on a success and on a failure.
- **Only what the creature has.** Attacks and spells it can use now come first, with what is left ("2 slots", "1/day").
  Used up, not prepared or no action left: greyed out, with the reason. Everything else is behind one "Other…" entry for the
  DM's exceptions.
  - Characters: known and prepared spells, species and feat spells, weapons they carry.
  - Monsters: today Cast lists every SRD spell and asks the DM for a DC. The stat blocks already say it ("spell save DC 17,
    +9 to hit; At Will: …; 1/Day Each: …"; 36 in the 2014 rules and 49 in the 2024 rules), so that text is read into a spell
    list with its DC, attack bonus and uses. A monster without spells has no Cast entry.
  - Recharge and per-day attacks are counted: a used breath weapon stays grey until it recharges.
  - The AI DM gets the same list, so it cannot use what a creature does not have.
- Old dialogs go once their tests (attack, spells, monster resolve, 2D and 3D suites) are moved over.

## Phase 3: the numbers

### Checked and right

Ability scores, proficiency, skills, Expertise, Jack of All Trades, saves, HP per level, slots, save DC and spell attack, for
the nine characters as recorded.

### Found wrong or missing

| What | Where it shows |
|---|---|
| Class damage is not in any roll: Sneak Attack, Rage, Divine Smite, Divine Strike, Savage Attacker | Kestrel, Ozra, Odile, Katara |
| Eldritch invocations do nothing: Agonizing Blast should add CHA | John: 1d10 should be 1d10+2 |
| Fighting styles Archery and Great Weapon Fighting do nothing | any fighter, paladin, ranger |
| Weapon mastery shows for everybody and for every weapon, not only for those chosen | Harl, Velvet, John; Odile's shortbow |
| Nick makes the off-hand attack free without the mastery | John: should be a bonus action |
| Monk weapons use the weapon's die, not the Martial Arts die | monks |
| A Protector cleric gets no martial weapons, Thaumaturge and Magician no skill bonus | clerics, druids |
| Players' resistances are never applied (Rage, dwarf, dragonborn, tiefling) | Harl, Ozra, Velvet |
| Advantage from traits is missing: Danger Sense, Rage, Gnomish Cunning; halfling Luck too | Ozra, Rue, John, Bryony |
| Species skills and feats are never asked for: elf Keen Senses, human Skillful and Versatile | Katara, Kestrel, Odile |
| Species spells are missing: high elf, tiefling, gnome; the breath weapon too | Kestrel, Velvet, Rue, Ozra |
| Healing bonuses are missing: Disciple of Life | Harl |
| Aura of Protection covers only the paladin, not allies within 10 ft | paladins from level 6 |
| The Skilled feat gives no skills to pick | anyone who takes it |
| A spell cast at a player does not use their character file for the save, nor a monster's Magic Resistance | targeted spells |
| Cantrips and ray spells cannot be aimed from the Cast window | all casters |
| Armor is typed as one AC number, so Defense or new armor changes nothing | everyone with armor |

### How

1. `CombatTraits` (src/core/rules): one place that answers, for an attack, save, check or heal, which bonuses, extra dice,
   Advantage and resistances apply, each with its source. The roll window, the phones and the AI DM all ask it.
2. Automatic when the rule leaves no choice (Rage damage while raging, Agonizing Blast). A tick in the roll window when the
   player decides or it is once per turn (Sneak Attack, Smite), pre-ticked when its conditions hold.
3. Rage and Reckless Attack become switches on the token and the phone, spending the resource.
4. Armor and shield are picked from the SRD list; a typed AC still wins.
5. Level-up and the new-character wizard ask for the missing species and feat choices. Existing characters get a "Missing
   choices" line on the sheet instead of a silent change.
6. Every number on the sheet explains itself: "Stealth +7 = DEX 3 + Expertise 4".
7. Tests: a table of expected numbers per class at levels 1, 3, 5, 11 and 20 in both editions, checked against the SRD text,
   plus the nine characters as they should be.

Order: levels 1 to 5 of all twelve classes and the species first, since that is what the table plays; then 6 to 20.
Features that change no number stay as text.

## Phase 4: what the players see

Asked 2026-12-25. Phones and the TV page (`web/play/board.js`) draw a flat 2D map with tokens, spell areas and the DM's cover. They
do not get the 3D table, bright / dim / dark, fog or a character's own light and darkvision: on a dark map a phone shows every
uncovered part and the visible creatures there. The living map runs only on the old shared page, behind a setting.

1. **Light and sight:** the state sent to a phone holds the lighting and what its character sees (`Vision`); the rest is drawn dark, and
   creatures the character cannot see are not sent at all. The TV shows what the whole party sees.
2. **Living map and effects** on phones and the TV: the existing `living_map.js` on the new page, animated spell areas; a switch
   per device, off by default on phones (battery).
3. **3D for the TV:** a second window of the DM's app with the players' camera, without the HUD and without what they may not see. It
   uses the real 3D table; a browser would need a second renderer and all models sent to it. Phones stay 2D.
