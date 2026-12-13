import {Chart, color} from "./chart.js";

const $ = id => document.getElementById(id);
const number = n => n.toLocaleString();
function size(n) {
  let u = 0;
  while (n >= 1000 && u < 5) { n /= 1000; u++; }
  return n.toLocaleString(undefined,{maximumFractionDigits:2}) + " " + ["B","KB","MB","GB","TB","PB"][u];
}
function el(tag, text, cls) {
  const node = document.createElement(tag);
  if (text != null) node.textContent = text;
  if (cls) node.className = cls;
  return node;
}
function button(text, run, cls) {
  const b = el("button",text,cls);
  b.onclick = run;
  return b;
}
function icon(name) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg","svg");
  const use = document.createElementNS(svg.namespaceURI,"use");
  use.setAttribute("href","#" + name);
  svg.append(use);
  return svg;
}
let noticeTimer;
function notice(text) {
  clearTimeout(noticeTimer);
  $("notice").textContent = text;
  $("notice").hidden = !text;
  if (text) noticeTimer = setTimeout(() => notice(""), 7000);
}
const modal = $("modal");
function dialog(title, lines, actions = []) {
  modal.querySelector("h2").textContent = title;
  $("message").replaceChildren(...lines.map(line => typeof line === "string" ? el("p",line) : line));
  $("actions").replaceChildren(...(actions.length ? actions : [["Close"]]).map(([label, run, cls]) =>
    button(label, () => { modal.close(); run?.(); }, cls)));
  if (!modal.open) modal.showModal();
  $("actions").firstElementChild.focus();
}

let current, loading, applying = false, view, items = new Map();
let levels = 5, selected = null, hovered = null, pinned = null, token = 0, elapsed = 0;
let folder = 0, offset = 0, largest = false, searchTimer, crumbWidth = 0;
// Keep the order of staging even when a parent subsumes earlier file selections.
const back = [], forward = [], staged = new Map(), pending = new Map();
function clearPlan() {
  staged.clear();
  pending.clear();
}
function restore(id) {
  if (busy() || !staged.delete(id)) return;
  pending.clear();
  for (const [key,item] of staged) {
    if (!item.chain.some(p => p !== key && staged.has(p))) pending.set(key,item);
  }
  updatePlan();
}
function discard() {
  if (busy()) return;
  clearPlan();
  updatePlan();
}
const chart = new Chart(document.querySelector("canvas"),$("hub"),hover,openItem);
const busy = () => !!loading || applying;
const mode = () => (loading || current)?.mode;
const writable = () => current?.mode === "handle" && typeof current.handle.requestPermission === "function";
const pendingSize = () => [...pending.values()].reduce((s,item) => s + item.size,0);
const covered = item => item.chain.some(id => pending.has(id));
const focused = () => items.get(pinned ?? hovered ?? selected) || view?.root;

function nativeInstall(blocked = false) {
  const guide = $("brew").content.firstElementChild.cloneNode(true);
  const copy = button("Copy command",async () => {
    const pre = guide.querySelector("pre");
    try {
      await navigator.clipboard.writeText(pre.textContent);
      copy.textContent = "Copied";
    } catch {
      window.getSelection().selectAllChildren(pre);
      copy.textContent = "Press ⌘C to copy";
    }
  },"primary");
  const lines = blocked ? ["Your browser can restrict drives and folders containing system files. Choose a smaller folder or use the native Mac app to scan the drive.",guide] : [guide];
  dialog("Download Drive Viewer for Mac",lines);
  $("actions").append(copy);
}

function accessBlocked(e) {
  return ["SecurityError","NotAllowedError","NoModificationAllowedError"].includes(e.name) ||
    /system files|sensitive|protected|permission denied|access denied/i.test(e.message);
}

function showResult(result, refresh = "") {
  const {files, folders, bytes, keptFolders, errors} = result;
  const lines = [
    "Removed " + number(files) + (files === 1 ? " file" : " files") + " and " +
      number(folders) + (folders === 1 ? " folder." : " folders."),
    "Deleted file sizes · " + size(bytes) + "\nThe browser cannot measure the drive’s actual free-space change."
  ];
  if (refresh) lines.push(refresh);
  if (keptFolders) lines.push(number(keptFolders) + (keptFolders === 1 ? " enclosing folder kept." : " enclosing folders kept."));
  const actions = [["Close"]];
  if (errors.length) {
    const text = errors.map(e=>e.path + "\n" + e.phase + " — " + e.reason +
      (e.code && e.code !== "Error" ? " (" + e.code + ")" : "")).join("\n\n");
    const list = el("textarea",null,"failure-list");
    list.readOnly = true;
    list.setAttribute("aria-label","Failed items");
    list.value = text;
    const copy = button("Copy failures",async()=>{
      try { await navigator.clipboard.writeText(text); copy.textContent = "Copied"; }
      catch { list.select(); copy.textContent = "Select Copy"; }
    });
    lines.push(el("h3","Failed items (" + number(errors.length) + ")"),list,copy);
    if (mac) {
      lines.push("The Mac app can check for locked files and ask before unlocking them.");
      actions.push(["Download for Mac",()=>nativeInstall()]);
    }
  }
  dialog(errors.length ? "Some items were kept" : "Cleanup complete",lines,actions);
}

function scan(input, report = null) {
  if (busy()) return;
  if (pending.size && !confirm("Discard pending deletions and start a new scan? No files will be deleted.")) return;
  clearPlan();
  chart.queued.clear();
  notice("");
  clearTimeout(searchTimer);
  const worker = new Worker(new URL("./worker.js",import.meta.url),{type:"module"});
  const job = {worker, report, handle: input.handle, mode:input.handle ? "handle" : "files"};
  loading = job;
  document.querySelector("main").classList.remove("empty");
  selected = hovered = pinned = null;
  $("choose").disabled = true;
  $("stop").hidden = false;
  $("rescan").hidden = true;
  $("map-title").textContent = report ? "Rescanning…" : "Scanning…";
  $("hint").textContent = "Reading folder…";
  lastTotal = lastEstimate = 0;
  $("total").textContent = "0 B";
  $("projection").hidden = true;
  $("crumbs").textContent = input.handle?.name || input.files?.[0]?.webkitRelativePath.split("/")[0] || "Selected folder";
  $("copy-path").disabled = true;
  $("counts").textContent = "Starting scan…";
  for (const id of ["sizes", "trash-size", "errors", "controls", "pending", "delete", "results-title"]) $(id).hidden = true;
  $("list").replaceChildren();
  $("filter").hidden = true;
  $("details").inert = true;
  $("less").disabled = $("more").disabled = true;
  $("back").disabled = $("forward").disabled = $("parent").disabled = true;
  chart.update({arcs:[],root:{id:0}},5);
  $("hub-size").textContent = "0 B";
  $("hub-name").textContent = "Scanning";
  $("hub-hint").textContent = "";
  worker.onerror = () => fail(job,"The scanner stopped unexpectedly. Try scanning a smaller folder.");
  worker.onmessage = ({data}) => {
    if (job !== loading && job !== current) return;
    if (data.type === "error") return fail(job,data.message,accessBlocked(data));
    if (data.type === "operation" && applying) {
      $("operation").textContent = data.removing ? "Deleting…" : "Checking…";
      $("operation-path").textContent = data.path;
      return;
    }
    if (data.type === "applied") {
      finishApply();
      clearPlan();
      back.length = forward.length = 0;
      folder = data.folder;
      resetFilter();
      if (data.errors.length) {
        // Re-read metadata only. Failed deletions must never be retried automatically.
        scan({handle:job.handle},data);
      } else {
        request();
        showResult(data);
      }
      return;
    }
    if (data.type !== "view") return;
    if (job === loading && !data.scanning) {
      current?.worker.terminate();
      current = job;
      loading = null;
      folder = offset = 0;
      elapsed = data.elapsed;
      back.length = forward.length = 0;
      resetFilter();
      levels = 5;
    } else if (job === current && (loading || data.token !== token)) return;
    render(data);
    if (!data.scanning && job.report) {
      showResult(job.report,data.skippedCount ? "Rescanned with " + number(data.skippedCount) + " skipped items." : "Rescanned remaining items.");
      job.report = null;
    }
  };
  worker.postMessage({type:"scan",mac,...input});
}
function fail(job, reason, blocked = false) {
  if (job === loading) {
    if (job.report) return stop("Automatic rescan failed. The map may be incomplete. " + reason);
    stop();
    if (blocked) return nativeInstall(true);
  } else if (job === current) {
    finishApply();
    request();
  } else return;
  dialog("Drive Viewer", [reason, "Check folder access or choose another location."]);
}
function stop(reason = "Rescan stopped. The map may be incomplete.") {
  if (!loading) return;
  const report = loading.report;
  loading.worker.terminate();
  loading = null;
  pinned = null;
  $("choose").disabled = false;
  if (report) showResult(report,reason);
  if (current) return request();
  view = null;
  items.clear();
  $("counts").textContent = "";
  $("errors").hidden = $("stop").hidden = true;
  document.querySelector("main").classList.add("empty");
}
function resetFilter() {
  clearTimeout(searchTimer);
  $("query").value = "";
  largest = false;
  offset = 0;
  pinned = selected = hovered = null;
}
function request() {
  if (!current || busy()) return;
  current.worker.postMessage({type:"view", token:++token, folder, levels, largest, query:$("query").value.trim(), offset});
}
function move(id) {
  if (busy()) return;
  folder = id;
  resetFilter();
  request();
}
function navigate(id) {
  if (busy() || id == null) return;
  if (folder !== id) { back.push(folder); forward.length = 0; }
  move(id);
}
function historyGo(from,to) {
  if (!busy() && from.length) { to.push(folder); move(from.pop()); }
}
function hover(id) {
  if (hovered === id || !view || applying) return;
  hovered = id;
  details();
}
function openItem(id) {
  if (applying || !view) return;
  if (loading) {
    pinned = pinned === id ? null : id;
    details();
    return;
  }
  const item = items.get(id);
  if (!item) return;
  if (id < 0) {
    navigate(item.group);
    offset = item.offset;
    request();
  } else if (isTrash(item) && item.incomplete && !item.files) showSizes();
  else if (item.folder) navigate(id);
  else {
    selected = selected === id ? null : id;
    details();
  }
}
function pathItem() {
  return items.get(pinned ?? selected) || view.root;
}
function displayedPath() {
  return view.scanning && pinned == null && view.reading ? view.reading : pathItem().path;
}
function crumbs() {
  if (!view || (loading && !view.scanning)) return;
  const box = $("crumbs");
  const target = pathItem();
  const names = target.path.split("/");
  const all = target.chain.map((id,i) => ({id, name:names[i]}));
  box.title = displayedPath();
  $("copy-path").disabled = false;
  const parts = all.map(n => button(n.name,()=>{
    if (n.id === target.id && !target.folder) openItem(n.id);
    else navigate(n.id);
  }));
  for (const part of parts) part.title = part.textContent;
  const disk = icon("drive");
  disk.classList.add("disk");
  function show(list) {
    box.replaceChildren(disk);
    list.forEach((part,i) => { if (i) box.append(icon("right")); box.append(part); });
  }
  crumbWidth = $("breadcrumb").clientWidth;
  if (view.scanning && pinned == null) {
    box.replaceChildren(disk,el("span",box.title,"reading"));
    return;
  }
  show(parts);
  if (parts.length <= 2 || !parts.some(p => p.scrollWidth > p.clientWidth)) return;
  let hidden = 1;
  const more = button("…",()=>dialog("Enclosing folders",all.slice(1,hidden+1).map(n =>
    button(n.name,()=>{ modal.close(); navigate(n.id); },"crumb"))));
  more.title = "Show hidden folders";
  while (hidden <= parts.length - 2) {
    show([parts[0],more,...parts.slice(hidden+1)]);
    if (hidden === parts.length - 2 || ![...box.children].some(p => p.scrollWidth > p.clientWidth)) break;
    hidden++;
  }
}
new ResizeObserver(() => { if ($("breadcrumb").clientWidth !== crumbWidth) crumbs(); }).observe($("breadcrumb"));

function isTrash(item) { return item.id === view.trash?.id; }
function displayName(item) { return isTrash(item) ? "macOS Trash" : item.name; }
function displaySize(item) {
  if (!isTrash(item) || !item.incomplete) return size(item.size);
  return item.size ? "≥ " + size(item.size) : "Access limited";
}
function showSizes() {
  const {trash,totalSize} = view;
  const lines = ["This scan adds up " + size(totalSize) + " of readable files. Finder also counts space allocated to folders and unused space within each file’s disk blocks."];
  if (trash) {
    lines.push("Outside Trash · " + size(totalSize - trash.size), "macOS Trash · " + displaySize(trash));
  }
  if (view.trashBlocked || trash?.incomplete) {
    lines.push("The browser couldn’t read all of macOS Trash. Unreadable files are excluded from the map.");
  } else if (!trash && mac) {
    lines.push("No macOS Trash folder was visible here. Scan the drive root to include Trash if the browser allows access.");
  }
  const actions = [["Close"]];
  if (mac || trash || view.trashBlocked) {
    lines.push("For space on disk and free space, scan the drive in Drive Viewer for Mac. If Trash is protected, allow Drive Viewer Full Disk Access in System Settings → Privacy & Security, then reopen and rescan.");
    actions.push(["Download for Mac",()=>nativeInstall()]);
  }
  dialog("Why sizes differ",lines,actions);
}
$("sizes").onclick = showSizes;
$("trash-size").onclick = () => {
  if (!view.trash || (view.trash.incomplete && !view.trash.files)) showSizes();
  else navigate(view.trash.id);
};

function details() {
  const item = focused();
  if (!item) return;
  const scanning = !!loading;
  const root = view.root.id;
  const isRoot = item.id === root;
  const ancestors = isRoot ? [] : [...item.chain.slice(item.chain.indexOf(root)+1),item.id];
  chart.highlight(ancestors);
  $("hub-name").textContent = displayName(item);
  $("hub-size").textContent = displaySize(item);
  $("hub-hint").textContent = scanning && pinned != null ? "Unpin" :
    isRoot ? (root ? "Go up" : "") : share(item.size);
  $("hub").disabled = scanning ? pinned == null : !root && selected == null;
  $("hub").setAttribute("aria-label",scanning ? "Unpin" : selected != null ? "Clear selection" : "Go up one level");
  const target = pathItem();
  const queued = covered(target);
  if ($("crumbs").title !== displayedPath()) crumbs();
  $("delete").hidden = scanning || !writable() || target.id <= 0 || isTrash(target) || target.incomplete || queued;
  $("delete").title = "Queue deletion of " + target.name;
  $("hint").textContent = scanning ? (pinned == null ? "Click a slice to pin it while scanning" : "Pinned · Click the center to unpin") :
    view.root.incomplete && !view.root.size ? "Access limited · See skipped items" :
    !view.root.size ? "No file data in this folder" :
    root ? "Click the center to go up · Select a file for details" :
    "Click a folder to explore · Select a file for details";
  for (const row of $("list").querySelectorAll("[data-id]")) {
    const id = Number(row.dataset.id);
    row.classList.toggle("active",ancestors.includes(id));
    row.classList.toggle("selected",id === selected || id === pinned);
    row.classList.toggle("queued",covered(items.get(id)));
  }
}
function share(n) {
  const p = view.root.size ? n / view.root.size * 100 : 0;
  return p > 0 && p < 0.1 ? "<0.1%" : p.toFixed(1) + "%";
}
function render(data) {
  const scanning = data.scanning;
  const previousScroll = scanning && view?.scanning ? $("list").scrollTop : 0;
  view = data;
  items = new Map(data.items.map(item => [item.id,item]));
  if (!items.has(pinned)) pinned = null;
  if (!items.has(selected)) selected = null;
  hovered = null;
  $("choose").disabled = scanning;
  $("stop").hidden = !scanning;
  $("details").inert = false;
  $("rescan").hidden = scanning || mode() === "files";
  $("filter").hidden = scanning;
  $("back").disabled = scanning || !back.length;
  $("forward").disabled = scanning || !forward.length;
  $("parent").disabled = scanning || !folder;
  $("levels").textContent = scanning ? "" : levels + (levels === 1 ? " level" : " levels");
  $("less").disabled = scanning || levels === 1;
  $("more").disabled = scanning || levels === 8;
  $("map-title").textContent = scanning ? (loading.report ? "Rescanning · " : "Scanning · ") + size(view.root.size) : "Space map";
  $("sizes").hidden = scanning;
  $("sizes").textContent = mac && !data.trash && !data.trashBlocked ? "File sizes & Trash ⓘ" : "File sizes ⓘ";
  $("trash-size").hidden = scanning || (!data.trash && !data.trashBlocked);
  $("trash-size").textContent = "Trash · " + (data.trash ? displaySize(data.trash) : "Access limited");
  $("contents").setAttribute("aria-pressed", !largest);
  $("largest").setAttribute("aria-pressed", largest);
  $("results-title").hidden = !(scanning || data.filtered || offset);
  $("results-title").textContent = scanning ? "Largest so far" : data.filtered ?
    (data.count > 200 ? "Largest 200 of " + number(data.count) : number(data.count) + " results") :
    "Items " + number(offset+1) + "–" + number(offset + data.rows.length);
  $("errors").hidden = !data.skippedCount;
  $("errors").textContent = data.skippedCount + " skipped";
  crumbs();
  const list = $("list");
  const fragment = document.createDocumentFragment();
  if (!scanning && offset) fragment.append(button("Previous items",()=>{offset=Math.max(0,offset-200);request();}));
  if (!data.rows.length) fragment.append(el("p",scanning ? "Reading files…" : data.filtered ? "No matches" : "Empty folder","empty"));
  for (const {id,color:hue} of data.rows) {
    const item = items.get(id);
    const row = button(null,()=>openItem(id),"row");
    row.dataset.id = id;
    row.title = item.path;
    const marker = icon(item.folder ? "folder" : "file");
    row.style.setProperty("--item-color",color(hue));
    const text = el("span",null,"row-text");
    text.append(el("b",displayName(item)),el("strong",displaySize(item)));
    if (data.filtered) text.append(el("small",item.path.slice(0,-item.name.length-1),"subpath"));
    const bar = el("meter");
    bar.max = data.root.size || 1;
    bar.value = item.size;
    bar.setAttribute("aria-label","Share of this folder");
    text.append(bar,el("small",share(item.size)));
    row.append(marker,text);
    if (item.folder && !scanning) row.append(icon("right"));
    row.onpointerenter = e => {if (e.pointerType !== "touch") hover(id);};
    row.onpointerleave = () => hover(null);
    fragment.append(row);
  }
  if (!scanning && !data.filtered && offset+data.rows.length<data.count) {
    fragment.append(button("Next items",()=>{offset+=data.rows.length;request();}));
  }
  list.replaceChildren(fragment);
  list.scrollTop = previousScroll;
  chart.update(data,scanning ? 5 : levels);
  updatePlan();
}
let lastTotal = 0, lastEstimate = 0;
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
function rollSize(id, value, previous) {
  const node = $(id);
  const label = size(value);
  if (node.textContent === label) return;
  for (const animation of node.getAnimations()) animation.cancel();
  node.textContent = label;
  if (value === previous || reducedMotion.matches) return;
  node.animate([
    {transform: value > previous ? "translateY(-50%)" : "translateY(50%)", opacity:0},
    {transform:"translateY(0)", opacity:1}
  ], {duration:280, easing:"ease-out"});
}

function updatePlan() {
  const canEdit = writable() && !loading;
  $("controls").hidden = !canEdit;
  for (const id of ["undo","discard","apply","pending"]) $(id).disabled = !pending.size || busy();
  $("pending").hidden = !pending.size;
  $("pending").textContent = pending.size + " pending";
  const root = view.root;
  const counts = number(root.files) + (root.files === 1 ? " file · " : " files · ") + number(root.folders) + (root.folders === 1 ? " folder" : " folders");
  $("counts").textContent = counts + " · " + size(root.size) + (loading ? "" : " · " + (elapsed/1000).toFixed(2) + " s" + (writable() ? "" : " · Read only"));
  const amount = pendingSize();
  // Pending items span the entire scan, even when viewing a single subfolder.
  const total = view.totalSize;
  rollSize("total", total, lastTotal);
  $("balance").title = pending.size ? "Full scan minus estimated savings after Apply. Values are rounded." : "Total for the entire scan";
  const projection = $("projection");
  projection.hidden = !pending.size;
  if (pending.size) {
    rollSize("deduction", amount, lastEstimate);
    rollSize("remaining", total - amount, lastTotal - lastEstimate);
  } else {
    $("deduction").textContent = $("remaining").textContent = "";
  }
  lastTotal = total;
  lastEstimate = amount;
  chart.queued.clear();
  if (pending.size) {
    for (const item of items.values()) if (covered(item)) chart.queued.add(item.id);
  }
  details();
}

function queue(item) {
  if (!item || item.id <= 0 || isTrash(item) || busy() || modal.open || item.incomplete) return;
  if (covered(item)) return review();
  if (!writable()) return notice("This folder is read-only. Use Choose folder in desktop Chrome or Edge to enable cleanup.");
  dialog("Delete “" + item.name + "”?",[item.path,"This queues the item. Nothing is deleted until you review and confirm Apply."],
    [["No"],["Yes",()=>{
      for (const [id, child] of pending) if (child.chain.includes(item.id)) pending.delete(id);
      staged.set(item.id,item);
      pending.set(item.id,item);
      updatePlan();
    },"danger"]]);
}
function review() {
  if (!pending.size || busy()) return;
  const rows = [...pending.values()].map(item=>{
    const row = el("div",null,"review-item");
    row.append(el("span",item.path + " · " + size(item.size)), button("Undo",()=>{
      restore(item.id);
      if (pending.size) review(); else modal.close();
    }));
    return row;
  });
  dialog("Pending deletions",["Apply permanently deletes the listed items and their contents, bypassing Trash. If a file is locked, other eligible files will still be deleted. This cannot be undone.",
    ...rows, size(pendingSize()) + " estimated · Actual space recovered may differ."],
    [["Cancel"],["Discard all",discard],["Apply",apply,"apply"]]);
}
$("progress").addEventListener("cancel",e=>e.preventDefault());
function finishApply() {
  applying = false;
  $("progress").close();
  $("choose").disabled = false;
}
async function apply() {
  const job = current;
  applying = true;
  $("choose").disabled = true;
  $("operation").textContent = "Waiting for write access…";
  $("operation-path").textContent = job.handle.name;
  $("progress").showModal();
  updatePlan();
  try {
    if (await job.handle.requestPermission({mode:"readwrite"}) !== "granted") {
      throw Error("Write access was not granted. No changes applied.");
    }
    $("operation").textContent = "Checking…";
    job.worker.postMessage({type:"apply",ids:[...pending.keys()],folder});
  } catch (e) { finishApply(); updatePlan(); notice(e.message); }
}

$("native").onclick = () => nativeInstall();
$("start").onclick = () => $("choose").click();
$("choose").onclick = async () => {
  if (busy()) return;
  if (!window.showDirectoryPicker) return $("picker").click();
  try {
    const handle = await window.showDirectoryPicker({mode:"read"});
    scan({handle});
  } catch (e) {
    if (accessBlocked(e)) return nativeInstall(true);
    if (e.name === "AbortError") {
      // Some pickers report both cancellation and sensitive locations as AbortError.
      notice("If the browser blocked a drive, try the Mac app.");
      $("notice").append(button("Download for Mac",()=>{notice("");nativeInstall(true);}));
      return;
    }
    dialog("Couldn’t open this location",
      ["Try a smaller folder or open a read-only copy of the file list."],
      [["Cancel"],["Choose read-only",()=>$("picker").click(),"primary"]]);
  }
};
$("picker").onchange = e => {
  if (e.target.files.length) scan({files:[...e.target.files]});
  else notice("This folder is empty or unreadable.");
  e.target.value = "";
};
$("stop").onclick = () => stop();
$("rescan").onclick = () => {
  if (current?.handle) scan({handle:current.handle});
};
$("copy-path").onclick = async () => {
  const path = displayedPath();
  try { await navigator.clipboard.writeText(path); notice("Relative path copied."); }
  catch { dialog("Copy relative path",[path]); }
};
$("back").onclick = ()=>historyGo(back,forward);
$("forward").onclick = ()=>historyGo(forward,back);
$("parent").onclick = ()=>navigate(view.root.parent >= 0 ? view.root.parent : null);
$("hub").onclick = () => {
  if (loading || selected != null) {pinned = selected = hovered = null;details();}
  else $("parent").click();
};
$("less").onclick = ()=>{if (!busy()) {levels--;request();}};
$("more").onclick = ()=>{if (!busy()) {levels++;request();}};
$("contents").onclick = ()=>{if (!busy()) {resetFilter();request();}};
$("largest").onclick = ()=>{if (!busy()) {resetFilter();largest=true;request();}};
$("query").oninput = ()=>{
  clearTimeout(searchTimer);
  offset = 0;
  selected = null;
  details();
  searchTimer = setTimeout(request,160);
};
$("delete").onclick = ()=>queue(pathItem());
$("undo").onclick = () => restore([...pending.keys()].at(-1));
$("discard").onclick = discard;
$("apply").onclick = $("pending").onclick = review;
$("errors").onclick = ()=>dialog("Partial scan",["Some locations could not be read. Totals exclude their unreadable contents.",...view.skipped]);
window.addEventListener("keydown",e=>{
  if (modal.open || applying) return;
  const mod = e.metaKey || e.ctrlKey;
  if (mod && e.key.toLowerCase() === "o") {e.preventDefault(); $("choose").click(); return;}
  if (mod && e.key.toLowerCase() === "f" && current && !loading) {e.preventDefault(); $("query").focus();return;}
  if (e.target instanceof HTMLInputElement || e.repeat) return;
  if (e.key === "Escape") {
    if (loading) stop();
    else {selected = hovered = null;details();}
  }
  if (busy()) return;
  if (e.key === "Delete" || e.key === "Backspace") {
    e.preventDefault();
    queue(focused());
  }
  if (mod && ["[","]","ArrowUp"].includes(e.key)) {
    e.preventDefault();
    $({"[":"back","]":"forward",ArrowUp:"parent"}[e.key]).click();
  }
});
window.addEventListener("beforeunload",e=>{
  if (applying || pending.size) { e.preventDefault(); e.returnValue = true; }
});
window.addEventListener("dragover",e=>{
  if (!e.dataTransfer.types.includes("Files")) return;
  e.preventDefault();
  if (!busy() && !modal.open) $("drop").hidden=false;
});
window.addEventListener("dragleave",e=>{if (!e.relatedTarget) $("drop").hidden=true;});
window.addEventListener("drop",async e=>{
  e.preventDefault();
  $("drop").hidden=true;
  if (busy() || modal.open) return;
  try {
    const item = e.dataTransfer.items[0];
    if (!item?.getAsFileSystemHandle) return notice("Use Choose folder to scan in this browser.");
    const handle = await item.getAsFileSystemHandle();
    if (!handle) return nativeInstall(true);
    if (handle?.kind === "directory") return scan({handle});
  } catch (error) {
    if (accessBlocked(error) || error.name === "AbortError") return nativeInstall(true);
  }
  notice("Drop one folder in desktop Chrome or Edge, or use Choose folder.");
});
$("info").onclick = ()=>{
  const link = el("a","All apps ↗");
  link.href = "/apps";
  dialog("Drive Viewer",[
    "Choose a folder or drop a drive or folder here. Your files and the scan results stay on your device.",
    "Each ring is one level deeper. Wider slices use more space. Click a folder to explore, a striped slice to list smaller items, or the center to go up. During a scan, click to pin a slice.",
    "Browsers may restrict drive roots and protected folders. Sizes are file lengths, including separate copies of linked files. Paths start at the selected folder. Drive capacity and free space are unavailable.",
    "In supported browsers, select a file or open a folder and press Delete to queue it. Queued items turn dark gray. Undo removes the most recent change. Discard all clears the queue. Review and confirm Apply to permanently delete. Avoid folders containing links to other locations. Other browsers offer read-only scans.",
    link], [["Close"],["Download for Mac",()=>nativeInstall()]]);
};
const mac = /^Mac/i.test(navigator.userAgentData?.platform || navigator.platform) && navigator.maxTouchPoints <= 1;
let installPrompt;
const standalone = matchMedia("(display-mode: standalone)");
$("install").hidden = !mac && (standalone.matches || !!navigator.standalone);
if (mac) $("install").replaceChildren(icon("download"),"Download for Apple Silicon");
$("install").setAttribute("aria-label",mac ? "Download for Apple Silicon" : "Download web app");
addEventListener("beforeinstallprompt",e=>{e.preventDefault();if (!mac) installPrompt=e;});
addEventListener("appinstalled",()=>{if (!mac) $("install").hidden=true;});
$("install").onclick=async()=>{
  if (mac) return nativeInstall();
  if (!installPrompt) return dialog("Download Drive Viewer",["Use your browser’s Install app or Add to Home Screen option. On a computer, open this page in Chrome or Edge and select the install icon in the address bar."]);
  const prompt = installPrompt;
  installPrompt=null;
  await prompt.prompt();
};
if ("serviceWorker" in navigator) {
  navigator.serviceWorker.register("/app/drive-viewer-sw.js",{scope:"/app/drive-viewer",updateViaCache:"none"})
    .then(()=>navigator.serviceWorker.ready).then(()=>{$("offline").textContent="Offline ready";})
    .catch(()=>{$("offline").textContent="Online only";});
}
