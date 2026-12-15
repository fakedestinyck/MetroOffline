#!/usr/bin/env python3
"""Drive XCTest and capture the active simulator display at named checkpoints."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
os.chdir(root)
parser = argparse.ArgumentParser()
parser.add_argument("device", help="UDID of a booted iOS simulator")
parser.add_argument("output", type=Path)
parser.add_argument("tests", nargs="*")
parser.add_argument("--display", choices=["1", "3"])
args = parser.parse_args()
folder = args.output
folder.mkdir(parents=True, exist_ok=True)
command = [
    "xcodebuild", "-project", "MetroOffline.xcodeproj", "-scheme", "MetroOffline",
    "-derivedDataPath", ".audit/DerivedData", "-configuration", "Debug",
    "-destination", f"platform=iOS Simulator,id={args.device}",
    "-parallel-testing-enabled", "NO", "-resultBundlePath", str(folder / "Run.xcresult")
]
command.extend("-only-testing:MetroOfflineUITests/MetroOfflineUITests/" + test for test in args.tests)
command.append("test")
display = ["--display=" + args.display] if args.display else []
failed = False
with (folder / "build.log").open("w") as log:
    run = subprocess.Popen(command, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    for line in run.stdout:
        log.write(line)
        log.flush()
        if "error:" in line or "Test Case '" in line or "** TEST" in line:
            print(line.strip(), flush=True)
        shot = re.search(r"Added attachment named '([a-zA-Z0-9-]+)'", line)
        if shot:
            target = folder / (shot.group(1) + ".png")
            result = subprocess.run(["xcrun", "simctl", "io", args.device, "screenshot", *display, str(target)])
            failed |= result.returncode != 0
sys.exit(run.wait() or int(failed))
