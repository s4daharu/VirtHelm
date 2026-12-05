#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
backup="$(mktemp)"
cp pubspec.lock "$backup"
trap 'cp "$backup" pubspec.lock; rm -f "$backup"' EXIT
# The main app bumps its version on every change. Lock third-party packages
# while allowing this one local path version to follow the current checkout.
python3 - <<'PY'
from pathlib import Path
import re

pubspec = Path('../../app/pubspec.yaml').read_text(encoding='utf-8')
version = re.findall(r'^version: (\d+\.\d+\.\d+\+\d+)$', pubspec, re.M)
if len(version) != 1:
    raise SystemExit('Could not read VirtHelm’s version.')
lock = Path('pubspec.lock')
text = lock.read_text(encoding='utf-8')
pattern = r'(^  virthelm:\n    dependency: "direct main"\n    description:\n      path: "../../app"\n      relative: true\n    source: path\n    version: ")\d+\.\d+\.\d+\+\d+(")$'
updated, count = re.subn(pattern, lambda match: match[1] + version[0] + match[2], text, flags=re.M)
if count != 1:
    raise SystemExit('Could not identify the locked VirtHelm path dependency.')
lock.write_text(updated, encoding='utf-8')
PY
flutter pub get --enforce-lockfile "$@"
