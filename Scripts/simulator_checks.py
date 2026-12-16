#!/usr/bin/env python3
"""Drive XCTest and capture the active simulator display at named checkpoints."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import uuid

root = Path(__file__).resolve().parents[1]
os.chdir(root)
parser = argparse.ArgumentParser()
parser.add_argument("device", help="UDID of a booted iOS simulator")
parser.add_argument("output", type=Path)
parser.add_argument("tests", nargs="*")
parser.add_argument("--display", choices=["1", "3"])
parser.add_argument("--pose", choices=["outer", "portrait", "expanded", "book", "tabletop"])
parser.add_argument("--configuration", choices=["Debug", "Release"], default="Debug")
args = parser.parse_args()
folder = args.output
folder.mkdir(parents=True, exist_ok=True)
command = [
    "xcodebuild", "-project", "MetroOffline.xcodeproj", "-scheme", "MetroOffline",
    "-derivedDataPath", ".audit/DerivedData", "-configuration", args.configuration,
    "-destination", f"platform=iOS Simulator,id={args.device}",
    "-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", "130",
    "-parallel-testing-enabled", "NO", "-resultBundlePath", str(folder / "Run.xcresult")
]
command.extend("-only-testing:MetroOfflineUITests/MetroOfflineUITests/" + test for test in args.tests)
command.append("test")
display = ["--display=" + args.display] if args.display else []


def set_pose(name):
    subprocess.run(["node", "Scripts/duo_pose.mjs", args.device, name], check=True)
    return ["--display=1" if name == "outer" else "--display=3"]


if args.pose:
    display = set_pose(args.pose)
    os.environ["TEST_RUNNER_METRO_DUO_POSE"] = args.pose
audit = args.configuration == "Debug"
if audit:
    token = uuid.uuid4().hex
    os.environ["TEST_RUNNER_METRO_OFFLINE_AUDIT"] = token
    if args.tests == ["testUpdateOffline"]:
        os.environ["TEST_RUNNER_METRO_UPDATE_CONTROL"] = "1"
if "testNearby" in args.tests:
    subprocess.run(["xcrun", "simctl", "privacy", args.device, "grant", "location",
                    "org.metrooffline.MetroOffline"], check=True)
    subprocess.run(["xcrun", "simctl", "location", args.device, "set", "31.155217,121.475894"], check=True)
    os.environ["TEST_RUNNER_METRO_LOCATION_CONTROL"] = "1"
failed = False
with (folder / "build.log").open("w") as log:
    run = subprocess.Popen(command, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    for line in run.stdout:
        log.write(line)
        log.flush()
        if "error:" in line or "Test Case '" in line or "** TEST" in line:
            print(line.strip(), flush=True)
        pose = re.search(r"METRO_POSE (portrait|expanded|outer|tabletop|book)", line)
        if args.pose and pose:
            display = set_pose(pose.group(1))
        shot = re.search(r"Added attachment named '([a-zA-Z0-9-]+)'", line)
        if shot:
            target = folder / (shot.group(1) + ".png")
            result = subprocess.run(["xcrun", "simctl", "io", args.device, "screenshot", *display, str(target)])
            failed |= result.returncode != 0
code = run.wait()
if "testNearby" in args.tests:
    subprocess.run(["xcrun", "simctl", "location", args.device, "clear"], check=True)
    subprocess.run(["xcrun", "simctl", "privacy", args.device, "reset", "location",
                    "org.metrooffline.MetroOffline"], check=True)
if audit and not code:
    data = subprocess.check_output(["xcrun", "simctl", "get_app_container", args.device,
                                    "org.metrooffline.MetroOffline", "data"], text=True).strip()
    stamp = Path(data) / "Library/Caches" / ("metro-offline-" + token)
    armed = stamp.with_suffix(".armed").exists()
    marker = stamp.with_suffix(".attempt")
    attempts = int(marker.read_text()) if marker.exists() else 0
    report = f"Offline audit armed={armed} HTTP(S) attempted={attempts > 0} count={attempts}"
    print(report)
    (folder / "offline.log").write_text(report + "\n")
    failed |= not armed or attempts != (2 if args.tests == ["testUpdateOffline"] else 0)
sys.exit(code or int(failed))
