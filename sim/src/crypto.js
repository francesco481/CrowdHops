import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';

export function encryptPosition(id, position, key) {
  const nonce = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, nonce);
  cipher.setAAD(Buffer.from('positions:' + id));
  const blob = Buffer.concat([
    nonce, cipher.update(JSON.stringify(position)), cipher.final(), cipher.getAuthTag()
  ]).toString('base64');
  return { _id: id, v: 1, blob };
}

export function decryptPosition(doc, key) {
  if (doc?.v !== 1 || typeof doc.blob !== 'string') return;
  const bytes = Buffer.from(doc.blob, 'base64');
  if (bytes.length < 28 || bytes.toString('base64') !== doc.blob) return;
  try {
    const cipher = createDecipheriv('aes-256-gcm', key, bytes.subarray(0, 12));
    cipher.setAAD(Buffer.from('positions:' + doc._id));
    cipher.setAuthTag(bytes.subarray(-16));
    return JSON.parse(Buffer.concat([
      cipher.update(bytes.subarray(12, -16)), cipher.final()
    ]).toString());
  } catch {
    // Releul primește și documente din alte grupuri.
    return undefined;
  }
}
