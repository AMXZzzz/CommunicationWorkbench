// Use the published release, never the build version: a failed upload must leave
// the last working downloads on the homepage. Run from a default-branch checkout.
const fs = require("node:fs");

function syncRelease(readme, badge, release) {
  const tag = release.tag_name;
  if (release.draft || release.prerelease || !/^v\d+\.\d+\.\d+$/.test(tag))
    throw new Error("Expected a published stable release");
  const version = tag.slice(1);
  const base = readme.match(/href="(https:\/\/github\.com\/[^/"]+\/[^/"]+\/releases)\/latest\/download\/Workbench\.vsix"/)?.[1];
  if (!base) throw new Error("Missing latest VSIX link");

  function download(name) {
    const url = base + "/download/" + tag + "/" + name;
    const asset = release.assets.find(a => a.name === name);
    if (asset?.state !== "uploaded" || asset.browser_download_url !== url || !asset.size)
      throw new Error("Missing or incomplete release asset " + name);
    return url;
  }

  function link(pattern, name) {
    if (readme.match(pattern)?.length !== 1) throw new Error("Expected one README link for " + name);
    readme = readme.replace(pattern, 'href="' + download(name) + '"');
  }

  download("Workbench.vsix");
  link(/href="[^"]+\/CommunicationWorkbench-Setup-[\d.]+\.exe"/g, "CommunicationWorkbench-Setup-" + version + ".exe");
  link(/href="[^"]+\/CommunicationWorkbench-Windows-x64-[\d.]+\.zip"/g, "CommunicationWorkbench-Windows-x64-" + version + ".zip");
  if (!/<text\b[^>]*>v\d+\.\d+\.\d+<\/text>/.test(badge)) throw new Error("Missing version badge text");
  return {readme, badge: badge.replace(/\bv\d+\.\d+\.\d+\b/g, tag)};
}

if (require.main === module) {
  const image = "docs/screenshots/badge-version.svg";
  const result = syncRelease(fs.readFileSync("README.md", "utf8"), fs.readFileSync(image, "utf8"),
    JSON.parse(fs.readFileSync(0, "utf8")));
  fs.writeFileSync("README.md", result.readme);
  fs.writeFileSync(image, result.badge);
}

module.exports = syncRelease;
