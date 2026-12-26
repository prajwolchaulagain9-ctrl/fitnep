import { join } from "node:path";
import { Worker } from "node:worker_threads";
import { v2 as cloudinary, type UploadApiResponse } from "cloudinary";
import sharp from "sharp";

import { cloudinaryCredentialsFromEnv, type CloudinaryCredentials } from "./cloudinary_photo_storage";
import { photoContentType } from "./private_records";
import {
  readSupportChatAttachmentDetails, supportChatAttachmentExtensions, type SupportChatAttachmentDetails,
} from "./support_chat_messages";

export const maxSupportChatAttachmentBytes = 5 * 1024 * 1024;
const maxImagePixels = 16_000_000;
const pdfValidationTimeoutMs = 5_000;

export class SupportChatAttachmentError extends Error {
  constructor(readonly status: 400 | 404 | 413 | 503, message: string,
    readonly code?: "attachment-storage-unavailable" | "attachment-storage-not-configured",
    readonly providerStatus?: number) {
    super(message);
  }
}

function invalidFile() {
  return new SupportChatAttachmentError(400, "Choose a valid photo, PDF, text file or voice recording.");
}

function oversizedFile() {
  return new SupportChatAttachmentError(413, "Chat attachments must be 5 MiB or smaller.");
}

function invalidPdf() {
  return new SupportChatAttachmentError(400, "Choose a readable PDF without active content or embedded files.");
}

export function attachmentNotFound() {
  return new SupportChatAttachmentError(404, "Attachment not found.");
}

function unavailable(providerStatus?: number) {
  return new SupportChatAttachmentError(503, "Attachment storage is temporarily unavailable.",
    "attachment-storage-unavailable", providerStatus);
}

export function attachmentStorageNotConfigured() {
  return new SupportChatAttachmentError(503, "Attachment storage is not configured on the FitNep server.",
    "attachment-storage-not-configured");
}

export async function prepareSupportChatAttachment(
  fileName: unknown, contentType: unknown, body: unknown,
): Promise<{ bytes: Buffer; details: SupportChatAttachmentDetails }> {
  if (!Buffer.isBuffer(body) || !body.length) throw invalidFile();
  if (body.length > maxSupportChatAttachmentBytes) throw oversizedFile();
  const details = readSupportChatAttachmentDetails({
    file_name: fileName,
    content_type: contentType,
    size_bytes: body.length,
  });
  if (!details) throw invalidFile();
  const extension = supportChatAttachmentExtensions[details.content_type];
  const name = details.file_name.toLowerCase();
  if (!name.endsWith(`.${extension}`) &&
      !(details.content_type === "image/jpeg" && name.endsWith(".jpeg"))) {
    throw invalidFile();
  }

  let bytes: Buffer;
  if (details.content_type === "application/pdf") {
    bytes = await preparePdf(body);
  } else if (details.content_type === "audio/wav") {
    if (!isVoiceRecording(body)) throw invalidFile();
    bytes = body;
  } else if (details.content_type === "text/plain") {
    if (body.length > 128 * 1024) throw new SupportChatAttachmentError(413, "Text files must be 128 KiB or smaller.");
    if (!isPlainText(body)) throw invalidFile();
    bytes = body;
  } else {
    if (photoContentType(body) !== details.content_type) throw invalidFile();
    try {
      // Decode the whole picture and keep only the pixels and their orientation.
      const image = sharp(body, { limitInputPixels: maxImagePixels, failOn: "warning" });
      if (((await image.metadata()).pages ?? 1) > 1) throw invalidFile();
      bytes = await image.autoOrient().toBuffer();
    } catch {
      throw invalidFile();
    }
  }
  if (bytes.length > maxSupportChatAttachmentBytes) throw oversizedFile();
  return { bytes, details: { ...details, size_bytes: bytes.length } };
}

function isPlainText(bytes: Buffer): boolean {
  if (bytes.length > 128 * 1024) return false;
  try {
    const text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    return Boolean(text.trim()) && !/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F]/u.test(text);
  } catch {
    return false;
  }
}

/** The app generates a canonical WAV containing only mono PCM samples. */
function isVoiceRecording(bytes: Buffer): boolean {
  if (bytes.length <= 44 || bytes.toString("ascii", 0, 4) !== "RIFF" ||
      bytes.toString("ascii", 8, 16) !== "WAVEfmt " || bytes.toString("ascii", 36, 40) !== "data") return false;
  const samples = bytes.length - 44;
  const sampleRate = bytes.readUInt32LE(24);
  return bytes.readUInt32LE(4) === bytes.length - 8 && bytes.readUInt32LE(16) === 16 &&
    bytes.readUInt16LE(20) === 1 && bytes.readUInt16LE(22) === 1 && sampleRate >= 8000 && sampleRate <= 48000 &&
    bytes.readUInt32LE(28) === sampleRate * 2 && bytes.readUInt16LE(32) === 2 &&
    bytes.readUInt16LE(34) === 16 && bytes.readUInt32LE(40) === samples &&
    samples % 2 === 0 && samples <= sampleRate * 2 * 45;
}

function preparePdf(bytes: Buffer): Promise<Buffer> {
  // Keep untrusted PDF parsing off the API event loop and bound its runtime.
  return new Promise((resolve, reject) => {
    const worker = new Worker(join(__dirname, "support_chat_pdf_worker.js"), {
      workerData: { bytes, maxOutputBytes: maxSupportChatAttachmentBytes },
      resourceLimits: { maxOldGenerationSizeMb: 64, stackSizeMb: 4 },
    });
    const timeout = setTimeout(() => {
      reject(invalidPdf());
      void worker.terminate();
    }, pdfValidationTimeoutMs);
    worker.once("message", (value: unknown) => {
      clearTimeout(timeout);
      if (value instanceof Uint8Array && value.byteLength <= maxSupportChatAttachmentBytes) resolve(Buffer.from(value));
      else if (value === "too-large") reject(oversizedFile());
      else reject(invalidPdf());
    });
    worker.once("error", () => {
      clearTimeout(timeout);
      reject(invalidPdf());
    });
    worker.once("exit", () => {
      clearTimeout(timeout);
      reject(invalidPdf());
    });
  });
}

function attachmentPublicId(assetId: string, contentType: SupportChatAttachmentDetails["content_type"]): string {
  if (!/^[a-f0-9]{64}$/.test(assetId)) throw unavailable();
  return `fitnep-chat-attachment-${assetId}.${supportChatAttachmentExtensions[contentType]}`;
}

export interface SupportChatAttachmentStorage {
  read(assetId: string, details: SupportChatAttachmentDetails): Promise<Buffer>;
  write(assetId: string, fileName: string, contentType: string, body: Buffer): Promise<SupportChatAttachmentDetails>;
}

export class CloudinarySupportChatAttachmentStorage implements SupportChatAttachmentStorage {
  constructor(private readonly credentials: CloudinaryCredentials) {}

  async write(assetId: string, fileName: unknown, contentType: unknown, body: unknown): Promise<SupportChatAttachmentDetails> {
    if (!/^[a-f0-9]{64}$/.test(assetId)) throw unavailable();
    const { bytes, details } = await prepareSupportChatAttachment(fileName, contentType, body);
    const publicId = attachmentPublicId(assetId, details.content_type);
    const result = await new Promise<UploadApiResponse>((resolve, reject) => {
      const upload = cloudinary.uploader.upload_stream({
        ...this.credentials,
        // Raw storage preserves the validated bytes, including PDFs.
        resource_type: "raw",
        type: "authenticated",
        asset_folder: "fitnep",
        use_asset_folder_as_public_id_prefix: false,
        public_id: publicId,
        overwrite: false,
        timeout: 12_000,
        disable_promises: true,
      }, (error, result) => {
        if (error || !result) {
          const status = error?.http_code;
          reject(unavailable(typeof status === "number" && status >= 400 && status <= 599 ? status : undefined));
        }
        else resolve(result);
      });
      upload.on("error", () => reject(unavailable()));
      upload.end(bytes);
    }).catch(error => {
      throw error instanceof SupportChatAttachmentError ? error : unavailable();
    });
    const confirmed = (asset: UploadApiResponse) =>
      asset.public_id === publicId && asset.type === "authenticated" && asset.resource_type === "raw" &&
      Number.isSafeInteger(asset.bytes) && asset.bytes > 0 && asset.bytes <= maxSupportChatAttachmentBytes;
    if (result.existing === true) {
      // Some existing-asset responses omit details. Confirm them through the private Admin API.
      const asset = confirmed(result) ? result : await cloudinary.api.resource(publicId, {
        ...this.credentials, resource_type: "raw", type: "authenticated", timeout: 12_000,
      }).catch(() => { throw unavailable(); });
      if (!asset || !confirmed(asset)) throw unavailable();
      return { ...details, size_bytes: asset.bytes };
    }
    if (!confirmed(result) || result.bytes !== bytes.length) throw unavailable();
    return details;
  }

  async read(assetId: string, details: SupportChatAttachmentDetails): Promise<Buffer> {
    const { size_bytes: size, content_type: contentType } = details;
    if (!Number.isSafeInteger(size) || size < 1 || size > maxSupportChatAttachmentBytes) throw unavailable();

    try {
      // The download URL is only used by this server. Raw IDs include the file extension.
      const url = cloudinary.url(attachmentPublicId(assetId, contentType), {
        ...this.credentials,
        resource_type: "raw", type: "authenticated", secure: true, sign_url: true,
      });
      const response = await fetch(url, { signal: AbortSignal.timeout(12_000), redirect: "error" });
      if (!response.ok || !response.body || Number(response.headers.get("content-length")) > size) {
        await response.body?.cancel();
        if (response.status === 404) throw attachmentNotFound();
        throw unavailable();
      }

      const reader = response.body.getReader();
      const bytes = Buffer.alloc(size);
      let offset = 0;
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        if (offset + value.byteLength > size) {
          await reader.cancel();
          throw unavailable();
        }
        bytes.set(value, offset);
        offset += value.byteLength;
      }
      const matchesType = contentType === "application/pdf" ? bytes.subarray(0, 5).equals(Buffer.from("%PDF-"))
        : contentType === "audio/wav" ? isVoiceRecording(bytes)
        : contentType === "text/plain" ? isPlainText(bytes)
        : photoContentType(bytes) === contentType;
      if (offset !== size || !matchesType) throw unavailable();
      return bytes;
    } catch (error) {
      if (error instanceof SupportChatAttachmentError) throw error;
      throw unavailable();
    }
  }
}

export function cloudinarySupportChatAttachmentStorageFromEnv(
  url = process.env.CLOUDINARY_URL,
): CloudinarySupportChatAttachmentStorage | undefined {
  const credentials = cloudinaryCredentialsFromEnv(url);
  return credentials ? new CloudinarySupportChatAttachmentStorage(credentials) : undefined;
}
