#!/usr/bin/env python3
"""Validate the source manifest and build the source distribution without AI stubs."""
import json
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parent


def validate_layout():
    entries = json.loads((ROOT / 'source-layout.json').read_text())['scripts']
    sources = [entry['source'] for entry in entries]
    actual = {p.relative_to(ROOT).as_posix() for p in (ROOT / 'src').rglob('*.luau')}
    if len(sources) != len(set(sources)) or set(sources) != actual:
        raise ValueError('Manifest must list every Luau source exactly once')
    destinations = set()
    kinds = {'ModuleScript': '.luau', 'LocalScript': '.client.luau', 'Script': '.server.luau'}
    for entry in entries:
        source = ROOT / entry['source']
        if not source.is_file() or not source.is_relative_to(ROOT / 'src'):
            raise ValueError(f'Invalid source: {source}')
        text = source.read_text()
        if not text.startswith('--!strict'):
            raise ValueError(f'Missing strict directive: {source}')
        if entry['kind'] not in kinds or not source.name.endswith(kinds[entry['kind']]):
            raise ValueError(f'Invalid script kind: {source}')
        if entry['placeholder'] != ('ROJO_PLACEHOLDER' in text):
            raise ValueError(f'Incorrect placeholder classification: {source}')
        if entry['placeholder']:
            if entry['destination'] is not None:
                raise ValueError('AI placeholders must not have deployment destinations')
        else:
            destination = entry['destination']
            if not destination or destination in destinations:
                raise ValueError(f'Missing or duplicate Studio destination: {source}')
            destinations.add(destination)
    print(f'PASS: source layout ({len(entries)} scripts, {len(destinations)} deployment destinations)')
    return entries


def main():
    entries = validate_layout()
    files = [entry['source'] for entry in entries if not entry['placeholder']]
    files += ['README.md', 'CORE_REVIEW.md', 'CAMERA_REVIEW.md', 'STRUCTURE.md',
              'core-regression.mjs', 'check_language.py', 'build_distribution.py', 'source-layout.json']
    output = ROOT / 'core-gameplay-update.zip'
    with zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as archive:
        for filename in sorted(files):
            archive.write(ROOT / filename, filename)
    with zipfile.ZipFile(output) as archive:
        if archive.testzip() is not None or set(archive.namelist()) != set(files):
            raise ValueError('Archive verification failed')
    print(f'PASS: rebuilt {output.name} ({len(files)} entries; AI placeholders excluded)')


if __name__ == '__main__':
    main()
