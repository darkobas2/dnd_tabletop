"""Reads the class tables, the XP and multiclass tables, the class spell lists, the subclass spell tables and every
spell's header (level, school, classes, casting time, range, components, duration) and two facts of its text (a
consumed material, half damage on a successful save) straight from the official SRD PDFs.

`python3 srd_pdf.py --cache DIR --write` regenerates reference/<ruleset>.json; `--verify` compares the PDFs with the
committed files. Needs poppler's pdftotext. The importer tests check the generated rules data against these files.
"""

import argparse
import html
import json
import os
import re
import subprocess
import sys

import fetch
import pins
from common import casting_kind, slug
from spells import HALF_RE

HERE = os.path.dirname(os.path.abspath(__file__))
REF_DIR = os.path.join(HERE, "reference")

WORD_RE = re.compile(r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">([^<]*)</word>')
DASH = "—–-̶"
VALUE_RE = re.compile(r"^([%s]+|\+?\d+|\d+(st|nd|rd|th)|[dD]\d+|\d+d\d+|\+?\d+ ft\.?)$" % re.escape(DASH))
ORDINAL = {1: "1st", 2: "2nd", 3: "3rd"}

SLOTS9 = [(f"s{i}", str(i)) for i in range(1, 10)]
SLOTS9_ORD = [(f"s{i}", ORDINAL.get(i, f"{i}th")) for i in range(1, 10)]
SLOTS5 = SLOTS9[:5]
SLOTS5_ORD = SLOTS9_ORD[:5]
BASE = [("level", "Level"), ("prof", "Bonus")]
FEAT = [("features", "Features")]

# Columns of each class table, left to right: (key, word of the header line right above level 1).
SPECS = {
    "srd-5.2.1": {
        "level_format": "number",
        "spell_lists": (28, 106),
        "spell_pages": (107, 176),
        "classes": {
            "barbarian": (28, BASE + FEAT + [("rages", "Rages"), ("rage_damage", "Damage"), ("weapon_mastery", "Mastery")]),
            "bard": (31, BASE + FEAT + [("bardic_die", "Die"), ("cantrips", "Cantrips"), ("prepared", "Spells")] + SLOTS9),
            "cleric": (36, BASE + FEAT + [("channel_divinity", "Divinity"), ("cantrips", "Cantrips"), ("prepared", "Spells")] + SLOTS9),
            "druid": (41, BASE + FEAT + [("wild_shape", "Shape"), ("cantrips", "Cantrips"), ("prepared", "Spells")] + SLOTS9),
            "fighter": (47, BASE + FEAT + [("second_wind", "Wind"), ("weapon_mastery", "Mastery")]),
            "monk": (50, BASE + FEAT + [("martial_arts", "Arts"), ("focus", "Points"), ("unarmored_movement", "Movement")]),
            "paladin": (53, BASE + FEAT + [("channel_divinity", "Divinity"), ("prepared", "Spells")] + SLOTS5),
            "ranger": (58, BASE + FEAT + [("favored_enemy", "Enemy"), ("prepared", "Spells")] + SLOTS5),
            "rogue": (62, BASE + FEAT + [("sneak_attack", "Attack")]),
            "sorcerer": (65, BASE + FEAT + [("sorcery_points", "Points"), ("cantrips", "Cantrips"), ("prepared", "Spells")] + SLOTS9),
            "warlock": (71, BASE + FEAT + [("invocations", "Invocations"), ("cantrips", "Cantrips"), ("prepared", "Spells"),
                                         ("pact_slots", "Slots"), ("pact_level", "Level")]),
            "wizard": (77, BASE + FEAT + [("cantrips", "Cantrips"), ("prepared", "Spells")] + SLOTS9),
        },
    },
    "srd-5.1": {
        "level_format": "ordinal",
        "spell_lists": (105, 113),
        "spell_pages": (114, 194),
        "classes": {
            "barbarian": (8, BASE + FEAT + [("rages", "Rages"), ("rage_damage", "Damage")]),
            "bard": (11, BASE + FEAT + [("cantrips", "Known"), ("known", "Known")] + SLOTS9_ORD),
            "cleric": (15, BASE + FEAT + [("cantrips", "Known")] + SLOTS9_ORD),
            "druid": (19, BASE + FEAT + [("cantrips", "Known")] + SLOTS9_ORD),
            "fighter": (24, BASE + FEAT),
            "monk": (26, BASE + [("martial_arts", "Arts"), ("ki", "Ki Points"), ("unarmored_movement", "Movement")] + FEAT),
            "paladin": (30, BASE + FEAT + SLOTS5_ORD),
            "ranger": (35, BASE + FEAT + [("known", "Spells Known")] + SLOTS5_ORD),
            "rogue": (39, BASE + [("sneak_attack", "Attack")] + FEAT),
            "sorcerer": (42, BASE + [("sorcery_points", "Points")] + FEAT + [("cantrips", "Known"), ("known", "Known")] + SLOTS9_ORD),
            "warlock": (46, BASE + FEAT + [("cantrips", "Known"), ("known", "Known"), ("pact_slots", "Slots"),
                                         ("pact_level", "Level"), ("invocations", "Known")]),
            "wizard": (52, BASE + FEAT + [("cantrips", "Known")] + SLOTS9_ORD),
        },
    },
}


LANDS_2014 = ("Arctic", "Coast", "Desert", "Forest", "Grassland", "Mountain", "Swamp")
# Subclass spell table titles -> (subclass id, data key, land or None, rows are spell levels).
SUBCLASS_TABLES = {
    "srd-5.2.1": dict([("Life Domain Spells", ("life-domain", "spells", None, False)),
                       ("Oath of Devotion Spells", ("oath-of-devotion", "spells", None, False)),
                       ("Draconic Spells", ("draconic-sorcery", "spells", None, False)),
                       ("Fiend Spells", ("fiend-patron", "spells", None, False))]
                      + [(f"{land} Land", ("circle-of-the-land", "spell_lists", land.lower(), False))
                         for land in ("Arid", "Polar", "Temperate", "Tropical")]),
    "srd-5.1": dict([("Life Domain Spells", ("life-domain", "spells", None, False)),
                     ("Oath of Devotion Spells", ("oath-of-devotion", "spells", None, False)),
                     ("Fiend Expanded Spells", ("the-fiend", "expanded_spells", None, True))]
                    + [(land, ("circle-of-the-land", "spell_lists", land.lower(), False)) for land in LANDS_2014]),
}
CLASS_PAGES = {"srd-5.2.1": (28, 80), "srd-5.1": (8, 60)}


class Word:
    __slots__ = ("x0", "x1", "y", "text")

    def __init__(self, x0, x1, y, text):
        self.x0, self.x1, self.y, self.text = x0, x1, y, text

    @property
    def xc(self):
        return (self.x0 + self.x1) / 2


def page_words(pdf, page):
    out = subprocess.run(["pdftotext", "-bbox", "-f", str(page), "-l", str(page), pdf, "-"],
                         capture_output=True, text=True, check=True).stdout
    words = []
    for m in WORD_RE.finditer(out):
        x0, y0, x1, y1 = (float(v) for v in m.group(1, 2, 3, 4))
        text = re.sub(r"\s+", " ", html.unescape(m.group(5))).strip()
        if text:
            words.append(Word(x0, x1, (y0 + y1) / 2, text))
    return words


def page_count(pdf):
    out = subprocess.run(["pdfinfo", pdf], capture_output=True, text=True, check=True).stdout
    return int(re.search(r"^Pages:\s+(\d+)", out, re.M).group(1))


def level_label(fmt, n):
    return str(n) if fmt == "number" else ORDINAL.get(n, f"{n}th")


def normalize_value(text):
    t = text.strip()
    if not t or all(c in DASH for c in t):
        return 0
    m = re.match(r"^\+?(\d+)( ft\.?)?$", t)
    if m:
        return int(m.group(1))
    m = re.match(r"^(\d+)(st|nd|rd|th)$", t)
    if m:
        return int(m.group(1))
    m = re.match(r"^[dD](\d+)$", t)
    if m:
        return f"d{m.group(1)}"
    m = re.match(r"^(\d+)d(\d+)$", t)
    if m:
        return f"{m.group(1)}d{m.group(2)}"
    if t == "Unlimited":
        return -1
    return t


def _row_starts(words, fmt, anchor):
    """Level-cell words 1..20: below the header, then (2014 layout) continued at the top of the next text column."""
    rows = {}
    for n in range(1, 21):
        label = level_label(fmt, n)
        prev = rows.get(n - 1)
        cands = [w for w in words if w.text == label and _starts_row(words, w)]
        same_col = [w for w in cands if prev is not None and abs(w.xc - prev.xc) < 14 and w.y > prev.y + 3]
        if n == 1:
            same_col = [w for w in cands if abs(w.xc - anchor.xc) < 14 and w.y > anchor.y]
        other_col = [w for w in cands if prev is not None and w.x0 > prev.x1 + 100]
        pick = same_col or other_col
        if not pick:
            raise ValueError(f"row {n} not found")
        rows[n] = min(pick, key=lambda w: w.y)
    return rows


def _starts_row(words, w):
    """A level cell is followed on its line by the proficiency bonus (+N)."""
    right = [v for v in words if abs(v.y - w.y) <= 3 and v.x0 > w.x1]
    return bool(right) and re.match(r"^\+\d$", min(right, key=lambda v: v.x0).text) is not None


def _find_header(words, spec, fmt):
    """Anchor words for the spec, taken from the header line right above level 1."""
    firsts = [w for w in words if w.text == level_label(fmt, 1)]
    for first in sorted(firsts, key=lambda w: w.y):
        line = sorted((w for w in words if 3 < first.y - w.y < 19), key=lambda w: w.x0)
        anchors = []
        pos = 0
        for key, word in spec:
            pat = re.compile(r"(^|\s)" + re.escape(word) + r"($|\s)")
            while pos < len(line) and not pat.search(line[pos].text):
                pos += 1
            if pos == len(line):
                break
            anchors.append((key, line[pos]))
            pos += 1
        if len(anchors) == len(spec) and abs(anchors[0][1].xc - first.xc) < 14:
            return [(k, _phrase(line, a, {id(b) for _, b in anchors})) for k, a in anchors]
    raise ValueError("header not found")


def _phrase(line, word, taken):
    """The header word widened over adjacent words of the same caption ("Class Features", "Sneak Attack")."""
    x0, x1 = word.x0, word.x1
    i = line.index(word)
    j = i - 1
    while j >= 0 and id(line[j]) not in taken and x0 - line[j].x1 < 5:
        x0 = line[j].x0
        j -= 1
    j = i + 1
    while j < len(line) and id(line[j]) not in taken and line[j].x0 - x1 < 5:
        x1 = line[j].x1
        j += 1
    return Word(x0, x1, word.y, word.text)


def extract_class_table(words, spec, fmt):
    anchors = _find_header(words, spec, fmt)
    keys = [k for k, _ in anchors]
    level_anchor = anchors[0][1]
    rows = _row_starts(words, fmt, level_anchor)
    value_cols = [(k, a) for k, a in anchors if k not in ("level", "prof", "features")]
    fi = keys.index("features")
    feat_anchor = anchors[fi][1]
    feat_left = anchors[fi - 1][1].x1 + 2
    feat_right = anchors[fi + 1][1].x0 - 2 if fi + 1 < len(anchors) else 612.0
    right_edge = max(a.x1 for _, a in anchors) + 12
    # Half the distance to the neighbouring value column: farther words are not this column's.
    reach = {}
    for i, (k, a) in enumerate(value_cols):
        gaps = [abs(a.xc - b.xc) for j, (_, b) in enumerate(value_cols) if j != i]
        reach[k] = max(9.0, min(gaps) * 0.6) if gaps else 20.0
    parsed = {}
    feat_extent = {}
    feat_start = {}
    for n in range(1, 21):
        start = rows[n]
        dx = round(start.xc - level_anchor.xc)
        fl, fr = feat_left + dx, min(feat_right + dx, 612.0)
        row = {"features": []}
        line = sorted((w for w in words if abs(w.y - start.y) <= 4.5 and level_anchor.x0 - 6 + dx <= w.x0 <= right_edge + dx),
                      key=lambda w: w.x0)
        for w in line:
            if w is start:
                continue
            if "prof" not in row and re.match(r"^\+\d$", w.text) and w.x0 < fl:
                row["prof"] = normalize_value(w.text)
                continue
            is_value = VALUE_RE.match(w.text) or w.text in ("ft.", "Unlimited")
            # A lone dash at the start of the features column means "no feature at this level".
            no_feature = is_value and fl <= w.x0 < feat_anchor.x0 + 12 + dx
            if value_cols and is_value and not no_feature:
                best = min(value_cols, key=lambda kv: abs(kv[1].xc + dx - w.xc))
                if abs(best[1].xc + dx - w.xc) <= reach[best[0]] + (10 if w.text == "Unlimited" else 0):
                    if w.text == "ft.":
                        continue
                    if best[0] in row:
                        raise ValueError(f"level {n}: two values for {best[0]}")
                    row[best[0]] = normalize_value(w.text)
                    continue
            if fl <= w.x0 < fr:
                row["features"].append(w)
                feat_extent[dx] = max(feat_extent.get(dx, fl + 40), w.x1)
                feat_start[dx] = min(feat_start.get(dx, w.x0), w.x0)
        parsed[n] = (start, dx, fl, fr, row)
    out = {}
    for n in range(1, 21):
        start, dx, fl, fr, row = parsed[n]
        nxt = parsed.get(n + 1)
        y_next = nxt[0].y if nxt is not None and nxt[1] == dx else start.y + 18
        max_x1 = feat_extent.get(dx, fr) + 8
        cont = [w for w in words if start.y + 4.5 < w.y < y_next - 4.5 and fl <= w.x0 and w.x1 <= max_x1]
        by_line = {}
        for w in cont:
            by_line.setdefault(round(w.y), []).append(w)
        for y in sorted(by_line):
            ws = sorted(by_line[y], key=lambda w: w.x0)
            left = feat_start.get(dx, fl + 19) + 6
            if ws[0].x0 <= left and not any(VALUE_RE.match(w.text) and w.x0 > left for w in ws):
                row["features"].extend(ws)
        text = " ".join(w.text for w in row["features"])
        text = text.replace("\u00ad", "").replace("\u2010", "-").replace("\u2011", "-").replace("\u02bc", "\u2019")
        text = re.sub(r"-+", "-", re.sub(r"(\w)- (\w)", r"\1\2", text)).strip()
        row["features"] = "" if not text or all(c in DASH + " " for c in text) else text
        missing = [k for k in ["prof"] + [k for k, _ in value_cols] if k not in row]
        if missing:
            raise ValueError(f"level {n}: no value for {missing}")
        out[str(n)] = row
    return out


def _find_page(pdf, pattern, first=1, last=None):
    last = last or page_count(pdf)
    for p in range(first, last + 1):
        text = subprocess.run(["pdftotext", "-layout", "-f", str(p), "-l", str(p), pdf, "-"],
                              capture_output=True, text=True, check=True).stdout
        if re.search(pattern, text.replace("\t", " ")):
            return p
    raise ValueError(f"no page matches {pattern}")


def extract_multiclass_slots(pdf, fmt, page):
    words = page_words(pdf, page)
    head_words = ["1", "2", "3", "4", "5", "6", "7", "8", "9"] if fmt == "number" else [ORDINAL.get(i, f"{i}th") for i in range(1, 10)]
    lvl = [w for w in words if w.text in ("Level", "Lvl.")]
    for anchor in lvl:
        line = sorted((w for w in words if abs(w.y - anchor.y) < 3 and w.x0 > anchor.x0), key=lambda w: w.x0)
        cols = []
        for hw in head_words:
            m = next((w for w in line if w.text == hw and (not cols or w.x0 > cols[-1].x0)), None)
            if m is None:
                break
            cols.append(m)
        if len(cols) != 9:
            continue
        table = []
        prev_y = anchor.y
        for n in range(1, 21):
            label = level_label(fmt, n)
            start = min((w for w in words if w.text == label and abs(w.xc - anchor.xc) < 14 and w.y > prev_y + 3),
                        key=lambda w: w.y, default=None)
            if start is None:
                break
            prev_y = start.y
            vals = []
            for c in cols:
                w = min((w for w in words if abs(w.y - start.y) <= 4.5 and VALUE_RE.match(w.text)),
                        key=lambda w: abs(w.xc - c.xc))
                vals.append(normalize_value(w.text) if abs(w.xc - c.xc) < 9 else None)
            if None in vals:
                break
            table.append(vals)
        if len(table) == 20:
            return table
    raise ValueError("multiclass table not found")


def extract_advancement(pdf, page):
    """XP needed and proficiency bonus per level (Character Advancement table; may continue on the next page)."""
    found = {}
    for p in (page, page + 1):
        words = page_words(pdf, p)
        for w in words:
            if not re.match(r"^\d{1,2}$", w.text) or not 1 <= int(w.text) <= 20 or int(w.text) in found:
                continue
            line = sorted((v for v in words if abs(v.y - w.y) <= 3), key=lambda v: v.x0)
            i = line.index(w)
            near = [v.text for v in line[max(0, i - 1):i + 3]]
            # 2014: XP, Level, Bonus; 2024: Level, XP, Bonus.
            if i > 0 and len(near) >= 3 and re.match(r"^[\d,]+$", near[0]) and re.match(r"^\+\d$", near[2]):
                found[int(w.text)] = (int(near[0].replace(",", "")), int(near[2][1:]))
            elif i + 2 < len(line) and re.match(r"^[\d,]+$", line[i + 1].text) and re.match(r"^\+\d$", line[i + 2].text):
                found[int(w.text)] = (int(line[i + 1].text.replace(",", "")), int(line[i + 2].text[1:]))
    if sorted(found) != list(range(1, 21)):
        raise ValueError(f"advancement rows missing: {sorted(set(range(1, 21)) - set(found))}")
    return {"xp": [found[n][0] for n in range(1, 21)], "proficiency_bonus": [found[n][1] for n in range(1, 21)]}


SCHOOLS = ("Abjuration", "Conjuration", "Divination", "Enchantment", "Evocation", "Illusion", "Necromancy",
           "Transmutation")
CLASS_NAMES = ("Barbarian", "Bard", "Cleric", "Druid", "Fighter", "Monk", "Paladin", "Ranger", "Rogue", "Sorcerer",
               "Warlock", "Wizard")


def _column_lines(words, gutter=306.0):
    """Text lines in reading order: the left column top to bottom, then the right column."""
    out = []
    for left in (True, False):
        col = [w for w in words if (w.x0 < gutter) == left and w.y < 745]
        by_y = {}
        for w in sorted(col, key=lambda w: w.y):
            key = next((k for k in by_y if abs(k - w.y) <= 2.5), w.y)
            by_y.setdefault(key, []).append(w)
        for y in sorted(by_y):
            out.append(sorted(by_y[y], key=lambda w: w.x0))
    return out


def extract_subclass_spells(pdf, ruleset):
    """{subclass id: {data key: {class level: [spell ids]}}} ("spell_lists": per land) from the subclass spell tables;
    a table by spell level (2014 Fiend) is keyed by the warlock level that reaches it."""
    titles = SUBCLASS_TABLES[ruleset]
    row_re = re.compile(r"^(\d+)(st|nd|rd|th)$" if SPECS[ruleset]["level_format"] == "ordinal" else r"^(\d+)$")
    lines = []
    first, last = CLASS_PAGES[ruleset]
    for p in range(first, last + 1):
        lines.extend(_column_lines(page_words(pdf, p)))
    texts = [_clean(" ".join(w.text for w in line)) for line in lines]
    out = {}
    for i, title in enumerate(texts):
        if title not in titles:
            continue
        j = i + 1
        while j < min(len(lines), i + 4) and not row_re.match(lines[j][0].text):
            j += 1
        if j >= len(lines) or not row_re.match(lines[j][0].text) or not any("Spells" in t for t in texts[i + 1:j]):
            continue
        rows = []  # [level, spells text, x of the spells column]
        while j < len(lines):
            m = row_re.match(lines[j][0].text)
            if m and len(lines[j]) > 1:
                rows.append([int(m.group(1)), _clean(" ".join(w.text for w in lines[j][1:])), lines[j][1].x0])
            elif rows and abs(lines[j][0].x0 - rows[-1][2]) < 8:
                rows[-1][1] += " " + texts[j]  # a wrapped row continues in the spells column
            else:
                break
            j += 1
        sid, key, land, by_spell_level = titles[title]
        table = {str(2 * lv - 1 if by_spell_level else lv): [slug(n.replace("\u2019", "'")) for n in re.split(r",\s*", names) if n]
                 for lv, names, _x in rows}
        dest = out.setdefault(sid, {})
        if land:
            dest.setdefault(key, {})[land] = table
        else:
            dest[key] = table
    found = sum(len(v.get("spell_lists", {})) or 1 for v in out.values())
    if found != len(titles):
        raise ValueError(f"{ruleset}: {found} of {len(titles)} subclass spell tables found")
    return out


def extract_spell_lists_2024(pdf, first, last):
    """{class: {name: {level, school, flags}}} from the "<Class> Spell List" tables."""
    lists = {}
    cls = level = None
    for p in range(first, last + 1):
        for line in _column_lines(page_words(pdf, p)):
            text = " ".join(w.text for w in line)
            m = re.match(r"^(\w+) Spell List$", text)
            if m and m.group(1) in CLASS_NAMES:
                cls, level = m.group(1).lower(), None
                lists.setdefault(cls, {})
                continue
            if cls is None:
                continue
            m = re.match(r"^Cantrips \(Level 0 (\w+) Spells\)$", text) or re.match(r"^Level (\d) (\w+) Spells$", text)
            if m:
                level = 0 if text.startswith("Cantrips") else int(m.group(1))
                continue
            if re.match(r"^(\w+) Subclass:", text) or text in ("Spell Descriptions",):
                cls = level = None
                continue
            si = next((i for i in range(len(line) - 1, 0, -1) if line[i].text in SCHOOLS), None)
            if level is None or si is None:
                continue
            name = " ".join(w.text for w in line[:si])
            special = " ".join(w.text for w in line[si + 1:])
            flags = sorted(f for f in re.findall(r"\b([CRM])\b", special))
            lists[cls][name] = {"level": level, "school": line[si].text.lower(), "flags": flags}
    return lists


def extract_spell_lists_2014(pdf, first, last):
    """{class: {name: level}} from the "Spell Lists" chapter."""
    lists = {}
    cls = level = None
    started = False
    for p in range(first, last + 1):
        for line in _column_lines(page_words(pdf, p)):
            text = _clean(" ".join(w.text for w in line))
            if text == "Spell Lists":
                started = True
                continue
            if not started or not text or text.startswith("System Reference Document"):
                continue
            m = re.match(r"^(\w+) Spells$", text)
            if m and m.group(1) in CLASS_NAMES:
                cls, level = m.group(1).lower(), None
                lists.setdefault(cls, {})
                continue
            if text == "Spell Descriptions":
                return lists
            if text.startswith("Cantrips (0 Level)"):
                level = 0
                continue
            m = re.match(r"^(\d)(st|nd|rd|th) Level$", text)
            if m:
                level = int(m.group(1))
                continue
            if cls and level is not None:
                lists[cls][text] = level
    return lists


# spells.HALF_RE with up to three words in between: a run-in heading on the same line ("Using a Higher-Level Spell
# Slot.", "Spell Glyph.") comes out word by word inside the sentence.
_GAP = r"(?:\s+\S+){0,3}?\s+"
HALF_PDF_RE = re.compile("|".join(_GAP.join(p.split()) for p in HALF_RE.pattern.split("|")), re.I)
FIELD_RE = re.compile(r"^(Casting Time|Range|Components|Duration):\s*(.*)$")
HEAD_2024 = [re.compile(r"^Level (\d) (\w+) \((.+)$"), re.compile(r"^(\w+) Cantrip \((.+)$")]
HEAD_2014 = [re.compile(r"^(\d)(?:st|nd|rd|th)-level (\w+)( \(ritual\))?$"), re.compile(r"^(\w+) cantrip$")]


LABELS = {"Casting Time:": "casting_time", "Range:": "range", "Components:": "components", "Duration:": "duration"}


def _labels_in(line):
    """(key, index of the first value word, x where the label ends) for each field label on a line of words."""
    out = []
    for i, w in enumerate(line):
        two = (w.text + " " + line[i + 1].text) if i + 1 < len(line) else ""
        if two == "Casting Time:":
            out.append(("casting_time", i + 2, line[i + 1].x1))
        elif w.text in ("Range:", "Components:", "Duration:"):
            out.append((LABELS[w.text], i + 1, w.x1))
    return out


def _read_fields(block):
    """Field values from the lines (lists of words) under a spell header; a value may sit a line below its label."""
    fields = {}
    used = set()
    for li, line in enumerate(block):
        labels = _labels_in(line)
        for n, (key, vi, lx) in enumerate(labels):
            if key in fields:
                continue
            stop = labels[n + 1][1] - (2 if labels[n + 1][0] == "casting_time" else 1) if n + 1 < len(labels) else len(line)
            vals = [w for w in line[vi:stop] if id(w) not in used]
            value_line = li
            if not vals or vals[0].x0 > lx + 8:
                vals = []
                if li + 1 < len(block):
                    nxt = block[li + 1]
                    first = next((w for w in nxt if lx - 4 <= w.x0 <= lx + 8 and id(w) not in used), None)
                    if first is not None:
                        fi = nxt.index(first)
                        later = [x for x in _labels_in(nxt) if x[1] > fi]
                        nstop = later[0][1] - (2 if later[0][0] == "casting_time" else 1) if later else len(nxt)
                        vals = nxt[fi:nstop]
                        value_line = li + 1
            for w in vals:
                used.add(id(w))
            value = " ".join(w.text for w in vals)
            # Wrapped values (long casting times, material lists) continue at the column's left edge.
            k = value_line + 1
            left = line[0].x0
            while key in ("casting_time", "components") and k < len(block):
                nxt = block[k]
                if _labels_in(nxt) or abs(nxt[0].x0 - left) > 12:
                    break
                if key == "components" and value.count("(") <= value.count(")"):
                    break
                if key == "casting_time" and not value.endswith(("-", ",")) and not re.match(r"^[a-z]", nxt[0].text):
                    break
                value += ("" if value.endswith("-") else " ") + " ".join(w.text for w in nxt)
                k += 1
            fields[key] = re.sub(r"(\w)- (\w)", r"\1\2", value).strip()
    return fields


def _clean(text):
    text = text.replace("\u00ad", "").replace("\u2010", "-").replace("\u2011", "-")
    return re.sub(r"-{2,}", "-", text).strip()


def _is_head(text, edition):
    heads = HEAD_2024 if edition == "2024" else HEAD_2014
    return any(h.match(text) for h in heads)


def extract_spell_blocks(pdf, first, last, edition):
    """{name: {level, school, classes (2024) | ritual (2014), casting_time, range, components, duration}}."""
    lines = []
    for p in range(first, last + 1):
        for line in _column_lines(page_words(pdf, p)):
            for w in line:
                w.text = _clean(w.text)
            line = [w for w in line if w.text]
            text = " ".join(w.text for w in line)
            if text and not text.startswith("System Reference Document") and not re.match(r"^\d+ System Reference", text):
                lines.append(line)
    texts = [" ".join(w.text for w in line) for line in lines]
    spells = {}
    i = 0
    while i < len(lines):
        text = texts[i]
        if not _is_head(text, edition) or i == 0:
            i += 1
            continue
        if edition == "2024":
            m, m2 = HEAD_2024[0].match(text), HEAD_2024[1].match(text)
            tail = m.group(3) if m else m2.group(2)
            j = i
            while not tail.rstrip().endswith(")") and j < i + 2:
                j += 1
                tail += " " + texts[j]
            rec = {"level": int(m.group(1)) if m else 0, "school": (m.group(2) if m else m2.group(1)).lower(),
                   "classes": sorted(c.strip().lower() for c in tail.rstrip()[:-1].split(","))}
        else:
            m, m2 = HEAD_2014[0].match(text), HEAD_2014[1].match(text)
            rec = {"level": int(m.group(1)) if m else 0, "school": (m.group(2) if m else m2.group(1)).lower(),
                   "ritual": bool(m and m.group(3))}
            j = i
        # Drop caps come out as separate letters: "A cid S plash".
        name = re.sub(r"\b([A-Z]) (?=[a-z])", r"\1", texts[i - 1]).replace("\u2019", "'")
        k = j + 1
        while k < len(lines) and k < j + 90 and not _is_head(texts[k], edition):
            k += 1
        block = lines[j + 1:k]
        if edition == "2024":
            rec.update(_read_fields(block))
        else:
            rec.update(_read_fields_text([texts[x] for x in range(j + 1, k)]))
        body = re.sub(r"(\w)- (\w)", r"\1\2", " ".join(texts[x] for x in range(j + 1, k)))
        rec["half"] = bool(HALF_PDF_RE.search(body))
        spells[name] = rec
        i = max(k - 1, i + 1)
    return spells


def _read_fields_text(block):
    fields = {}
    n = 0
    while n < len(block) and "duration" not in fields:
        fm = FIELD_RE.match(block[n])
        n += 1
        if not fm:
            continue
        key = LABELS[fm.group(1) + ":"]
        value = fm.group(2).strip()
        if key == "components":
            while value.count("(") > value.count(")") and n < len(block):
                value += ("" if value.endswith("-") else " ") + block[n]
                n += 1
        elif key == "casting_time":
            while n < len(block) and not FIELD_RE.match(block[n]) and re.match(r"^[a-z]", block[n]):
                value += " " + block[n]
                n += 1
        fields[key] = re.sub(r"(\w)- (\w)", r"\1\2", value).strip()
    return fields


def components_of(text):
    m = re.match(r"^([VSM](?:\s*,\s*[VSM])*)", text.strip())
    return [c.strip() for c in m.group(1).split(",")] if m else []


def normalize_spell(rec, edition):
    out = {"level": rec["level"], "school": rec["school"]}
    if "classes" in rec:
        out["classes"] = rec["classes"]
    ct = rec.get("casting_time", "")
    out["ritual"] = rec["ritual"] if edition == "2014" else "Ritual" in ct
    if ct:
        out["casting"] = casting_kind(ct)
    if rec.get("range"):
        out["range"] = rec["range"]
    comps = components_of(rec.get("components", ""))
    if comps:
        out["components"] = comps
    if re.search(r"\bconsume", rec.get("components", ""), re.I):
        out["consumed"] = True
    if rec.get("half"):
        out["half"] = True
    dur = rec.get("duration", "")
    if dur:
        out["duration"] = dur.rstrip(".")
        out["concentration"] = dur.lower().startswith("concentration")
    return out


def extract(ruleset, pdf):
    spec = SPECS[ruleset]
    fmt = spec["level_format"]
    edition = "2024" if fmt == "number" else "2014"
    classes = {}
    for cid, (page, cols) in spec["classes"].items():
        try:
            classes[cid] = {"page": page, "columns": [k for k, _ in cols if k not in ("level", "features")],
                            "rows": extract_class_table(page_words(pdf, page), cols, fmt)}
        except ValueError as e:
            raise ValueError(f"{ruleset} {cid} (page {page}): {e}") from e
    mc_page = _find_page(pdf, r"Multiclass\s+Spellcaster:", 20, 80)
    adv_page = _find_page(pdf, r"Experience\s+Points\s+Level\s+Proficiency\s+Bonus|Experience\s+Points\s+Level\s+Bonus", 15, 80) \
        if edition == "2014" else _find_page(pdf, r"Character Advancement", 15, 30)
    blocks = extract_spell_blocks(pdf, *spec["spell_pages"], edition)
    spells = {name: normalize_spell(rec, edition) for name, rec in sorted(blocks.items())}
    if edition == "2014":
        lists = extract_spell_lists_2014(pdf, *spec["spell_lists"])
        by_lower = {n.lower(): n for n in spells}
        for cls, names in lists.items():
            for n in names:
                key = by_lower.get(n.replace("\u2019", "'").lower())
                if key is None:
                    raise ValueError(f"{ruleset}: spell list entry {n!r} has no description")
                spells[key].setdefault("classes", []).append(cls)
        for rec in spells.values():
            rec["classes"] = sorted(rec.get("classes", []))
        spell_lists = {c: sorted(n.replace("\u2019", "'") for n in v) for c, v in sorted(lists.items())}
    else:
        lists = extract_spell_lists_2024(pdf, *spec["spell_lists"])
        spell_lists = {c: sorted(n.replace("\u2019", "'") for n in v) for c, v in sorted(lists.items())}
    pin = pins.SRD_PDFS[ruleset]
    return {
        "ruleset": ruleset,
        "source": {"url": pin["url"], "sha256": pin["sha256"]},
        "attribution": pin["attribution"],
        "changes": "Tables, spell headers and facts of the spell text read from the SRD PDF and reformatted into JSON "
                   "for the importer tests.",
        "advancement": extract_advancement(pdf, adv_page),
        "multiclass_slots": extract_multiclass_slots(pdf, fmt, mc_page),
        "classes": classes,
        "subclass_spells": extract_subclass_spells(pdf, ruleset),
        "spell_lists": spell_lists,
        "spells": spells,
    }


def ref_path(ruleset):
    return os.path.join(REF_DIR, ruleset + ".json")


def dump(data):
    """Readable but compact: one table row, spell or list per line."""
    def one(v):
        return json.dumps(v, ensure_ascii=False, separators=(",", ":"))
    out = ["{"]
    keys = list(data)
    for i, k in enumerate(keys):
        v = data[k]
        end = "," if i < len(keys) - 1 else ""
        if k == "classes":
            out.append(f' "classes": {{')
            cids = list(v)
            for j, cid in enumerate(cids):
                c = v[cid]
                out.append(f'  "{cid}": {{"page": {c["page"]}, "columns": {one(c["columns"])}, "rows": {{')
                rows = list(c["rows"].items())
                for r, (lvl, row) in enumerate(rows):
                    out.append(f'   "{lvl}": {one(row)}' + ("," if r < len(rows) - 1 else ""))
                out.append("  }}" + ("," if j < len(cids) - 1 else ""))
            out.append(" }" + end)
        elif k in ("spells", "spell_lists", "subclass_spells"):
            out.append(f' "{k}": {{')
            items = list(v.items())
            for j, (name, rec) in enumerate(items):
                out.append(f'  {one(name)}: {one(rec)}' + ("," if j < len(items) - 1 else ""))
            out.append(" }" + end)
        elif k == "multiclass_slots":
            out.append(f' "{k}": [')
            for j, row in enumerate(v):
                out.append("  " + one(row) + ("," if j < len(v) - 1 else ""))
            out.append(" ]" + end)
        else:
            out.append(f' "{k}": {one(v)}{end}')
    out.append("}")
    return "\n".join(out) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", required=True, help="download folder outside the repository")
    ap.add_argument("--write", action="store_true", help="write reference/<ruleset>.json")
    ap.add_argument("--verify", action="store_true", help="compare the PDFs with the committed reference files")
    ap.add_argument("--keep", action="store_true", help="keep the downloaded PDFs")
    args = ap.parse_args(argv)
    bad = 0
    for ruleset in pins.SRD_PDFS:
        pdf = fetch.fetch_pdf(args.cache, ruleset)
        data = extract(ruleset, pdf)
        if not args.keep:
            os.remove(pdf)
        if args.write:
            os.makedirs(REF_DIR, exist_ok=True)
            with open(ref_path(ruleset), "w", encoding="utf-8") as f:
                f.write(dump(data))
            print(f"wrote {ref_path(ruleset)}")
        if args.verify:
            with open(ref_path(ruleset), encoding="utf-8") as f:
                same = json.load(f) == json.loads(dump(data))
            print(f"{ruleset}: {'matches' if same else 'DIFFERS FROM'} the PDF")
            bad += 0 if same else 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
