import { cp, mkdir, rm } from "node:fs/promises";

const publicFiles = [
  "index.html",
  "member.html",
  "member-profile.html",
  "ai-assistant.html",
  "ai-knowledge.html",
  "nextdoor-community.css",
  "device-security.js",
  "sw.js",
  "20261205_233757.gif",
  "nav-icons.gif"
];

await rm("dist", { recursive: true, force: true });
await mkdir("dist", { recursive: true });

for (const file of publicFiles) {
  await cp(file, `dist/${file}`);
}

console.log(`Prepared ${publicFiles.length} public website files in dist/.`);
