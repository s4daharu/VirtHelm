#!/usr/bin/env bash
# Linux JVM + system SQLite fixture; not Android instrumentation.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ $# != 1 || $(uname -s) != Linux ]]; then
  printf '%s\n' 'Usage on Linux: bash scripts/test_power_fence_fixture.sh <installed-gradle-distribution>' >&2
  exit 1
fi
lib="$1/lib"
shopt -s nullglob
compilers=("$lib"/kotlin-compiler-embeddable-*.jar)
stdlibs=("$lib"/kotlin-stdlib-[0-9]*.jar)
jnas=("$lib"/plugins/jna-[0-9]*.jar)
if [[ ${#compilers[@]} != 1 || ${#stdlibs[@]} != 1 || ${#jnas[@]} != 1 ]]; then
  printf '%s\n' 'Expected one Kotlin compiler, one stdlib and one bundled JNA in the Gradle distribution.' >&2
  exit 1
fi
java=java
[[ -z "${JAVA_HOME:-}" ]] || java="$JAVA_HOME/bin/java"
work="$(mktemp -d "${TMPDIR:-/tmp}/virthelm-fence-jvm.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
work="$(cd -- "$work" && pwd -P)"
fixtures="$root/scripts/tests/kotlin"
deps="${stdlibs[0]}:${jnas[0]}"
"$java" -Xmx384m -XX:MaxMetaspaceSize=256m -cp "$lib/*" \
  org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
  -jvm-target 17 -no-stdlib -no-reflect -classpath "$deps" \
  -d "$work/test.jar" \
  "$fixtures/PowerFenceBinding.kt" \
  "$fixtures/PowerFenceBindingTest.kt" \
  "$fixtures/PowerFenceCatalog.kt" \
  "$fixtures/CatalogWitnessEnvelope.kt" \
  "$fixtures/PowerFenceCatalogFixtureTest.kt" \
  "$fixtures/PowerFenceContract.kt" \
  "$fixtures/PowerFenceSqliteFixture.kt" \
  "$fixtures/PowerFenceSqliteFixtureTest.kt"
VIRTHELM_FENCE_TEST_ROOT="$work" \
VIRTHELM_FENCE_TEST_SCENARIOS="$root/app/test/support/retained_hold_scenarios.tsv" "$java" -Xmx128m -cp "$work/test.jar:$deps" \
  com.s4daharu.virthelm.PowerFenceSqliteFixtureTestKt
