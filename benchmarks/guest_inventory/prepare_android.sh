#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
lock_copy="$(mktemp)"
cp pubspec.lock "$lock_copy"
restore_lock() {
  if [[ -n "$lock_copy" ]]; then
    cp "$lock_copy" pubspec.lock
    rm -f "$lock_copy"
    lock_copy=""
  fi
}
trap restore_lock EXIT
flutter create --empty --platforms=android --org=com.s4daharu \
  --project-name virthelm_guest_benchmark --no-pub .
restore_lock
python3 - <<'PY'
from pathlib import Path
import re

runner = Path('android/app/build.gradle.kts').read_text(encoding='utf-8')
if re.findall(r'applicationId\s*=\s*"([^"]+)"', runner) != [
    'com.s4daharu.virthelm_guest_benchmark'
]:
    raise SystemExit('Refusing to run without the isolated benchmark application ID.')

config = Path('android/gradle.properties')
text = config.read_text(encoding='utf-8')
limits = {
    'org.gradle.jvmargs': '-Xmx2048m -XX:MaxMetaspaceSize=512m -Dfile.encoding=UTF-8',
    'org.gradle.workers.max': '2',
    'org.gradle.parallel': 'false',
    'kotlin.daemon.jvmargs': '-Xmx512m',
}
text = '\n'.join(
    line for line in text.splitlines()
    if line.split('=', 1)[0].strip() not in limits
)
config.write_text(text + '\n' + ''.join(
    f'{key}={value}\n' for key, value in limits.items()
), encoding='utf-8')
PY
bash resolve_dependencies.sh "$@"
