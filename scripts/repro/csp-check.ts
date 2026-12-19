// Prints the response headers the real server sends for each seeded html_render page.
// Usage: node scripts/repro/csp-check.ts <baseDir> <port>
// The asset URL is signed the way AssetAccess.issueAssetUrl signs it (HMAC-SHA256, base64url);
// the key file is created first if the server has not needed it yet.
import * as Crypto from "node:crypto";
import * as Fs from "node:fs";
import * as Path from "node:path";

const [baseDir, port] = process.argv.slice(2);
if (!baseDir || !port) throw new Error("usage: csp-check.ts <baseDir> <port>");

const userdata = Path.join(baseDir, "userdata");
const keyPath = Path.join(userdata, "secrets", "asset-access-signing-key.bin");
if (!Fs.existsSync(keyPath)) {
  Fs.mkdirSync(Path.dirname(keyPath), { recursive: true });
  Fs.writeFileSync(keyPath, Crypto.randomBytes(32), { mode: 0o600 });
}
const key = Fs.readFileSync(keyPath);

for (const name of Fs.readdirSync(Path.join(userdata, "attachments")).sort()) {
  if (!name.endsWith(".html")) continue;
  const claims = {
    version: 1,
    kind: "attachment",
    attachmentId: name.slice(0, -".html".length),
    fileName: "page.html",
    mimeType: "text/html",
    expiresAt: Date.now() + 10 * 60 * 1000,
  };
  const payload = Buffer.from(JSON.stringify(claims)).toString("base64url");
  const signature = Crypto.createHmac("sha256", key).update(payload).digest("base64url");
  const url = `http://127.0.0.1:${port}/api/assets/${payload}.${signature}/page.html`;
  const response = await fetch(url);
  const body = await response.text();
  console.log(`# ${name} -> HTTP ${response.status}, ${body.length} bytes`);
  for (const header of ["content-type", "content-security-policy"]) {
    console.log(`${header}: ${response.headers.get(header)}`);
  }
}
