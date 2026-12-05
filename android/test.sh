#!/usr/bin/env bash
# JVM tests for the gateway core: unit tests plus an end-to-end protocol test.
set -euo pipefail
cd "$(dirname "$0")"
KOTLIN_HOME=${KOTLIN_HOME:-$HOME/tools/k19/package}
JSON=${JSON_JAR:-/usr/share/java/json-android.jar}
rm -rf build/test && mkdir -p build/test
"$KOTLIN_HOME/bin/kotlinc" core/*.kt test/*.kt -cp "$JSON" -d build/test -jvm-target 1.8 -nowarn
CP="build/test:$JSON:$KOTLIN_HOME/lib/kotlin-stdlib.jar"
java -cp "$CP" UnitMainKt
python3 test/protocol_test.py "$CP"
