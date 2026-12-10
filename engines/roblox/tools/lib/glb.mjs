// Reading the kit's GLB models in Node, without dependencies: the JSON chunk, the binary chunk, the picture.
import { createHash } from "node:crypto";

export function readGlb(bytes) {
  if (bytes.length < 20 || bytes.toString("latin1", 0, 4) !== "glTF" || bytes.readUInt32LE(4) !== 2) throw new Error("not a glTF 2.0 binary");
  if (bytes.readUInt32LE(8) !== bytes.length) throw new Error("glTF length does not match the file");
  let offset = 12, json = null, bin = null;
  while (offset + 8 <= bytes.length) {
    const length = bytes.readUInt32LE(offset);
    const type = bytes.readUInt32LE(offset + 4);
    const chunk = bytes.subarray(offset + 8, offset + 8 + length);
    if (type === 0x4e4f534a) json = JSON.parse(chunk.toString("utf8"));
    else if (type === 0x004e4942) bin = chunk;
    offset += 8 + length;
  }
  if (!json) throw new Error("no JSON chunk");
  return { json, bin };
}

/** The model's colour picture (the first image), as { bytes, mimeType }, or null. */
export function pictureOf(glb) {
  const image = glb.json.images?.[0];
  if (!image || image.uri !== undefined || image.bufferView === undefined || !glb.bin) return null;
  const view = glb.json.bufferViews[image.bufferView];
  const bytes = glb.bin.subarray(view.byteOffset ?? 0, (view.byteOffset ?? 0) + view.byteLength);
  const mimeType = image.mimeType ?? (bytes[0] === 0xff && bytes[1] === 0xd8 ? "image/jpeg" : bytes[0] === 0x89 ? "image/png" : "");
  if (!/^image\/(jpeg|png)$/.test(mimeType)) return null;
  return { bytes: Buffer.from(bytes), mimeType };
}

export const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");
