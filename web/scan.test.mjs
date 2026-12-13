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

// Reproduce a non-writable subtree and Chromium's generic InvalidStateError.
await import("./app/drive-viewer/worker.js?cleanup");
frames.length = 0;
const attempts = [];
function directory(name, children) {
  const entries = new Map(children.map(child=>[child.name,child]));
  return {
    name, kind:"directory", queryPermission:async()=>"granted",
    values:()=>entries.values(), keys:()=>entries.keys(),
    getFileHandle:async name=>entries.get(name),
    getDirectoryHandle:async name=>entries.get(name),
    async removeEntry(name) {
      attempts.push(name);
      if (name.startsWith("locked-")) throw new DOMException("State changed","InvalidStateError");
      assert.equal(entries.get(name).kind,"file");
      entries.delete(name);
    }
  };
}
const file = name=>({name,kind:"file",getFile:async()=>({name,size:20,lastModified:42})});
const many = Array.from({length:1013},(_,i)=>file("locked-"+i));
const files = directory("Files",[...many,file("writable")]);
const drive = directory("Drive",[directory("Work",[files])]);
await send({type:"scan",handle:drive});
const snapshot=frames.pop();
await send({type:"apply",ids:[snapshot.rows[0].id],folder:0});
const report = frames.pop();
assert.equal(report.type,"applied");
assert.equal(report.errors.length,1013);
assert.equal(report.errors[0].path,"Drive/Work/Files/locked-0");
assert.ok(report.errors.every(e=>e.code==="InvalidStateError" && e.phase==="Deleting"));
assert.equal(report.bytes,20);
assert.equal(report.files,1);
assert.equal(report.keptFolders,2);
assert.equal(attempts.length,1014);
assert.equal(attempts.at(-1),"writable");
assert.equal([...files.keys()].length,1013);
console.log("1,013 simulated locked files retained, writable sibling removed and all failures listed");

for (const mode of ["listed","hidden","missing","denied","partial","picker"]) {
  await import("./app/drive-viewer/worker.js?trash-"+mode);
  const trash = directory(".Trashes",[directory("501",[file("old")])]);
  if (mode==="partial") trash.values = () => { throw new DOMException("Denied","NotAllowedError"); };
  const listed = ["listed","partial"].includes(mode);
  const root = directory("Test",listed ? [file("keep"),trash] : [file("keep")]);
  let lookups = 0;
  root.getDirectoryHandle = async (name,options)=>{
    lookups++;
    assert.equal(name,".Trashes");
    assert.equal(options.create,false);
    if (mode==="missing") throw new DOMException("Missing","NotFoundError");
    if (mode==="denied") throw new DOMException("Denied","NotAllowedError");
    return trash;
  };
  const input = mode==="picker" ? {files:[
    {name:"keep",size:20,webkitRelativePath:"Test/keep"},
    {name:"old",size:20,webkitRelativePath:"Test/.Trashes/501/old"}
  ]} : {handle:root};
  await send({type:"scan",mac:true,...input});
  const result = frames.pop();
  assert.equal(lookups,listed || mode==="picker" ? 0 : 1);
  assert.equal(result.trashBlocked,mode==="denied");
  assert.equal(result.skippedCount,["denied","partial"].includes(mode) ? 1 : 0);
  const readable = ["listed","hidden","picker"].includes(mode);
  assert.equal(result.totalSize,readable ? 40 : 20);
  if (readable || listed) {
    assert.equal(result.trash.path,"Test/.Trashes");
    assert.equal(result.trash.size,readable ? 20 : 0);
    assert.equal(result.trash.incomplete,!readable);
  } else assert.equal(result.trash,null);
}
console.log("Listed, omitted, missing, denied, partial and picker Trash handling passed");
