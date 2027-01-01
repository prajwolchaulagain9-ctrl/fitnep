import assert from "node:assert/strict";
import { it } from "node:test";
import { PDFDocument } from "pdf-lib";
import sharp from "sharp";

import {
  maxSupportChatAttachmentBytes, prepareSupportChatAttachment, SupportChatAttachmentError,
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

// Regression protection: the file's real content must match its name and type, so a disguised or oversized
// file never reaches the other person.
it("Given empty, oversized, unsupported, mismatched or corrupt images, when chat uploads run, then validation rejects them", async () => {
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

// Regression protection: a PDF can carry scripts or hidden files. Such a file must be refused before anyone
// can open it.
it("Given malformed or active PDFs, when chat uploads run, then validation rejects them before storage", async () => {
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
