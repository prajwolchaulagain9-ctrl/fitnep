import assert from "node:assert/strict";
import { PassThrough } from "node:stream";
import { it } from "node:test";
import { v2 as cloudinary, type UploadApiOptions, type UploadResponseCallback } from "cloudinary";
import { PDFDocument } from "pdf-lib";
import sharp from "sharp";

import {
  cloudinarySupportChatAttachmentStorageFromEnv, maxSupportChatAttachmentBytes,
  prepareSupportChatAttachment, SupportChatAttachmentError,
} from "../src/support_chat_attachment_storage";

const png = async () => sharp({
  create: { width: 4, height: 4, channels: 3, background: "white" },
}).png().toBuffer();

async function pdf(active = false): Promise<Buffer> {
  const document = await PDFDocument.create();
  document.addPage().drawText("Sample care notes");
  if (active) document.addJavaScript("test-action", "void 0;");
  return Buffer.from(await document.save());
}

const attachmentError = (status: number) => (error: unknown) =>
  error instanceof SupportChatAttachmentError && error.status === status;

it("decodes and re-encodes each supported image without metadata", async () => {
  for (const [format, type] of [
    ["jpeg", "image/jpeg"], ["png", "image/png"], ["webp", "image/webp"],
  ] as const) {
    const input = await sharp(await png()).toFormat(format).withMetadata().toBuffer();
    const { bytes, details } = await prepareSupportChatAttachment(`Photo.${format}`, type, input);
    const image = await sharp(bytes).metadata();
    assert.equal(image.format, format);
    assert.equal(image.exif, undefined);
    assert.equal(image.width, 4);
    assert.deepEqual(details, { file_name: `Photo.${format}`, content_type: type, size_bytes: bytes.length });
  }
});

it("rejects empty, oversized, unsupported, mismatched and corrupt image uploads", async () => {
  const input = await png();
  await assert.rejects(prepareSupportChatAttachment("file.png", "image/png", Buffer.alloc(0)), attachmentError(400));
  await assert.rejects(prepareSupportChatAttachment("file.png", "image/png",
    Buffer.alloc(maxSupportChatAttachmentBytes + 1)), attachmentError(413));
  for (const [name, type, bytes] of [
    ["image.svg", "image/svg+xml", Buffer.from("<svg/>")],
    ["../image.png", "image/png", input],
    ["image.png.exe", "image/png", input],
    ["file.jpg", "image/jpeg", input],
    ["file.png", "image/png", input.subarray(0, 14)],
  ] as const) {
    await assert.rejects(prepareSupportChatAttachment(name, type, bytes), attachmentError(400));
  }
});

it("accepts bounded PCM voice messages and plain UTF-8 while rejecting malformed audio and text", async () => {
  const voice = Buffer.alloc(44 + 3200);
  voice.write("RIFF", 0);
  voice.writeUInt32LE(voice.length - 8, 4);
  voice.write("WAVEfmt ", 8);
  voice.writeUInt32LE(16, 16);
  voice.writeUInt16LE(1, 20);
  voice.writeUInt16LE(1, 22);
  voice.writeUInt32LE(16000, 24);
  voice.writeUInt32LE(32000, 28);
  voice.writeUInt16LE(2, 32);
  voice.writeUInt16LE(16, 34);
  voice.write("data", 36);
  voice.writeUInt32LE(3200, 40);
  assert.deepEqual((await prepareSupportChatAttachment("Voice message.wav", "audio/wav", voice)).bytes, voice);
  await assert.rejects(prepareSupportChatAttachment("Voice message.wav", "audio/wav", voice.subarray(0, -2)),
    attachmentError(400));
  const notes = Buffer.from("नमस्ते 👋");
  assert.deepEqual((await prepareSupportChatAttachment("Notes.txt", "text/plain", notes)).bytes, notes);
  await assert.rejects(prepareSupportChatAttachment("Notes.txt", "text/plain", Buffer.from([0x80])),
    attachmentError(400));
});

it("validates and rebuilds a passive PDF", async () => {
  const { bytes, details } = await prepareSupportChatAttachment("Care notes.pdf", "application/pdf", await pdf());
  const saved = await PDFDocument.load(bytes);
  assert.equal(saved.getPageCount(), 1);
  assert.deepEqual(details, { file_name: "Care notes.pdf", content_type: "application/pdf", size_bytes: bytes.length });
});

it("rejects malformed or active PDFs before storage", async () => {
  const input = await pdf();
  for (const bytes of [await png(), input.subarray(0, 40), await pdf(true)]) {
    await assert.rejects(prepareSupportChatAttachment("Notes.pdf", "application/pdf", bytes), attachmentError(400));
  }
  const embedded = await PDFDocument.create();
  embedded.addPage();
  await embedded.attach(Uint8Array.of(1, 2, 3), "extra.txt");
  await assert.rejects(
    prepareSupportChatAttachment("Notes.pdf", "application/pdf", Buffer.from(await embedded.save())),
    attachmentError(400),
  );
});

it("stores only validated bytes under an authenticated, server-derived Cloudinary ID", async t => {
  const attempts: UploadApiOptions[] = [];
  let deliveryType = "authenticated";
  t.mock.method(cloudinary.uploader, "upload_stream", (options: UploadApiOptions, done: UploadResponseCallback) => {
    attempts.push(options);
    const stream = new PassThrough();
    const chunks: Buffer[] = [];
    stream.on("data", (chunk: Buffer) => chunks.push(chunk));
    stream.once("end", () => {
      done(undefined, {
        public_id: options.public_id,
        resource_type: "raw",
        type: deliveryType,
        bytes: Buffer.concat(chunks).length,
      } as Parameters<UploadResponseCallback>[1]);
    });
    return stream;
  });
  const storage = cloudinarySupportChatAttachmentStorageFromEnv("cloudinary://test-key:test-secret@fitnep-example")!;
  const messageId = "a".repeat(64);
  await assert.rejects(storage.write(messageId, "Photo.png", "image/png", Buffer.from("bad")), attachmentError(400));
  await assert.rejects(storage.write("bad/id", "Photo.png", "image/png", await png()), attachmentError(503));
  assert.equal(attempts.length, 0);

  const saved = await storage.write(messageId, "Care notes.pdf", "application/pdf", await pdf());
  assert.deepEqual(attempts.map(({ public_id, type, resource_type, overwrite }) =>
    ({ public_id, type, resource_type, overwrite })), [{
    public_id: `fitnep-chat-attachment-${messageId}.pdf`, type: "authenticated", resource_type: "raw", overwrite: false,
  }]);
  assert.deepEqual(Object.keys(saved).sort(), ["content_type", "file_name", "size_bytes"]);

  deliveryType = "upload";
  await assert.rejects(storage.write("b".repeat(64), "Photo.png", "image/png", await png()), attachmentError(503));
});

it("confirms existing private Cloudinary assets on upload retry", async t => {
  const assetId = "c".repeat(64);
  const publicId = `fitnep-chat-attachment-${assetId}.png`;
  let remotePublicId = publicId;
  t.mock.method(cloudinary.uploader, "upload_stream", (_options: UploadApiOptions, done: UploadResponseCallback) => {
    const stream = new PassThrough();
    stream.resume();
    stream.once("end", () => done(undefined, { existing: true } as unknown as Parameters<UploadResponseCallback>[1]));
    return stream;
  });
  t.mock.method(cloudinary.api, "resource", async (id: string, options: { type: string; resource_type: string }) => {
    assert.equal(id, publicId);
    assert.equal(options.type, "authenticated");
    assert.equal(options.resource_type, "raw");
    return { public_id: remotePublicId, resource_type: "raw", type: "authenticated", bytes: 321 };
  });
  const storage = cloudinarySupportChatAttachmentStorageFromEnv("cloudinary://test-key:test-secret@fitnep-example")!;
  const bytes = await png();
  assert.deepEqual(await storage.write(assetId, "Care.png", "image/png", bytes), {
    file_name: "Care.png", content_type: "image/png", size_bytes: 321,
  });
  remotePublicId = "wrong-id";
  await assert.rejects(storage.write(assetId, "Care.png", "image/png", bytes), attachmentError(503));
});

it("distinguishes a private storage provider failure without returning provider details to chat", async t => {
  t.mock.method(cloudinary.uploader, "upload_stream", (_options: UploadApiOptions, done: UploadResponseCallback) => {
    const stream = new PassThrough();
    stream.resume();
    stream.once("end", () => done({ name: "UploadError", http_code: 502, message: "Provider details" }, undefined));
    return stream;
  });
  const storage = cloudinarySupportChatAttachmentStorageFromEnv("cloudinary://test-key:test-secret@fitnep-example")!;
  await assert.rejects(storage.write("e".repeat(64), "Meal.png", "image/png", await png()), error =>
    error instanceof SupportChatAttachmentError && error.status === 503 &&
    error.code === "attachment-storage-unavailable" && error.providerStatus === 502 &&
    !error.message.includes("Provider details"));
});

it("fetches raw attachments through authenticated Cloudinary URLs without following redirects", async t => {
  const assetId = "d".repeat(64);
  const storage = cloudinarySupportChatAttachmentStorageFromEnv("cloudinary://test-key:test-secret@fitnep-example")!;
  const bytes = await pdf();
  const details = { file_name: "Care.pdf", content_type: "application/pdf" as const, size_bytes: bytes.length };
  let payload = bytes;
  let status = 200;
  t.mock.method(globalThis, "fetch", async (input: string, options: RequestInit) => {
    const url = new URL(input);
    assert.equal(url.origin, "https://res.cloudinary.com");
    assert.match(url.pathname, new RegExp(`^/fitnep-example/raw/authenticated/s--[^/]+--/fitnep-chat-attachment-${assetId}\\.pdf$`));
    assert.equal(options.redirect, "error");
    assert(options.signal instanceof AbortSignal);
    return new Response(Uint8Array.from(payload), { status });
  });
  assert.deepEqual(await storage.read(assetId, details), bytes);

  status = 404;
  await assert.rejects(storage.read(assetId, details), attachmentError(404));
  status = 200;
  for (const invalid of [bytes.subarray(0, -1), Buffer.concat([bytes, Buffer.from("x")]), Buffer.alloc(bytes.length)]) {
    payload = invalid;
    await assert.rejects(storage.read(assetId, details), attachmentError(503));
  }
});
