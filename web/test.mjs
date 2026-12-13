import assert from "node:assert/strict";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { mkdtemp, mkdir, writeFile, rm, readFile } from "node:fs/promises";
import { chromium } from "playwright";

const route = "/app/drive-viewer";
const server = createServer(async (request, response) => {
  const path = request.url.replace(/^\/app\/drive-viewer\/?$/, route + "/index.html");
  const mime = { webmanifest: "application/manifest+json", png: "image/png", css: "text/css", js: "text/javascript", html: "text/html", svg: "image/svg+xml" };
  try {
    if (path !== "/app/drive-viewer-sw.js" && !/^\/app\/drive-viewer\/[\w-]+\.\w+$/.test(path)) throw new Error();
    const content = await readFile(new URL("." + path, import.meta.url));
    response.writeHead(200, { "Content-Type": mime[path.split(".").pop()] });
    response.end(content);
  } catch {
    response.writeHead(404).end();
  }
});

async function test(url) {
  const browser = await chromium.launch({channel:"chrome",headless:true});
  try {
    const page = await browser.newPage({viewport:{width:1220,height:800},reducedMotion:"reduce"});
    const problems = [];
    page.setDefaultTimeout(10000);
    page.on("pageerror",e=>problems.push(e.message));
    page.on("request",r=>{
      if (r.url().startsWith("https://static.cloudflareinsights.com/beacon.min.js/")) return;
      if (new URL(r.url()).origin !== new URL(url).origin || r.method() !== "GET") problems.push(r.url());
    });
    await page.goto(url);
    const sel = s=>page.locator(s);
    const wait = (s,text)=>sel(s).filter({hasText:text}).first().waitFor();
    const row = text=>sel("#list .row").filter({hasText:text}).first();
    const confirm = label=>page.getByRole("button",{name:label,exact:true}).filter({visible:true}).last().click();
    await wait("#start","Drag and Drop a Drive or Folder to visualize");
    await wait("#offline","Offline ready");
    assert.equal(await sel("#list .row").count(),0);
    assert.ok(await sel("#apply").isDisabled());
    assert.equal(await page.evaluate(()=>document.documentElement.scrollHeight),800);
    assert.equal(await page.evaluate(()=>new URL(document.querySelector('link[rel=manifest]').href).pathname),route+"/manifest.webmanifest");
    if (process.env.SHOTS) await page.screenshot({path:process.env.SHOTS+"/empty.png"});
    await page.evaluate(()=>{
      navigator.clipboard.writeText = async text => { window.copied = text; };
      window.showDirectoryPicker = async()=>{throw new DOMException("Can't open this folder because it contains system files","AbortError");};
      window.testDrop = async reason => {
        const event = new Event("drop",{cancelable:true});
        const getAsFileSystemHandle = async()=>{
          if (reason) throw new DOMException(reason,"NotAllowedError");
          return window.fixture || null;
        };
        Object.defineProperty(event,"dataTransfer",{value:{items:[{getAsFileSystemHandle}]}});
        window.dispatchEvent(event);
      };
    });
    await sel("#start").click();
    await wait("#message","system files");
    const install = "brew install guerrerocarlos/tap/drive-viewer guerrerocarlos/tap/drive-viewer-app";
    if (process.env.SHOTS) await page.screenshot({path:process.env.SHOTS+"/brew.png"});
    await confirm("Copy command");
    assert.equal(await page.evaluate(()=>window.copied),install);
    await confirm("Close");
    for (const reason of ["Access denied",""]) {
      await page.evaluate(reason=>window.testDrop(reason),reason);
      await wait("#message","system files");
      await confirm("Close");
    }
    await page.evaluate(()=>{window.showDirectoryPicker=async()=>{throw new DOMException("Cancelled","AbortError");};});
    await sel("#choose").click();
    await wait("#notice","Install for Mac");
    assert.ok(await sel("#modal").isHidden());
    await sel("#notice button").click();
    await wait("#message",install);
    await confirm("Close");
    console.log("Empty launch, blocked pickers, restricted drops and Homebrew command passed");
    // An isolated, temporary browser profile supplies the only writable test data.
    await page.evaluate(async()=>{
      const root = await navigator.storage.getDirectory();
      const test = await root.getDirectoryHandle("Viewer-test",{create:true});
      const sub = await test.getDirectoryHandle("Nested",{create:true});
      const write = async (parent,name,bytes) => {
        const file = await parent.getFileHandle(name,{create:true});
        const writer = await file.createWritable();
        await writer.write(new Uint8Array(bytes));
        await writer.close();
      };
      await write(sub,"large.bin",123456);
      await write(test,"keep.txt",60);
      window.showDirectoryPicker = async()=>test;
      window.fixture = test;
      window.change = ()=>write(test,"keep.txt",10);
    });
    await page.evaluate(()=>{document.querySelector("#choose").click();queueMicrotask(()=>document.querySelector("#stop").click());});
    await sel("#start").waitFor();
    await page.evaluate(()=>window.testDrop());
    await wait("#counts","2 files · 1 folder");
    assert.ok(await sel("#start").isHidden());
    await page.evaluate(()=>window.testDrop("Access denied"));
    await wait("#message","system files");
    await confirm("Close");
    await wait("#counts","2 files · 1 folder");
    const box = await sel("canvas").boundingBox();
    await page.mouse.click(box.x+box.width/2 + Math.min(box.width,box.height)*0.18,box.y+box.height/2);
    await wait("#crumbs","Nested");
    await sel("#back").click();
    await wait("#list","keep.txt");
    await sel("#largest").click();
    await wait("#results-title","2 results");
    await sel("#query").fill("large");
    await wait("#list","large.bin");
    await sel("#contents").click();
    await row("Nested").click();
    await wait("#list","large.bin");
    await sel("#delete").click();
    await wait("#message","Viewer-test/Nested");
    await confirm("Yes");
    await sel("#apply").click();
    await confirm("Undo");
    assert.ok(await sel("#apply").isDisabled());
    await sel("#delete").click();
    await confirm("Yes");
    assert.ok(await page.evaluate(async()=>!!await window.fixture.getDirectoryHandle("Nested")));
    await sel("#apply").click();
    await sel("#actions .danger").click();
    await wait("#counts","60 B");
    assert.deepEqual(await page.evaluate(async()=>Array.fromAsync(window.fixture.keys())),["keep.txt"]);
    await row("keep.txt").click();
    await page.keyboard.press("Delete");
    await wait("#message","keep.txt");
    await confirm("Yes");
    await page.evaluate(()=>window.change());
    await sel("#apply").click();
    await sel("#actions .danger").click();
    await wait("#message","File changed");
    await confirm("Close");
    assert.equal(await page.evaluate(async()=>(await (await window.fixture.getFileHandle("keep.txt")).getFile()).size),10);
    console.log("Real directory handles, staged removal, and changed file protection passed");
    const fixture = await mkdtemp(join(tmpdir(), "viewer-"));
    try {
      for (const name of ["one","two"]) {
        await mkdir(join(fixture,name));
        await writeFile(join(fixture,name,"local.txt"),"local");
      }
      await sel("#picker").setInputFiles(fixture);
      await wait("#counts","Read only");
      await wait("#counts","2 files · 2 folders · 10 B");
      assert.ok(await sel("#apply").isHidden());
      await row("one").click();
      await wait("#list","local.txt");
      console.log("Read-only folder picker passed");
    } finally { await rm(fixture,{recursive:true}); }
    await page.context().setOffline(true);
    await page.reload();
    await wait("#start","Drag and Drop a Drive or Folder to visualize");
    for (const width of [1024,791,768,390,320]) {
      await page.setViewportSize({width,height:800});
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width);
    }
    await sel("#native").click();
    await wait("#message",install);
    assert.equal(await page.evaluate(()=>document.querySelector("dialog").scrollWidth <= document.querySelector("dialog").clientWidth),true);
    assert.deepEqual(problems,[]);
    console.log("Offline launch, responsive layout and network checks passed", url);
  } finally {await browser.close();}
}
if (process.env.TEST_URL) await test(process.env.TEST_URL);
else {
  await new Promise(resolve => server.listen(0,"127.0.0.1",resolve));
  try {await test("http://127.0.0.1:" + server.address().port + route);}
  finally {server.close();}
}
