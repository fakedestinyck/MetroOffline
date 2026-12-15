#!/bin/bash
# Exercise the candidate with the same city loader, graph and golden journeys as the app.
set -euo pipefail
cd "$(dirname "$0")/.."
candidate=$(cd "$1" && pwd)
export METRO_CANDIDATE="$candidate/city_cn-shanghai.sqlite"
swift test -c release --no-parallel --filter 'GoldenRoutes|GoldenMeetups|NetworkChecks|OperationalRules|ReachabilityTests|RoutePerformance|MapTests|StorageTests.graph|StorageTests.search|StorageTests.loadTiming'
