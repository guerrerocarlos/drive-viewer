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
    const context = await browser.newContext({viewport:{width:1220,height:800},reducedMotion:"reduce"});
    const page = await context.newPage();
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
    const install = "brew install guerrerocarlos/tap/drive-viewer && drive-viewer";
    for (const [platform,touches,native] of [["macOS",0,true],["MacIntel",5,false],["Windows",0,false],["Linux",0,false]]) {
      const tab = await page.context().newPage();
      await tab.addInitScript(({platform,touches})=>{
        Object.defineProperties(navigator,{
          userAgentData:{value:{platform}},
          platform:{value:platform},
          maxTouchPoints:{value:touches}
        });
      },{platform,touches});
      await tab.goto(url);
      await tab.evaluate(()=>{
        const event = new Event("beforeinstallprompt",{cancelable:true});
        event.prompt = async()=>{ window.prompted=true; };
        window.dispatchEvent(event);
      });
      await tab.getByRole("button",{name:native ? "Download for Apple Silicon" : "Download web app",exact:true}).click();
      if (native) await tab.locator("dialog[open]").filter({hasText:install}).waitFor();
      assert.equal(await tab.evaluate(()=>!!window.prompted),!native);
      await tab.close();
    }
    console.log("Mac Homebrew and Windows, Linux and tablet browser installs passed");
    await sel("#start").click();
    await wait("#message","system files");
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
    await wait("#notice","Download for Mac");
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
      await sub.getDirectoryHandle("Inner",{create:true});
      await write(sub,"large.bin",123456);
      await write(test,"keep.txt",60);
      window.showDirectoryPicker = async()=>test;
      window.fixture = test;
      window.change = ()=>write(test,"keep.txt",10);
    });
    await page.evaluate(()=>{document.querySelector("#choose").click();queueMicrotask(()=>document.querySelector("#stop").click());});
    await sel("#start").waitFor();
    await page.evaluate(()=>window.testDrop());
    await wait("#counts","2 files · 2 folders");
    assert.ok(await sel("#start").isHidden());
    await page.evaluate(()=>window.testDrop("Access denied"));
    await wait("#message","system files");
    await confirm("Close");
    await wait("#counts","2 files · 2 folders");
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
    assert.equal(await sel("#details #path, #details #copy-path, #detail-icon, #name, #savings").count(),0);
    await wait("#total","123.52 KB");
    assert.ok(await sel("#projection").isHidden());
    const arcColor = () => sel("canvas").evaluate(canvas=>{
      const x = canvas.width/2+Math.min(canvas.width,canvas.height)*0.3;
      return [...canvas.getContext("2d").getImageData(x,canvas.height/2,1,1).data].slice(0,3);
    });
    await page.mouse.move(5,5);
    const normal = await arcColor();
    assert.equal(await sel("#trash, #delete svg").count(),0);
    const stage = async()=>{
      await page.getByRole("button",{name:"Delete…",exact:true}).click();
      await confirm("Yes");
    };
    // Record the actual keyframes when the balance updates, before short animations finish.
    await page.evaluate(()=>{
      window.rolls = [];
      const seen = new WeakSet();
      new MutationObserver(()=>{
        for (const id of ["deduction","remaining","projection"]) {
          for (const animation of document.getElementById(id).getAnimations()) {
            if (seen.has(animation)) continue;
            seen.add(animation);
            const frames = animation.effect.getKeyframes();
            window.rolls.push([id, frames[0].transform, frames.at(-1).transform]);
          }
        }
      }).observe(document.getElementById("balance"),{childList:true,subtree:true});
    });
    const rolls = ()=>page.evaluate(()=>window.rolls.splice(0));
    const down = "translateY(-50%)", up = "translateY(50%)";
    const stagedMotion = [["deduction",down,"translateY(0px)"],["remaining",up,"translateY(0px)"]];
    await page.emulateMedia({reducedMotion:"no-preference"});
    await row("large.bin").click();
    await wait("#crumbs","large.bin");
    await sel("nav #copy-path").click();
    assert.equal(await page.evaluate(()=>window.copied),"Viewer-test/Nested/large.bin");
    await stage();
    await wait("#projection","− 123.46 KB = 60 B");
    assert.deepEqual(await rolls(),stagedMotion);
    assert.equal(await sel("#total").innerText(),"123.52 KB");
    assert.equal(await sel("#pending").evaluate(el=>getComputedStyle(el).color),"rgb(88, 230, 155)");
    const background = s=>sel(s).evaluate(el=>getComputedStyle(el).backgroundColor);
    await sel("#apply").evaluate(el=>Promise.all(el.getAnimations().map(a=>a.finished)));
    const green = await background("#apply");
    assert.equal(green,"rgb(82, 223, 148)");
    assert.equal(await sel("#projection").evaluate(el=>getComputedStyle(el).color),"rgb(88, 230, 155)");
    assert.doesNotMatch(await sel("#counts").innerText(),/savings/);
    assert.equal(await sel("#list .row.queued").count(),1);
    assert.deepEqual(await arcColor(),[72,75,80]);
    assert.notDeepEqual(normal,[72,75,80]);
    await sel("#parent").click();
    await wait("#list","keep.txt");
    await row("keep.txt").click();
    await stage();
    await wait("#pending","2 pending");
    await wait("#projection","− 123.52 KB = 0 B");
    assert.deepEqual(await rolls(),stagedMotion);
    await page.emulateMedia({reducedMotion:"reduce"});
    await row("Nested").click();
    await wait("#list","large.bin");
    await stage();
    await wait("#pending","2 pending");
    await sel("#undo").click();
    await wait("#pending","2 pending");
    await wait("#projection","− 123.52 KB = 0 B");
    assert.ok(await sel("#delete").isVisible());
    assert.deepEqual(await arcColor(),[72,75,80]);
    assert.deepEqual(await rolls(),[]);
    await page.emulateMedia({reducedMotion:"no-preference"});
    await sel("#undo").click();
    await wait("#pending","1 pending");
    await wait("#projection","− 123.46 KB = 60 B");
    assert.deepEqual(await rolls(),[["deduction",up,"translateY(0px)"],["remaining",down,"translateY(0px)"]]);
    await page.emulateMedia({reducedMotion:"reduce"});
    await sel("#undo").click();
    assert.deepEqual(await arcColor(),normal);
    assert.equal(await sel("#list .row.queued").count(),0);
    await stage();
    assert.deepEqual(await rolls(),[]);
    console.log("Independent number directions, Undo and reduced motion passed");
    await sel("#parent").click();
    await wait("#list","keep.txt");
    assert.equal(await row("Nested").evaluate(r=>r.classList.contains("queued")),true);
    if (process.env.SHOTS) await page.screenshot({path:process.env.SHOTS+"/queued.png"});
    for (const width of [1024,791,670,390,320]) {
      await page.setViewportSize({width,height:800});
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width);
      assert.ok(await sel("#undo").isVisible());
      assert.ok(await sel("#hub-size").evaluate(el=>el.scrollWidth <= el.clientWidth));
      if (width === 390 && process.env.SHOTS) await page.screenshot({path:process.env.SHOTS+"/queue-mobile.png"});
    }
    await page.setViewportSize({width:1220,height:800});
    await row("keep.txt").click();
    await stage();
    await sel("#discard").click();
    assert.equal(await sel("#list .row.queued").count(),0);
    assert.ok(await sel("#projection").isHidden());
    await wait("#total","123.52 KB");
    for (const id of ["undo","apply","discard"]) assert.ok(await sel("#"+id).isDisabled());
    assert.deepEqual(await page.evaluate(async()=>(await Array.fromAsync(window.fixture.keys())).sort()),["Nested","keep.txt"]);
    await row("Nested").click();
    await wait("#list","large.bin");
    console.log("Breadcrumb copying, staged colors, projected totals, nested undo and discard passed");
    await sel("#delete").click();
    await wait("#message","Viewer-test/Nested");
    await confirm("Yes");
    await sel("#apply").click();
    await confirm("Undo");
    assert.ok(await sel("#apply").isDisabled());
    await sel("#delete").click();
    await confirm("Yes");
    assert.ok(await page.evaluate(async()=>!!await window.fixture.getDirectoryHandle("Nested")));
    await page.evaluate(()=>{window.fixture.requestPermission = async()=>"denied";});
    await sel("#apply").click();
    assert.equal(await background("#actions .apply"),green);
    await sel("#actions .apply").click();
    await wait("#notice","Write access was not granted");
    assert.ok(await sel("#progress").isHidden());
    assert.ok(await sel("#apply").isEnabled());
    await page.evaluate(()=>{
      delete window.fixture.requestPermission;
      window.operations = [];
      const progress = document.querySelector("#progress");
      new MutationObserver(()=>{
        if (progress.open) window.operations.push([
          document.querySelector("#operation").textContent,
          document.querySelector("#operation-path").textContent,
          progress.querySelector(".spinner").getBoundingClientRect().width > 0
        ]);
      }).observe(progress,{childList:true,subtree:true});
    });
    await sel("#apply").click();
    await sel("#actions .apply").click();
    await wait("#message","Removed 1 file and 2 folders");
    await wait("#message","123.46 KB");
    await confirm("Close");
    await wait("#counts","60 B");
    await wait("#total","60 B");
    assert.ok(await sel("#projection").isHidden());
    assert.ok(await sel("#progress").isHidden());
    const operations = await page.evaluate(()=>window.operations);
    for (const label of ["Checking…","Deleting…"]) {
      for (const target of ["Viewer-test/Nested","Viewer-test/Nested/Inner"]) {
        assert.ok(operations.some(([op,path,spinner])=>op===label && path===target && spinner));
      }
    }
    console.log("Write denial, green Apply, verification and deletion spinner passed");
    assert.deepEqual(await page.evaluate(async()=>Array.fromAsync(window.fixture.keys())),["keep.txt"]);
    await row("keep.txt").click();
    await page.keyboard.press("Delete");
    await wait("#message","keep.txt");
    await confirm("Yes");
    await page.evaluate(()=>window.change());
    await sel("#apply").click();
    await sel("#actions .apply").click();
    await wait("#message","Rescanned remaining items");
    await wait("#total","10 B");
    assert.match(await sel(".failure-list").inputValue(),/Viewer-test\/keep.txt[\s\S]*File changed/);
    if (process.env.SHOTS) await page.screenshot({path:process.env.SHOTS+"/cleanup-error.png"});
    await confirm("Copy failures");
    assert.equal(await page.evaluate(()=>window.copied),await sel(".failure-list").inputValue());
    assert.ok(await sel("#progress").isHidden());
    assert.ok(!await page.evaluate(()=>window.operations.some(([op,path])=>op==="Deleting…" && path.endsWith("keep.txt"))));
    await confirm("Close");
    assert.equal(await page.evaluate(async()=>(await (await window.fixture.getFileHandle("keep.txt")).getFile()).size),10);
    console.log("Real directory handles, failure details, automatic rescan and changed file protection passed");
    await page.evaluate(async()=>{
      const group=await window.fixture.getDirectoryHandle("Mixed",{create:true});
      for(const name of ["changed","remove"]) {
        const file=await group.getFileHandle(name,{create:true});
        const stream=await file.createWritable();
        await stream.write("abc");
        await stream.close();
      }
      window.group=group;
    });
    await sel("#rescan").click();
    await row("Mixed").click();
    await wait("#list","changed");
    await stage();
    await page.evaluate(async()=>{
      const file=await window.group.getFileHandle("changed");
      const writer=await file.createWritable();
      await writer.write("edited");
      await writer.close();
    });
    await sel("#apply").click();
    await sel("#actions .apply").click();
    await wait("#message","Removed 1 file and 0 folders");
    await wait("#message","Rescanned remaining items");
    await wait("#total","16 B");
    assert.match(await sel(".failure-list").inputValue(),/Mixed\/changed/);
    await confirm("Close");
    assert.deepEqual(await page.evaluate(()=>Array.fromAsync(window.group.keys())),["changed"]);
    assert.ok(await sel("#apply").isDisabled());
    console.log("Verified sibling removal, retained parent and refreshed total passed");
    await sel("#sizes").click();
    await wait("#message","readable files");
    await confirm("Close");
    await page.evaluate(async()=>{
      const trash = await window.fixture.getDirectoryHandle(".Trashes",{create:true});
      const user = await trash.getDirectoryHandle("501",{create:true});
      const file = await user.getFileHandle("old.txt",{create:true});
      const writer = await file.createWritable();
      await writer.write("old");
      await writer.close();
    });
    await sel("#rescan").click();
    await wait("#total","19 B");
    await wait("#trash-size","Trash · 3 B");
    await wait("#list","macOS Trash");
    for (const width of [791,390,320,1220]) {
      await page.setViewportSize({width,height:800});
      assert.ok(await sel(".plot-head").evaluate(head=>head.scrollWidth <= head.clientWidth));
    }
    await sel("#sizes").click();
    await wait("#message","Outside Trash · 16 B");
    await confirm("Close");
    await sel("#trash-size").click();
    await wait("#list","501");
    await wait("#crumbs",".Trashes");
    assert.ok(await sel("#delete").isHidden());
    await page.keyboard.press("Delete");
    assert.ok(await sel("#modal").isHidden());
    await row("501").click();
    await wait("#list","old.txt");
    console.log("Trash size, navigation, real paths and container protection passed");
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
      await wait("#total","10 B");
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
