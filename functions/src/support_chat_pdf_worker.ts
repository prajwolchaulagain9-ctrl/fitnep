import { parentPort, workerData } from "node:worker_threads";
import { PDFArray, PDFDict, PDFDocument, PDFName, PDFObject, PDFRawStream } from "pdf-lib";

const activeKeys = new Set([
  "AA", "AcroForm", "AF", "Collection", "EF", "EmbeddedFiles", "JavaScript", "JS", "OpenAction",
  "RichMediaContent", "RichMediaSettings", "XFA",
]);
const activeTypes = new Set(["Action", "EmbeddedFile", "Filespec"]);
const activeSubtypes = new Set(["3D", "FileAttachment", "Movie", "RichMedia", "Screen", "Sound"]);
const externalActions = new Set([
  "GoToE", "GoToR", "Hide", "ImportData", "JavaScript", "Launch", "Movie", "Named",
  "Rendition", "ResetForm", "SetOCGState", "Sound", "SubmitForm", "URI",
]);

function name(value: PDFObject | undefined): string {
  return value instanceof PDFName ? value.decodeText() : "";
}

function isPassive(document: PDFDocument): boolean {
  // The parser resolves escaped names and expands compressed object dictionaries.
  // All indirect objects are checked, so references do not need recursive traversal.
  const pending = document.context.enumerateIndirectObjects().map(([, object]: [unknown, PDFObject]) => object);
  while (pending.length) {
    const object = pending.pop();
    const dictionary = object instanceof PDFRawStream ? object.dict : object;
    if (dictionary instanceof PDFDict) {
      if ((object instanceof PDFRawStream && dictionary.has(PDFName.of("F"))) ||
          activeTypes.has(name(dictionary.lookup(PDFName.of("Type")))) ||
          activeSubtypes.has(name(dictionary.lookup(PDFName.of("Subtype")))) ||
          externalActions.has(name(dictionary.lookup(PDFName.of("S"))))) {
        return false;
      }
      for (const [key, entry] of dictionary.entries()) {
        if (activeKeys.has(key.decodeText())) return false;
        pending.push(entry);
      }
    } else if (object instanceof PDFArray) {
      for (const entry of object.asArray()) pending.push(entry);
    }
  }
  return true;
}

async function preparePdf({ bytes, maxOutputBytes }: {
  bytes: Uint8Array; maxOutputBytes: number;
}): Promise<Uint8Array | "too-large" | null> {
  const input = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const footer = /startxref\s+(\d+)\s+%%EOF[\t\r\n ]*$/.exec(input.subarray(-2048).toString("latin1"));
  if (!/^%PDF-(?:1\.[0-7]|2\.0)[\r\n]/.test(input.subarray(0, 16).toString("latin1")) ||
      !footer || Number(footer[1]) >= input.length) {
    return null;
  }
  const document = await PDFDocument.load(input, { throwOnInvalidObject: true, updateMetadata: false });
  if (!document.getPageCount() || !isPassive(document)) return null;
  const output = await document.save({ addDefaultPage: false, updateFieldAppearances: false });
  return output.length <= maxOutputBytes ? output : "too-large";
}

void preparePdf(workerData).then(
  result => parentPort?.postMessage(result),
  () => parentPort?.postMessage(null),
);
