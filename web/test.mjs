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
    await wait("#counts","430.9 GB");
    await wait("#offline","Offline ready");
    assert.equal(await sel("#list .row").count(),9);
    assert.ok(await sel("#apply").isDisabled());
    assert.equal(await page.evaluate(()=>document.documentElement.scrollHeight),800);
    assert.equal(await page.evaluate(()=>new URL(document.querySelector('link[rel=manifest]').href).pathname),route+"/manifest.webmanifest");
    const box = await sel("canvas").boundingBox();
    await page.mouse.click(box.x+box.width/2 + Math.min(box.width,box.height)*0.18,box.y+box.height/2);
    await wait("#crumbs","Photos");
    await sel("#back").click();
    await wait("#list","Movies");
    await row("Projects").click();
    await wait("#crumbs","Projects");
    await sel("#parent").click();
    await wait("#list","Movies");
    await sel("#largest").click();
    await wait("#results-title","Largest 200");
    await sel("#query").fill("travel");
    await wait("#list","Travel");
    await sel("#contents").click();
    await row("Movies").click();
    await wait("#crumbs","Movies");
    await sel("#delete").click();
    await wait("#message","Media SSD/Movies");
    await confirm("Yes");
    await sel("#apply").click();
    await confirm("Undo");
    assert.ok(await sel("#apply").isDisabled());
    await sel("#delete").click();
    await confirm("Yes");
    await sel("#apply").click();
    await sel("#actions .danger").click();
    await wait("#counts","334.1 GB");
    assert.equal(await row("Movies").count(),0);
    console.log("Sample, navigation, search, review and simulated cleanup passed");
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
    await wait("#counts","334.1 GB");
    await sel("#rescan").waitFor();
    await sel("#choose").click();
    await wait("#counts","2 files · 1 folder");
    assert.ok(await sel("#sample").isHidden());
    await row("Nested").click();
    await wait("#list","large.bin");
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
    await wait("#counts","430.9 GB");
    for (const width of [1024,791,768,390,320]) {
      await page.setViewportSize({width,height:800});
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width);
    }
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
