"""Reads every monster stat block of the official SRD PDFs: the header numbers and each trait or action with its text.
pdftohtml -xml keeps the bold and italic runs that mark labels and entry names.

`python3 monsters_pdf.py --cache DIR --write | --verify` writes or checks reference/<ruleset>.monsters.json (the numbers,
and per entry its name, the numbers in its text and a hash of the text), which the importer tests use without the PDFs.
"""

import argparse
import hashlib
import html
import json
import os
import re
import subprocess
import sys

import fetch
import pins
from common import SKILLS

HERE = os.path.dirname(os.path.abspath(__file__))
REF_DIR = os.path.join(HERE, "reference")

# (first page, last page, header only): the monster chapters, and the Giant Fly of the Figurine of Wondrous Power.
PAGES = {"srd-5.2.1": [(222, 222, True), (258, 364, False)], "srd-5.1": [(261, 403, False)]}
# Body text size in pdftohtml's units; smaller lines are sidebars and tables (variant swarms, dragon colours).
BODY_SIZE = {"2024": 14, "2014": 15}
# The 2014 appendices describe some creatures next to their stat blocks in the book's prose font.
PROSE_FONTS = {"Cambria"}
ABILITIES = ["STR", "DEX", "CON", "INT", "WIS", "CHA"]
SIZE_RE = re.compile(r"^(Tiny|Small|Medium|Large|Huge|Gargantuan)(?: or (Tiny|Small|Medium|Large))? (.+?), (.+)$")
SECTIONS = {"Traits": "traits", "Actions": "actions", "Bonus Actions": "bonus_actions", "Reactions": "reactions",
            "Legendary Actions": "legendary_actions"}
LABELS = {
    "2024": ["AC", "Initiative", "HP", "Speed", "Skills", "Gear", "Vulnerabilities", "Resistances", "Immunities",
             "Senses", "Languages", "CR"],
    "2014": ["Armor Class", "Hit Points", "Speed", "Saving Throws", "Skills", "Damage Vulnerabilities",
             "Damage Resistances", "Damage Resistance", "Damage Immunities", "Condition Immunities", "Senses",
             "Languages", "Challenge"],
}
ALIASES = {"Damage Resistance": "Damage Resistances"}
# Lines of a list inside an entry: spell lists ("At Will:", "1st level (4 slots):") and d8 tables ("1–4.").
LIST_ROW_RE = re.compile(r"^(At [Ww]ill:|\d+/[Dd]ay(?: [Ee]ach)?:|Cantrips \(at will\):|\d+(?:st|nd|rd|th) level \(|"
                         r"\d+(?:[\u2013-]\d+)?\. )")
TEXT_RE = re.compile(r'<text top="(\d+)" left="(\d+)" width="(\d+)" height="(\d+)" font="(\d+)">(.*?)</text>', re.S)
FONT_RE = re.compile(r'<fontspec id="(\d+)" size="(\d+)" family="([^"]+)" color="([^"]+)"/>')
PAGE_RE = re.compile(r'<page number="(\d+)"[^>]*height="(\d+)" width="(\d+)">')
MINUS = "\u2212\u2013"
DASHES = "\u2010\u2011\u2012\u2013\u2014\u2212\u00ad-"
SKILL_NAMES = {name.lower(): sid for sid, name, _ in SKILLS}
SAVE_NAMES = {a.lower(): a for a in ABILITIES}


def clean(text):
    """PDF text: soft hyphens dropped, hyphen variants and no-break spaces normalized, runs of spaces squashed."""
    t = text.replace("\u00ad", "").replace("\u2010", "-").replace("\u2011", "-").replace("\u00a0", " ")
    t = re.sub(r"-{2,}", "-", t)
    return re.sub(r"\s+", " ", t).strip()


class Line:
    __slots__ = ("page", "col", "top", "runs", "size", "text", "indent", "font")

    def __init__(self, page, col, top, runs, size, font=""):
        self.page, self.col, self.top, self.runs, self.size, self.font = page, col, top, runs, size, font
        raw = "".join(t for t, _b, _i in runs)
        self.text = clean(raw)
        # An indented first line (a new paragraph) starts with spaces in pdftohtml's text.
        self.indent = raw[:1] in (" ", "\u00a0")

    def first_run(self):
        return next(((t, b, i) for t, b, i in self.runs if t.strip()), ("", False, False))

    def bold_prefix(self):
        out = ""
        for t, b, _i in self.runs:
            if t.strip() and not b:
                break
            out += t
        return clean(out)

    def all_italic(self):
        return all(i for t, _b, i in self.runs if t.strip())


def _runs(inner):
    runs = []
    bold = italic = 0
    for tok in re.split(r"(</?[bia][^>]*>)", inner):
        if not tok:
            continue
        m = re.match(r"<(/?)([bia])\b", tok)
        if m:
            d = -1 if m.group(1) else 1
            if m.group(2) == "b":
                bold += d
            elif m.group(2) == "i":
                italic += d
            continue
        runs.append((html.unescape(tok), bold > 0, italic > 0))
    return runs


def read_lines(pdf, first, last):
    """Text lines in reading order (each page's left column, then its right column), page footers dropped."""
    xml = subprocess.run(["pdftohtml", "-xml", "-i", "-q", "-stdout", "-f", str(first), "-l", str(last), pdf],
                         capture_output=True, text=True, check=True).stdout
    out = []
    fonts = {}
    for page_xml in re.split(r"(?=<page number=)", xml):
        pm = PAGE_RE.match(page_xml)
        if not pm:
            continue
        page, height, width = (int(v) for v in pm.groups())
        # A font is declared on the first page that uses it.
        fonts.update({fid: (int(size), fam.split("+")[-1]) for fid, size, fam, _c in FONT_RE.findall(page_xml)})
        items = []
        for top, left, w, h, font, inner in TEXT_RE.findall(page_xml):
            top, left, w, h = int(top), int(left), int(w), int(h)
            if top > height - 80:
                continue
            size, family = fonts.get(font, (0, ""))
            items.append((top + h / 2.0, left, left + w, size, _runs(inner), family))
        for col in (0, 1):
            rows = []
            for it in sorted((it for it in items if (it[1] < width / 2) == (col == 0)), key=lambda it: it[0]):
                if rows and abs(rows[-1][0][0] - it[0]) <= 4.5:
                    rows[-1].append(it)
                else:
                    rows.append([it])
            for row in rows:
                row.sort(key=lambda it: it[1])
                runs, prev_right = [], None
                for it in row:
                    if prev_right is not None and it[1] - prev_right > 1.5:
                        runs.append((" ", False, False))
                    runs.extend(it[4])
                    prev_right = it[2]
                family = next((it[5] for it in row if "".join(t for t, _b, _i in it[4]).strip()), "")
                line = Line(page, col, row[0][0], runs, max(it[3] for it in row), family)
                if line.text:
                    out.append(line)
    return out


def norm_text(text):
    """Text as compared with the PDF: no whitespace, hyphens or typographic quotes (line breaks lose hyphens)."""
    t = text.replace("\u2019", "'").replace("\u2018", "'").replace("\u201c", '"').replace("\u201d", '"')
    return re.sub(r"[\s%s]" % DASHES, "", t)


def text_hash(text):
    return hashlib.sha1(norm_text(text).encode("utf-8")).hexdigest()[:12]


def _num(text):
    return int(text.replace(",", "").replace("\u2212", "-").replace("\u2013", "-"))


DICE_RE = re.compile(r"(\d+) \((\d+d\d+(?: ?[+%s-] ?\d+)?)\)" % MINUS)
ATTACK_RE = {"2024": re.compile(r"(?:Melee or Ranged|Melee|Ranged) Attack Roll: ?([+%s-]\d+)" % MINUS),
             "2014": re.compile(r"(?:Melee or Ranged|Melee|Ranged) (?:Weapon|Spell) Attack: ?([+%s-]\d+) to hit" % MINUS)}
DC_RE = re.compile(r"\bDC (\d+)")


def dice_key(d):
    return re.sub(r"\s+", "", d).replace("\u2212", "-").replace("\u2013", "-")


def numbers(text, edition):
    """What an entry's text says in numbers: its attack bonus, every DC and every "average (dice)"."""
    out = {}
    m = ATTACK_RE[edition].search(text)
    if m:
        out["attack"] = _num(m.group(1))
    dcs = [int(d) for d in DC_RE.findall(text)]
    if dcs:
        out["dc"] = dcs
    dice = [[int(a), dice_key(d)] for a, d in DICE_RE.findall(text)]
    if dice:
        out["dice"] = dice
    return out


def _label(line, labels):
    """The header label a line starts with (its first run is bold), else None."""
    if not line.first_run()[1]:
        return None
    for lab in sorted(labels, key=len, reverse=True):
        if line.text == lab or line.text.startswith(lab + " "):
            return lab
    return None


def _split_labels(line, labels):
    """A header line's text, cut before every bold run that starts another label (the end of a long immunity list
    and "Senses" can share a line)."""
    parts, cur = [], ""
    for n, (t, b, _i) in enumerate(line.runs):
        piece = clean(t)
        if b and cur.strip() and piece and any(piece.startswith(lab.split(" ")[0]) for lab in labels):
            rest = clean("".join(x for x, _b, _i2 in line.runs[n:]))
            if any(rest == lab or rest.startswith(lab + " ") for lab in labels):
                parts.append(clean(cur))
                cur = ""
        cur += t
    parts.append(clean(cur))
    return [p for p in parts if p]


def _fields(lines, edition):
    """Header lines -> {label: value}; a value continues on the lines that start with no label."""
    labels = sorted(LABELS[edition], key=len, reverse=True)
    fields, key = {}, None
    for ln in lines:
        first = _label(ln, labels)
        for n, part in enumerate(_split_labels(ln, labels)):
            lab = next((x for x in labels if part == x or part.startswith(x + " ")), None) if first or n else None
            if lab is None:
                if key:
                    v = fields[key]
                    fields[key] = v + part if v.endswith("-") else (v + " " + part).strip()
                continue
            pieces = re.split(r" (?=Initiative [+%s-]\d)" % MINUS, part) if lab == "AC" else [part]
            for piece in pieces:
                key = next(x for x in labels if piece.startswith(x))
                fields[ALIASES.get(key, key)] = piece[len(key):].strip()
                key = ALIASES.get(key, key)
    return fields


def _is_table(line, edition):
    t = line.text
    if edition == "2024":
        return t.startswith("MOD SAVE") or bool(re.match(r"^[SDCIW] ?(?:tr|ex|on|nt|is|IS|ha)\b", t))
    return t.startswith("STR DEX CON") or bool(re.match(r"^\d+ ?\([+%s-]\d+\)" % MINUS, t))


def _abilities(lines, edition):
    """{ABILITY: [score, modifier, save (2024)]}; 2024 drop caps come out as "S tr"."""
    text = " ".join(ln.text for ln in lines)
    out = {}
    if edition == "2024":
        text = re.sub(r"\b([SDCIW]) ?(tr|ex|on|nt|is|IS|ha)\b", lambda m: m.group(1) + m.group(2).lower(), text)
        for ab in ABILITIES:
            m = re.search(ab.capitalize() + r" ?(\d+) ([+%s-]?\d+) ([+%s-]?\d+)" % (MINUS, MINUS), text)
            if m:
                out[ab] = [int(m.group(1)), _num(m.group(2)), _num(m.group(3))]
        return out
    vals = re.findall(r"(\d+) ?\(([+%s-]\d+)\)" % MINUS, text.split("CHA", 1)[-1])
    return {ab: [int(s), _num(mod)] for ab, (s, mod) in zip(ABILITIES, vals)} if len(vals) == 6 else {}


def _bonuses(text, names):
    """"History +12, Perception +10" -> {id: 12, ...}."""
    out = {}
    for name, val in re.findall(r"([A-Za-z][A-Za-z ]*?) ([+%s-]\d+)" % MINUS, text or ""):
        key = names.get(name.strip().lower())
        if key:
            out[key] = _num(val)
    return out


def _header(f, table, edition):
    out = {}
    ab = _abilities(table, edition)
    out["abilities"] = {a: v[0] for a, v in ab.items()}
    out["mods"] = {a: v[1] for a, v in ab.items()}
    hp = f.get("HP" if edition == "2024" else "Hit Points", "")
    m = re.match(r"^(\d+)(?: \(([^)]+)\))?", hp)
    out["hp"] = int(m.group(1)) if m else None
    out["hp_dice"] = dice_key(m.group(2)) if m and m.group(2) else ""
    out["speed"] = f.get("Speed", "")
    out["skills"] = _bonuses(f.get("Skills"), SKILL_NAMES)
    if edition == "2024":
        m = re.match(r"^(\d+)", f.get("AC", ""))
        out["ac"] = int(m.group(1)) if m else None
        m = re.match(r"^([+%s-]\d+) \((\d+)\)" % MINUS, f.get("Initiative", ""))
        out["initiative"] = _num(m.group(1)) if m else None
        out["saves"] = {a: v[2] for a, v in ab.items()}
        for k in ("Gear", "Vulnerabilities", "Resistances", "Immunities", "Senses", "Languages"):
            if k in f:
                out[k.lower()] = f[k]
        m = re.match(r"^(\d+(?:/\d+)?) \((?:XP )?([\d,]+)(?: XP)?(?:,? or ([\d,]+) in lair)?; PB \+(\d+)\)$", f.get("CR", ""))
        if m:
            out.update({"cr": m.group(1), "xp": _num(m.group(2)), "pb": int(m.group(4))})
            if m.group(3):
                out["xp_lair"] = _num(m.group(3))
        else:
            out["cr_text"] = f.get("CR", "")
        return out
    ac = f.get("Armor Class", "")
    m = re.match(r"^(\d+)(?: \(([^)]*)\))?$", ac)
    if m:
        out["ac"] = int(m.group(1))
        if m.group(2):
            out["ac_note"] = m.group(2)
    else:
        m = re.match(r"^(\d+)", ac)
        out["ac"] = int(m.group(1)) if m else None
        out["ac_text"] = ac
    out["saves"] = _bonuses(f.get("Saving Throws"), SAVE_NAMES)
    for k, key in (("Damage Vulnerabilities", "vulnerabilities"), ("Damage Resistances", "resistances"),
                   ("Damage Immunities", "immunities"), ("Condition Immunities", "condition_immunities"),
                   ("Senses", "senses"), ("Languages", "languages")):
        if k in f:
            out[key] = f[k]
    m = re.match(r"^(\d+(?:/\d+)?) \(([\d,]+) XP\)$", f.get("Challenge", ""))
    if m:
        out.update({"cr": m.group(1), "xp": _num(m.group(2))})
    else:
        out["cr_text"] = f.get("Challenge", "")
    return out


def _entries(lines, edition):
    """{section: [{name, lines: [(text, break)]}]}; an entry starts with a bold italic name ending in a period; a bold
    one starts an item of a list inside an entry (the vampire's weaknesses, a metallic dragon's breath weapons).
    break is "\\n\\n" before a new paragraph, "\\n" before a list row, "" inside a paragraph. The paragraph before a
    section's first entry (the legendary actions' uses) gets the name ""."""
    out, current, entry = {}, "traits", None
    for ln in lines:
        if ln.text in SECTIONS and ln.size >= 16:
            current, entry = SECTIONS[ln.text], None
            out.setdefault(current, [])
            continue
        _t, bold, italic = ln.first_run()
        name = ln.bold_prefix() if bold else ""
        rest = ln.text[len(name):].strip() if name and ln.text.startswith(name) else ""
        if name and not name.endswith(".") and rest.startswith("."):
            name, rest = name + ".", rest[1:].strip()
        is_name = name.endswith(".") and len(name) > 1 and not re.match(r"^\d+(?:[\u2013-]\d+)?\.$", name)
        # 2014 prints legendary actions and a few traits in bold only, like the items of a list inside an entry.
        if is_name and (italic or entry is None or (edition == "2014" and current == "legendary_actions")):
            entry = {"name": name[:-1].strip(), "lines": [(rest, "")] if rest else []}
            out.setdefault(current, []).append(entry)
            continue
        if entry is None:
            entry = {"name": "", "lines": []}
            out.setdefault(current, []).append(entry)
        brk = "\n" if is_name or LIST_ROW_RE.match(ln.text) else ("\n\n" if ln.indent else "")
        entry["lines"].append((ln.text, brk if entry["lines"] else ""))
    return out


WORD_RE = re.compile(r"[A-Za-z][A-Za-z'\u2019-]*[A-Za-z]")


def vocabulary(lines):
    """Words the PDF prints unbroken (not at a line end), to tell a soft hyphen from a real one."""
    vocab = set()
    for ln in lines:
        words = ln.text.split(" ")
        for w in words[:-1] if ln.text.endswith("-") else words:
            for m in WORD_RE.finditer(w):
                vocab.add(m.group(0).lower())
    return vocab


def join_lines(parts, vocab):
    """An entry's lines as text: a line-end hyphen is dropped when the joined word is known unbroken (or the hyphenated
    one is not), kept before a capital or after a digit ("Shape-Shift", "10-foot")."""
    out = ""
    for text, brk in parts:
        if not out:
            out = text
            continue
        if brk:
            out += brk + text
            continue
        if out.endswith("-") and not out.endswith(" -"):
            head = re.search(r"([A-Za-z0-9'\u2019]*)-$", out).group(1)
            tail = re.match(r"([A-Za-z'\u2019]*)", text).group(1)
            joined, hyph = (head + tail).lower(), (head + "-" + tail).lower()
            if not head or not tail or head[-1:].isdigit() or text[:1].isupper():
                keep = True
            else:
                keep = hyph in vocab if (joined in vocab) != (hyph in vocab) else False
            out = (out if keep else out[:-1]) + text
        elif out.endswith(("/", "\u2014")):
            out += text
        else:
            out += " " + text
    return out


def blocks(lines, edition):
    """[(name line, kind text, header lines, body lines)] for every stat block."""
    found = []
    for i in range(1, len(lines)):
        ln = lines[i]
        if not (ln.all_italic() and SIZE_RE.match(ln.text) and lines[i - 1].size >= 17):
            continue
        j, kind = i + 1, ln.text
        while j < len(lines) and lines[j].all_italic() and not _label(lines[j], LABELS[edition]):
            kind += " " + lines[j].text
            j += 1
        if j < len(lines) and _label(lines[j], LABELS[edition]) in ("AC", "Armor Class"):
            found.append((i - 1, kind, j))
    out = []
    last = "CR" if edition == "2024" else "Challenge"
    for n, (name_i, kind, j) in enumerate(found):
        end = found[n + 1][0] if n + 1 < len(found) else len(lines)
        head = []
        while j < end:
            head.append(lines[j])
            j += 1
            if _label(head[-1], LABELS[edition]) == last:
                while j < end and head[-1].text.count("(") > head[-1].text.count(")"):
                    prev = head.pop()
                    head.append(Line(prev.page, prev.col, prev.top, prev.runs + [(" ", False, False)] + lines[j].runs,
                                     prev.size, prev.font))
                    j += 1
                break
        body = []
        for ln in lines[j:end]:
            if ln.text in SECTIONS:
                body.append(ln)
            elif ln.size >= 16:
                break  # a group heading ("Blue Dragon", "Angels") or a sidebar's ("Variant: Insect Swarms")
            elif ln.size >= BODY_SIZE[edition] and ln.font not in PROSE_FONTS:
                body.append(ln)
        out.append((lines[name_i], kind, head, body))
    return out


def parse(name_line, kind, head, body, edition, vocab):
    """(reference record, {section: [{name, text}]}, legendary intro text) of one stat block."""
    m = SIZE_RE.match(kind)
    rec = {"name": name_line.text.replace("\u2019", "'"), "page": name_line.page, "kind": kind, "size": m.group(1)}
    if m.group(2):
        rec["size_alt"] = m.group(2)
    table = [ln for ln in head if _is_table(ln, edition)]
    rec.update(_header(_fields([ln for ln in head if ln not in table], edition), table, edition))
    mods = rec.pop("mods")
    if any(mods.get(a) != (s - 10) // 2 for a, s in rec["abilities"].items()):
        raise ValueError(f"{rec['name']}: ability modifiers {mods} do not follow the scores {rec['abilities']}")
    texts, intro = {}, ""
    for sec, items in _entries(body, edition).items():
        entries = [{"name": e["name"].replace("\u2019", "'"), "text": join_lines(e["lines"], vocab)} for e in items]
        if entries and entries[0]["name"] == "":
            first = entries.pop(0)
            if sec == "legendary_actions":
                intro = first["text"]
                rec["legendary_intro"] = text_hash(intro)
            elif first["text"]:
                rec.setdefault("stray", []).append(f"{sec}: {first['text'][:60]}")
        if entries:
            texts[sec] = entries
            rec.setdefault("sections", {})[sec] = [dict({"name": e["name"], "hash": text_hash(e["text"])},
                                                        **numbers(e["text"], edition)) for e in entries]
    return rec, texts, intro


def licence_check(ruleset, pdf):
    """The PDF's legal page releases this SRD under CC-BY-4.0."""
    text = subprocess.run(["pdftotext", "-f", "1", "-l", "3", pdf, "-"], capture_output=True, text=True, check=True).stdout
    flat = re.sub(r"\s+", " ", text.replace("\u00a0", " "))
    version = "System Reference Document " + ("5.2.1" if ruleset == "srd-5.2.1" else "5.1")
    if "Creative Commons Attribution 4.0 International License" not in flat or version not in flat:
        raise ValueError(f"{pdf}: no CC-BY-4.0 grant for the {version} on its legal page")


def extract(ruleset, pdf, with_text=False, extra_vocab=()):
    """{name: stat block}; with_text: (blocks, {name: {section: [{name, text}]}}, {name: legendary intro})."""
    licence_check(ruleset, pdf)
    edition = "2024" if ruleset == "srd-5.2.1" else "2014"
    chunks = [(read_lines(pdf, first, last), header_only) for first, last, header_only in PAGES[ruleset]]
    vocab = set(extra_vocab)
    for lines, _h in chunks:
        vocab |= vocabulary(lines)
    monsters, texts, intros = {}, {}, {}
    for lines, header_only in chunks:
        for name_line, kind, head, body in blocks(lines, edition):
            rec, t, intro = parse(name_line, kind, head, [] if header_only else body, edition, vocab)
            if rec["name"] in monsters:
                raise ValueError(f"{ruleset}: stat block {rec['name']!r} twice")
            monsters[rec["name"]] = rec
            texts[rec["name"]] = t
            intros[rec["name"]] = intro
    return (monsters, texts, intros) if with_text else monsters


def ref_path(ruleset):
    return os.path.join(REF_DIR, ruleset + ".monsters.json")


def dump(ruleset, monsters):
    """One stat block per line."""
    pin = pins.SRD_PDFS[ruleset]
    head = {"ruleset": ruleset, "source": {"url": pin["url"], "sha256": pin["sha256"]}, "attribution": pin["attribution"],
            "changes": "Monster stat block numbers read from the SRD PDF and reformatted into JSON for the importer "
                       "tests; the texts of traits and actions are kept only as hashes.",
            "count": len(monsters)}

    def one(v):
        return json.dumps(v, ensure_ascii=False, separators=(",", ":"))
    lines = ["{"] + [f" {one(k)}: {one(v)}," for k, v in head.items()] + [' "monsters": {']
    names = sorted(monsters)
    for i, n in enumerate(names):
        lines.append(f"  {one(n)}: {one(monsters[n])}" + ("," if i < len(names) - 1 else ""))
    return "\n".join(lines + [" }", "}"]) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", required=True, help="download folder outside the repository")
    ap.add_argument("--write", action="store_true", help="write reference/<ruleset>.monsters.json")
    ap.add_argument("--verify", action="store_true", help="compare the PDFs with the committed reference files")
    ap.add_argument("--keep", action="store_true", help="keep the downloaded PDFs")
    args = ap.parse_args(argv)
    bad = 0
    for ruleset in pins.SRD_PDFS:
        pdf = fetch.fetch_pdf(args.cache, ruleset)
        text = dump(ruleset, extract(ruleset, pdf))
        if not args.keep:
            os.remove(pdf)
        if args.write:
            with open(ref_path(ruleset), "w", encoding="utf-8") as f:
                f.write(text)
            print(f"wrote {ref_path(ruleset)}")
        if args.verify:
            with open(ref_path(ruleset), encoding="utf-8") as f:
                same = json.load(f) == json.loads(text)
            print(f"{ruleset} monsters: {'match' if same else 'DIFFER FROM'} the PDF")
            bad += 0 if same else 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
