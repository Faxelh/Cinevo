"""Reprend les traductions de Cinevo iPhone (Strings_en/es/de/ru.swift) pour Cinevo Windows.

Les deux apps partagent les mêmes textes français : une phrase déjà traduite sur iPhone l'est
aussitôt sur Windows. Usage : python windows/tools/strings_from_ios.py
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCE = os.path.join(ROOT, "ios", "Sources", "Core")
TARGET = os.path.join(ROOT, "windows", "cinevo_win", "i18n")
PAIR = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)",?\s*$')


def unescape(text):
    return json.loads('"' + text + '"')


def main():
    os.makedirs(TARGET, exist_ok=True)
    for code in ("en", "es", "de", "ru"):
        path = os.path.join(SOURCE, f"Strings_{code}.swift")
        table = {}
        with open(path, encoding="utf-8") as handle:
            for line in handle:
                match = PAIR.match(line)
                if match:
                    try:
                        table[unescape(match.group(1))] = unescape(match.group(2))
                    except ValueError:
                        continue
        extra = os.path.join(TARGET, f"extra_{code}.json")
        if os.path.exists(extra):
            with open(extra, encoding="utf-8") as handle:
                table.update(json.load(handle))
        with open(os.path.join(TARGET, f"{code}.json"), "w", encoding="utf-8") as handle:
            json.dump(table, handle, ensure_ascii=False, indent=0, sort_keys=True)
        print(code, len(table), file=sys.stderr)


if __name__ == "__main__":
    main()
