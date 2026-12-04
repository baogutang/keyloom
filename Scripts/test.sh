#!/bin/sh
# Runs the unit tests.
set -e
cd "$(dirname "$0")/.."
. Scripts/env.sh
swift test --sdk "$SDK" </dev/null
