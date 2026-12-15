#!/bin/bash
# Test host only. Pin the source because the local simulator needs a longer HID connection.
set -eu
cd "$(dirname "$0")/.."
qa="$PWD/.audit/simqa"
npm install --prefix "$qa" --save-exact --ignore-scripts --no-audit --no-fund @appium/coresim@1.15.1
node_root=$(dirname "$(dirname "$(command -v node)")")
gyp="$(npm root -g)/npm/node_modules/node-gyp/bin/node-gyp.js"
cd "$qa/node_modules/@appium/coresim"
# iOS 27.2 can take more than 200 ms to attach the virtual device. Wait until it accepts the event.
sed -i '' 's/sleepForTimeInterval:0\.1]/sleepForTimeInterval:1.1]/' src/native/sim_hid.mm
grep -q 'sleepForTimeInterval:1.1]' src/native/sim_hid.mm
node "$gyp" rebuild --nodedir="$node_root" -j 4
