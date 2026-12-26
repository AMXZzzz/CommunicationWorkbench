const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const syncRelease = require("../installer/sync-release-readme.cjs");

const base = "https://github.com/AMXZzzz/CommunicationWorkbench/releases";
const original = {
  readme: fs.readFileSync(path.join(__dirname, "../README.md"), "utf8"),
  badge: fs.readFileSync(path.join(__dirname, "../docs/screenshots/badge-version.svg"), "utf8")
};
function published(version) {
  const tag = "v" + version;
  const files = ["CommunicationWorkbench-Setup-" + version + ".exe",
    "CommunicationWorkbench-Windows-x64-" + version + ".zip", "Workbench.vsix"];
  return {tag_name: tag, assets: files.map(name => ({
    name, state: "uploaded", size: 42, browser_download_url: base + "/download/" + tag + "/" + name
  }))};
}

let page = original;
for (const version of ["1.0.42", "1.0.100", "2.0.0"]) {
  const release = published(version);
  page = syncRelease(page.readme, page.badge, release);
  for (const file of release.assets.slice(0, 2)) assert.ok(page.readme.includes(file.browser_download_url));
  assert.ok(page.readme.includes(base + "/latest/download/Workbench.vsix"));
  assert.deepEqual(page.badge.match(/\bv\d+\.\d+\.\d+\b/g), Array(3).fill(release.tag_name));
  assert.deepEqual(syncRelease(page.readme, page.badge, release), page);
}
const release = published("2.0.1");
for (const changes of [{draft:true}, {prerelease:true}, {tag_name:"v2.0.1-rc"}, {assets:release.assets.slice(1)}])
  assert.throws(() => syncRelease(page.readme, page.badge, {...release, ...changes}));
release.assets[1].state = "starter";
assert.throws(() => syncRelease(page.readme, page.badge, release));
console.log("Release README checks passed");
