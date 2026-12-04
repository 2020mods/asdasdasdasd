#!/usr/bin/env python3
"""Reject Cyrillic in current project paths, UTF-8 text, and ZIP contents.

Git history and generated dependency/cache directories are outside this check.
Run from any directory; the project root is this script's parent directory.
"""
from io import BytesIO
from pathlib import Path
import sys
import unicodedata
import zipfile

ROOT = Path(__file__).resolve().parent
SKIP = {'.git', 'node_modules', '.venv', '__pycache__', '.cache', '.next',
        '.npm', '.arena', '.pytest_cache', '.mypy_cache', '.ruff_cache'}
issues = []
counts = {'files': 0, 'text': 0, 'archives': 0}


def inspect_text(label, text):
    for number, line in enumerate(text.splitlines(), 1):
        if any('CYRILLIC' in unicodedata.name(char, '') for char in line):
            issues.append(f'{label}:{number}: Cyrillic characters detected')


def inspect_data(label, data, depth=0):
    counts['files'] += 1
    if zipfile.is_zipfile(BytesIO(data)):
        if depth >= 8:
            issues.append(f'{label}: archive nesting limit exceeded')
            return
        counts['archives'] += 1
        with zipfile.ZipFile(BytesIO(data)) as archive:
            inspect_text(f'{label}:archive-comment', archive.comment.decode('utf-8', errors='replace'))
            for entry in archive.infolist():
                nested_label = f'{label}!{entry.filename}'
                inspect_text(f'{nested_label}:path', entry.filename)
                inspect_text(f'{nested_label}:comment', entry.comment.decode('utf-8', errors='replace'))
                if not entry.is_dir():
                    inspect_data(nested_label, archive.read(entry), depth + 1)
        return
    try:
        text = data.decode('utf-8-sig')
    except UnicodeDecodeError:
        return
    counts['text'] += 1
    inspect_text(label, text)


def main():
    for path in sorted(ROOT.rglob('*')):
        relative = path.relative_to(ROOT)
        if any(part in SKIP for part in relative.parts):
            continue
        inspect_text(f'{relative}:path', str(relative))
        if path.is_file():
            inspect_data(str(relative), path.read_bytes())
    if issues:
        print('\n'.join(issues))
        return 1
    print(f"PASS: no Cyrillic found ({counts['files']} file payloads, "
          f"{counts['text']} UTF-8 texts, {counts['archives']} archives; Git history excluded)")
    return 0


if __name__ == '__main__':
    sys.exit(main())
