import { createHash } from "node:crypto";
import { readFile, readdir, writeFile } from "node:fs/promises";

const directory = new URL("app/drive-viewer/", import.meta.url);
const worker = new URL("app/drive-viewer-sw.js", import.meta.url);
const source = await readFile(worker, "utf8");
const version = (await readFile(new URL("../VERSION", import.meta.url), "utf8")).trim();
if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error("Invalid VERSION");
const index = new URL("index.html", directory);
const html = await readFile(index, "utf8");
const stamped = html.replace(/<span id="version">[^<]*<\/span>/, `<span id="version">v${version}</span>`);
if (stamped !== html) {
  if (process.argv.includes("--check")) throw new Error("Run node web/revision.mjs after changing VERSION");
  await writeFile(index, stamped);
}
const hash = createHash("sha256");
for (const name of (await readdir(directory)).sort()) {
  if (!name.startsWith(".")) hash.update(name).update(await readFile(new URL(name, directory)));
}
const updated = source.replace(/const revision = "[^"]+";/, 'const revision = "' + hash.digest("hex") + '";');
if (updated !== source) {
  if (process.argv.includes("--check")) throw new Error("Run node revision.mjs to refresh the offline cache revision");
  await writeFile(worker, updated);
}
