import fs from "node:fs/promises";
import path from "node:path";

const key = process.env.CHATX_IMAGE_API_KEY;
if (!key) throw new Error("CHATX_IMAGE_API_KEY is required");
const endpoint = process.env.CHATX_IMAGE_ENDPOINT;
const model = process.env.CHATX_IMAGE_MODEL;
if (!endpoint || !model) throw new Error("CHATX_IMAGE_ENDPOINT and CHATX_IMAGE_MODEL are required");

const response = await fetch(endpoint, {
  method: "POST",
  headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
  signal: AbortSignal.timeout(240_000),
  body: JSON.stringify({
    model,
    prompt: "A tiny bright orange fox sitting beside a blue wildflower on a clean cream background, editorial illustration, no text.",
    size: "1024x1024",
    n: 1,
  }),
});

if (!response.ok) {
  console.error(`Image endpoint returned HTTP ${response.status}. The response body was withheld.`);
  process.exit(1);
}

const payload = await response.json();
let image;
if (payload.data?.[0]?.b64_json) image = Buffer.from(payload.data[0].b64_json, "base64");
else if (payload.data?.[0]?.url) {
  const download = await fetch(payload.data[0].url, { signal: AbortSignal.timeout(120_000) });
  if (!download.ok) throw new Error(`Generated image download returned HTTP ${download.status}`);
  image = Buffer.from(await download.arrayBuffer());
}
if (!image?.length) throw new Error("The endpoint returned no image data");

const output = path.resolve(process.env.CHATX_IMAGE_OUTPUT ?? "artifacts/gpt-image-e2e.png");
await fs.mkdir(path.dirname(output), { recursive: true });
await fs.writeFile(output, image);
console.log(`Image generation succeeded; saved ${image.length} bytes to ${output}`);
