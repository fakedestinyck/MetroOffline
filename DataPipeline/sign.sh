#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
city=$(sqlite3 -readonly "$1" "select city_id from metadata")
version=$(sqlite3 -readonly "$1" "select version from metadata")
if [[ -z "${METRO_SIGNING_KEY:-}" ]]; then
    METRO_SIGNING_KEY=$(cat ".keys/data.key")
    export METRO_SIGNING_KEY
fi
swift DataPipeline/Sign.swift sign "$1" "$2" "$city" "$version" App/Resources/trust.txt
