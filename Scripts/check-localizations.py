#!/usr/bin/env python3
"""Fails when a String Catalog misses a language or a translation breaks a format specifier.

Checks every catalog in the app and the widget extension:
- each key that should be translated has a translated value in all supported languages;
- each translation keeps the key's format specifiers (same kinds, same count; positional forms allowed);
- App Shortcut phrases keep ${applicationName};
- App Intent titles, descriptions and Siri phrases never contain "Apple" in any language: App Store
  Connect rejects the whole upload otherwise (error 90626 "Invalid Siri Support", build 1.0 (11)).
Runs without Xcode, so CI reports missing translations before the build starts.
"""
import json
import pathlib
import re
import sys

LANGUAGES = ['ar', 'zh-Hans', 'hi', 'es', 'fr', 'bn', 'pt-BR', 'id', 'ur']  # English is the source.
CATALOGS = [
    'Sonaro/Resources/Localizable.xcstrings',
    'Sonaro/Resources/InfoPlist.xcstrings',
    'Sonaro/Resources/AppShortcuts.xcstrings',
    'SonaroWidgets/Localizable.xcstrings',
    'SonaroWatch/Resources/Localizable.xcstrings',
    'SonaroWatch/Resources/InfoPlist.xcstrings',
    'SonaroWatch/Resources/AppShortcuts.xcstrings',
    'SonaroWatchWidgets/Localizable.xcstrings',
]
INTENT_TEXT = re.compile(r'(?:IntentDescription\(|title: LocalizedStringResource = |shortTitle: )"([^"\\]*)"')
SPEC = re.compile(r'%(?:\d+\$)?(lld|llu|ld|lu|d|u|@|lf|f)')


def specs(text):
    return sorted(SPEC.findall(text))


def values(loc):
    """Yields (label, value, translated) for a localization: plain, plural variations or string set."""
    if 'stringUnit' in loc:
        unit = loc['stringUnit']
        yield '', unit.get('value', ''), unit.get('state') == 'translated'
    if 'stringSet' in loc:
        s = loc['stringSet']
        for v in s.get('values', []):
            yield '[set]', v, s.get('state') == 'translated'
    for kind, forms in loc.get('variations', {}).items():
        for form, sub in forms.items():
            for label, v, ok in values(sub):
                yield f'[{kind}.{form}]{label}', v, ok


def intent_texts(root):
    """English titles, descriptions and short titles of every App Intent and App Shortcut."""
    texts = set()
    for path in root.rglob('*.swift'):
        if any(part.startswith('.') or part in ('DD', 'build') for part in path.parts):
            continue
        texts.update(INTENT_TEXT.findall(path.read_text(encoding='utf-8')))
    return texts


def main(root):
    problems = []
    intents = intent_texts(root)
    for cat in CATALOGS:
        data = json.loads((root / cat).read_text(encoding='utf-8'))
        for key, entry in data['strings'].items():
            if entry.get('shouldTranslate') is False:
                continue
            locs = entry.get('localizations', {})
            expected = specs(key)
            is_shortcut = cat.endswith('AppShortcuts.xcstrings')
            is_intent = is_shortcut or key in intents
            if is_intent and 'apple' in key.lower():
                problems.append(f'{cat}: {key!r} is App Intent/Siri text containing "Apple" (ASC error 90626)')
            for lang in LANGUAGES:
                if lang not in locs:
                    problems.append(f'{cat}: {key!r} has no {lang} translation')
                    continue
                found = list(values(locs[lang]))
                if not found:
                    problems.append(f'{cat}: {key!r} has an empty {lang} entry')
                for label, value, ok in found:
                    where = f'{cat}: {key!r} {lang}{label}'
                    if not ok or not value.strip():
                        problems.append(f'{where} is not translated')
                    if is_intent and 'apple' in value.lower():
                        problems.append(f'{where} is App Intent/Siri text containing "Apple" (ASC error 90626)')
                    if is_shortcut and '${applicationName}' not in value:
                        problems.append(f'{where} lost ${{applicationName}}')
                    got = specs(value)
                    # A plural form may spell the number out ("one"), so it may drop the count.
                    if got != expected and not (label.startswith('[plural.') and set(got) <= set(expected)):
                        problems.append(f'{where} format {got} does not match {expected}')
    for text in sorted(intents):
        if 'apple' in text.lower():
            problems.append(f'Swift: App Intent text {text!r} contains "Apple" (ASC error 90626)')
    for p in problems:
        print('error:', p)
    print(f'Localization check: {len(problems)} problem(s) across {len(CATALOGS)} catalogs, '
          f'{len(LANGUAGES) + 1} languages.')
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main(pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else '.')))
