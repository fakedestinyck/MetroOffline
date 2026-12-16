// Host-only CoreSimulator control. The app target has no dependency on Appium.
import { createRequire } from "node:module";
import { setTimeout as wait } from "node:timers/promises";

const qa = createRequire(new URL("../.audit/simqa/package.json", import.meta.url));
const { NativeSimctl } = qa("@appium/coresim");
const [id, name] = process.argv.slice(2);
const poses = {
    outer: [0, 1],
    portrait: [180, 1],
    expanded: [180, 3],
    book: [108, 3],
    tabletop: [108, 1]
};
const sim = new NativeSimctl();
if (!Object.hasOwn(poses, name) || !(await sim.isDuo(id))) {
    throw new Error("Expected an iPhone Duo simulator UDID and outer, portrait, expanded, book or tabletop.");
}
const [angle, orientation] = poses[name];
await sim.setSimulatedHingeAngle(id, angle);
await wait(900);
await sim.setHidOrientation(id, orientation, angle === 0);
await wait(1350);
console.log(name, angle, orientation);
