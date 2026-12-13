// One worker owns each scan. Only visible rows and slices cross to the page.
const nodes = [];
const skipped = [];
let skippedCount = 0;
let source, sample;
let scanning = true;
let lastFrame = 0;
const start = performance.now();

function add(parent, name, folder, size = 0, modified = 0) {
  const id = nodes.length;
  const entry = { id, parent, name, size, modified, files: folder ? 0 : 1, folders: 0,
    depth: parent < 0 ? 0 : nodes[parent].depth + 1, children: folder ? [] : null };
  nodes.push(entry);
  if (parent === -1) return id;
  nodes[parent].children.push(id);
  let child = entry;
  for (let p = nodes[parent]; p; p = nodes[p.parent]) {
    p.size += size;
    if (folder) p.folders++;
    else p.files++;
    // A bounded preview lets a huge flat directory grow without repeated full sorts.
    if (size && p.depth < 5) {
      const leaders = p.leaders ??= [];
      if (leaders.length < 32 || child.size > nodes[leaders.at(-1)].size || child.children) {
        const i = child.children ? leaders.indexOf(child.id) : -1;
        if (i !== -1) leaders.splice(i, 1);
        const next = leaders.findIndex(x => nodes[x].size < child.size);
        if (next === -1) leaders.push(child.id);
        else leaders.splice(next, 0, child.id);
        if (leaders.length > 32) leaders.pop();
      }
    }
    child = p;
  }
  return id;
}

function chain(id) {
  const ids = [];
  for (let node = nodes[id]; node; node = nodes[node.parent]) ids.push(node.id);
  return ids.reverse();
}
function path(id) { return chain(id).map(x => nodes[x].name).join("/"); }
function info(id) {
  const n = nodes[id];
  return { id, name: n.name, size: n.size, folder: !!n.children, files: n.files, folders: n.folders,
    incomplete: !!n.incomplete, parent: n.parent, chain: chain(id), path: path(id) };
}
function compare(a, b) {
  return nodes[b].size - nodes[a].size || nodes[a].name.localeCompare(nodes[b].name);
}

function report(parent, name, error) {
  if (skipped.length < 30) skipped.push(path(parent) + (name ? "/" + name : "") + " — " + error.name);
  skippedCount++;
  for (const id of chain(parent)) nodes[id].incomplete = true;
}

function progress(id) {
  if (performance.now() - lastFrame < 180) return;
  lastFrame = performance.now();
  view({folder: 0, levels: 5, reading: path(id)});
}

async function readDirectory(root) {
  const stack = [[root, 0]];
  while (stack.length) {
    const [directory, parent] = stack.pop();
    let batch = [];
    async function flush() {
      const files = await Promise.all(batch.map(async handle => {
        try { return await handle.getFile(); }
        catch (error) { report(parent, handle.name, error); return null; }
      }));
      for (const file of files) if (file) add(parent, file.name, false, file.size, file.lastModified);
      batch = [];
      progress(parent);
    }
    try {
      for await (const handle of directory.values()) {
        if (handle.kind === "directory") {
          stack.push([handle, add(parent, handle.name, true)]);
          progress(parent);
        } else {
          batch.push(handle);
          if (batch.length === 24) await flush();
        }
      }
    } catch (error) {
      if (!parent) throw error;
      report(parent, "", error);
    }
    if (batch.length) await flush();
  }
}

function readFiles(files) {
  const paths = new Map([["", 0]]);
  for (const file of files) {
    const parts = file.webkitRelativePath.split("/").slice(1, -1);
    let parent = 0;
    let key = "";
    for (const part of parts) {
      key += "/" + part;
      if (!paths.has(key)) paths.set(key, add(parent, part, true));
      parent = paths.get(key);
    }
    add(parent, file.name, false, file.size, file.lastModified);
    progress(parent);
  }
}

function example() {
  const groups = [
    ["Photos", 152.4, ["Travel", "Family", "Landscapes", "Portraits", "Exports", "Favorites"], "jpg"],
    ["Movies", 96.8, ["Short films", "Footage", "Trailers", "Renders", "Clips"], "mov"],
    ["Projects", 66.7, ["Studio", "Portfolio", "Archive", "Research", "Design system"], "zip"],
    ["Music", 35.3, ["Albums", "Playlists", "Recordings", "Live"], "flac"],
    ["Documents", 28.4, ["Work", "Personal", "Books", "Receipts"], "pdf"],
    ["Design", 21.9, ["Mockups", "Brand", "Illustrations"], "psd"],
    ["Archives", 16.7, ["Projects", "Backups", "Photos"], "zip"],
    ["Downloads", 8.5, ["Installers", "Updates", "Fonts"], "dmg"],
    ["Podcasts", 4.2, ["Design", "Technology", "History"], "mp3"],
  ];
  function split(parent, size, names, ext, depth) {
    const weights = names.map((_, i) => (names.length - i) ** (1.1 + parent % 5 / 3));
    const total = weights.reduce((a, b) => a + b);
    let left = size;
    names.forEach((name, i) => {
      const amount = i === names.length - 1 ? left : Math.round(size * weights[i] / total);
      left -= amount;
      if (depth >= 4 || (depth > 1 && (i + parent) % 5 === 0)) {
        const count = ext === "jpg" ? 30 : 5;
        const bytes = Math.floor(amount / count);
        for (let j = 0; j < count; j++) add(parent, name + "-" + (j+1) + "." + ext, false,
          j === 0 ? amount - bytes * (count - 1) : bytes);
      } else {
        const id = add(parent, name, true);
        const sub = depth === 1 ? ["2026", "2025", "2024", "2023"] :
          depth === 2 ? ["Spring", "Summer", "Autumn", "Winter"] : ["Originals", "Edited", "Shared"];
        split(id, amount, sub, ext, depth + 1);
      }
    });
  }
  for (const [name, gb, names, ext] of groups) split(add(0, name, true), Math.round(gb * 1e9), names, ext, 1);
}

async function scan({handle, files, demo}) {
  source = handle;
  sample = demo === true;
  const name = demo ? "Media SSD" : handle ? handle.name : files[0].webkitRelativePath.split("/")[0];
  add(-1, name || "Selected folder", true);
  if (demo) example();
  else if (handle) await readDirectory(handle);
  else readFiles(files);
  for (const node of nodes) {
    if (!node.children) continue;
    node.children.sort(compare);
    delete node.leaders;
  }
  scanning = false;
  view({folder: 0, levels: 5, elapsed: performance.now() - start});
}

// Keep a bounded, ranked result set even for very common search terms.
function find(folder, query) {
  const matches = [];
  let count = 0;
  const stack = [folder];
  while (stack.length) {
    for (const id of nodes[stack.pop()].children) {
      const item = nodes[id];
      if (item.children) stack.push(id);
      if (query ? !item.name.toLowerCase().includes(query) : item.children) continue;
      count++;
      if (matches.length === 200 && compare(id, matches[199]) >= 0) continue;
      let lo = 0, hi = matches.length;
      while (lo < hi) {
        const mid = (hi + lo) >> 1;
        if (compare(id, matches[mid]) < 0) hi = mid;
        else lo = mid + 1;
      }
      matches.splice(lo, 0, id);
      if (matches.length > 200) matches.pop();
    }
  }
  return {matches, count};
}

function view({folder, levels, query = "", largest = false, offset = 0, reading, elapsed, token}) {
  const root = nodes[folder];
  const arcs = [];
  const visible = new Map();
  const include = id => {
    if (!visible.has(id)) visible.set(id, info(id));
    return visible.get(id);
  };
  const ranked = node => scanning ? node.leaders || [] : node.children;
  const colors = new Map(ranked(root).slice(0, 501).map((id, i) => [id, scanning ? id - 1 : i]));
  function ring(node, start, depth, color) {
    if (depth >= levels || !node.size || !node.children) return;
    const candidates = ranked(node);
    const ids = [];
    for (const id of candidates) {
      if (!nodes[id].size || (ids.length && nodes[id].size / root.size < 0.002)) break;
      ids.push(id);
    }
    if (scanning) ids.sort((a,b) => a-b);
    let angle = start;
    let rest = node.size;
    for (const id of ids) {
      const item = include(id);
      const hue = depth === 0 ? colors.get(id) : color;
      const end = angle + item.size / root.size;
      arcs.push({id, start: angle, end, depth, color: hue});
      ring(nodes[id], angle, depth + 1, hue);
      angle = end;
      rest -= item.size;
    }
    if (rest > 0) {
      const id = -node.id - 1;
      visible.set(id, {...info(node.id), id, size: rest, name: "Other items", group: node.id, offset: ids.length});
      arcs.push({id, depth, start: angle, end: start + node.size / root.size, color: depth ? color : -1});
    }
  }
  ring(root, 0, 0, -1);
  const filtered = !!query || largest;
  const {matches, count} = filtered ? find(folder, query.toLowerCase()) :
    {matches: ranked(root), count: ranked(root).length};
  const rows = matches.slice(offset, offset + 200).map(id => {
    const item = include(id);
    const top = item.chain[item.chain.indexOf(folder)+1];
    return {id, color: colors.get(top) ?? -1};
  });
  if (scanning && visible.has(-1)) rows.push({id: -1, color: -1});
  postMessage({type:"view", token, scanning, reading, elapsed, arcs, rows, count, filtered,
    root: info(folder), crumbs: chain(folder).map(id => ({id, name:nodes[id].name})),
    items:[...visible.values()], skippedCount, skipped: scanning ? [] : skipped});
}

// Never recursively delete a directory by name. Preflight its entire scanned
// subtree, then remove individual verified files and finally empty folders.
async function verify(parent, id) {
  const n = nodes[id];
  if (n.incomplete || n.deleted || n.parent < 0) throw Error("Incomplete or unavailable item");
  if (n.children) {
    const dir = await parent.getDirectoryHandle(n.name);
    const expected = new Set(n.children.map(child => nodes[child].name));
    for await (const name of dir.keys()) if (!expected.delete(name)) throw Error("Folder contents changed");
    if (expected.size) throw Error("Folder contents changed");
    return dir;
  }
  const file = await (await parent.getFileHandle(n.name)).getFile();
  if (file.size !== n.size || file.lastModified !== n.modified) throw Error("File changed since the scan");
}

async function visit(parent, id, remove) {
  const n = nodes[id];
  const dir = sample ? !!n.children : await verify(parent, id);
  if (dir) for (const child of [...n.children]) await visit(dir, child, remove);
  if (!remove) return;
  if (!sample) await parent.removeEntry(n.name);
  n.deleted = true;
  for (let p = nodes[n.parent]; p; p = nodes[p.parent]) {
    if (dir) p.folders--;
    else { p.files--; p.size -= n.size; }
  }
}

async function apply(ids, folder) {
  if (scanning || (!sample && (!source || await source.queryPermission({mode:"readwrite"}) !== "granted"))) {
    throw Error("Write access is required to apply deletions.");
  }
  const errors = [];
  for (const id of ids) {
    if (!nodes[id] || id <= 0) throw Error("Invalid deletion target");
    try {
      let parent = source;
      if (!sample) for (const p of chain(id).slice(1,-1)) parent = await parent.getDirectoryHandle(nodes[p].name);
      await visit(parent, id, false);
      await visit(parent, id, true);
    } catch (error) { errors.push(path(id) + " — " + error.message); }
  }
  for (const n of nodes) if (n.children && !n.deleted) {
    n.children = n.children.filter(child => !nodes[child].deleted).sort(compare);
  }
  while (nodes[folder].deleted) folder = nodes[folder].parent;
  postMessage({type:"applied", folder, errors});
}

self.onmessage = async ({data}) => {
  try {
    if (data.type === "scan") await scan(data);
    if (data.type === "view" && !scanning) view(data);
    if (data.type === "apply") await apply(data.ids, data.folder);
  } catch (error) { postMessage({type:"error", message:error.message}); }
};
