// Exercise progressive results deterministically without disk access.
import assert from "node:assert/strict";

const frames = [];
globalThis.self = globalThis;
globalThis.postMessage = frame => frames.push(frame);
let clock = 0;
globalThis.performance = {now: () => (clock += 12)};
await import("./app/drive-viewer/worker.js");

const handle = {
  name: "Test",
  async *values() {
    for (let i = 1; i <= 4000; i++) {
      yield {kind:"file", getFile: async () => ({name:"File-" + i, size:i})};
    }
    yield {kind:"file", name:"Protected", getFile:async()=>{throw Error("Denied");}};
  }
};
const send = data => self.onmessage({data});
await send({type:"scan", handle});
const final = frames.pop();
assert.ok(frames.length > 2);
let size = 0;
for (const frame of frames) {
  assert.ok(frame.scanning && frame.arcs.length && frame.rows.length <= 33);
  assert.ok(frame.root.size > size);
  size = frame.root.size;
}
assert.ok(!final.scanning);
assert.equal(final.skippedCount,1);
assert.ok(final.root.incomplete);
assert.equal(final.root.files,4000);
assert.equal(final.root.size,8002000);
assert.equal(final.rows.length,200);
assert.equal(final.rows[0].id,4000);
assert.equal(final.arcs.at(-1).id,-1);
await send({type:"view",folder:0,levels:5,query:"file-"});
const results = frames.pop();
assert.equal(results.count,4000);
assert.equal(results.rows.at(-1).id,3801);
await send({type:"view",folder:0,levels:5,offset:200});
assert.equal(frames.pop().rows[0].id,3800);
console.log("Live frames, skipped files, grouping, search and paging passed");
