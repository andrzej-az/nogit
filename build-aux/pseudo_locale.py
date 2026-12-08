#!/usr/bin/env python3
"""Generate the test-only pseudo-locale catalogue (en@pseudo) from po/nogit.pot.

Every msgstr is the msgid with ASCII letters replaced by accented look-alikes and wrapped in
⟦…⟧, so an untranslated (unmarked) string stands out in a window running under
LANGUAGE=en@pseudo. Kept intact:

- printf conversions (%s, %d, %1$s, %%, %'d …), so `msgfmt -c` passes;
- Pango markup tags and entities (<b>, &amp;), so marked-up labels still parse;
- leading and trailing newlines, which msgfmt requires to match the msgid.

Usage: pseudo_locale.py INPUT.pot OUTPUT.po
"""

import re
import sys

ACCENTS = str.maketrans(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ",
    "åƀčďēƒĝħīĵķłmńøpqřšŧūvŵxŷžÅƁĆĐĒƑĜĦĪĴĶŁMŃØƤQŘŠŦŪVŴXŶŽ",
)
# printf conversion, Pango tag, XML entity, or a C escape sequence inside the PO string.
KEEP = re.compile(r"%(?:\d+\$)?[-+ #0']*\d*(?:\.\d+)?(?:hh|h|ll|l|L|z|j|t)?[diouxXeEfFgGaAcspn%]"
                  r"|<[^<>]*>|&[A-Za-z#0-9]+;|\\.")


def pseudo(text: str) -> str:
    """`text` is the escaped PO form (\\n, \\" kept as two characters)."""
    if text == "":
        return ""
    lead = re.match(r"^(?:\\n)*", text).group(0)
    trail = re.search(r"(?:\\n)*$", text[len(lead):]).group(0)
    core = text[len(lead):len(text) - len(trail)] if trail else text[len(lead):]
    if core == "":
        return text
    out, pos = [], 0
    for m in KEEP.finditer(core):
        out.append(core[pos:m.start()].translate(ACCENTS))
        out.append(m.group(0))
        pos = m.end()
    out.append(core[pos:].translate(ACCENTS))
    return f"{lead}⟦{''.join(out)}⟧{trail}"


def parse(lines):
    """Yields entries as dicts: comments (list), and keyword -> escaped string."""
    entry, key = {"comments": []}, None
    for raw in lines + [""]:
        line = raw.rstrip("\n")
        if not line.strip():
            if len(entry) > 1:
                yield entry
            entry, key = {"comments": []}, None
            continue
        if line.startswith("#"):
            entry["comments"].append(line)
            continue
        m = re.match(r'^(msgctxt|msgid_plural|msgid|msgstr(?:\[\d+\])?)\s+"(.*)"$', line)
        if m:
            key = m.group(1)
            entry[key] = m.group(2)
            continue
        m = re.match(r'^"(.*)"$', line)
        if m and key:
            entry[key] += m.group(1)
            continue
        raise SystemExit(f"pseudo_locale.py: cannot parse line: {line!r}")


def emit(out, key, value):
    out.append(f'{key} "{value}"')


def main(src, dst):
    with open(src, encoding="utf-8") as f:
        entries = list(parse(f.readlines()))
    out = [
        'msgid ""',
        'msgstr ""',
        '"Project-Id-Version: nogit\\n"',
        '"PO-Revision-Date: 2026-01-01 00:00+0000\\n"',
        '"Last-Translator: NoGit pseudo-locale generator\\n"',
        '"Language-Team: none\\n"',
        '"Language: en@pseudo\\n"',
        '"MIME-Version: 1.0\\n"',
        '"Content-Type: text/plain; charset=UTF-8\\n"',
        '"Content-Transfer-Encoding: 8bit\\n"',
        '"Plural-Forms: nplurals=2; plural=(n != 1);\\n"',
        "",
    ]
    for e in entries:
        if e.get("msgid", "") == "":
            continue  # header
        out.extend(c for c in e["comments"] if c.startswith("#,"))
        if "msgctxt" in e:
            emit(out, "msgctxt", e["msgctxt"])
        emit(out, "msgid", e["msgid"])
        if "msgid_plural" in e:
            emit(out, "msgid_plural", e["msgid_plural"])
            emit(out, "msgstr[0]", pseudo(e["msgid"]))
            emit(out, "msgstr[1]", pseudo(e["msgid_plural"]))
        else:
            emit(out, "msgstr", pseudo(e["msgid"]))
        out.append("")
    with open(dst, "w", encoding="utf-8") as f:
        f.write("\n".join(out))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    main(sys.argv[1], sys.argv[2])
