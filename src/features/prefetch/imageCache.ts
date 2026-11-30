import { fetch } from 'expo/fetch';
import { Directory, File, Paths } from 'expo-file-system';

import { storage } from '@/storage';
import { sha256Hex } from '@/utils/sha256';

/**
 * Remote images of messages, kept on disk for a month so a message downloaded in advance opens
 * with its images. They are put in the message as `data:` addresses, which the reader allows; the
 * reader itself keeps no cache and no cookies. Downloads send no cookies either.
 */
export const IMAGES_PER_MESSAGE = 30;
const MAX_IMAGE_BYTES = 1024 * 1024;
/** Inlined images travel to the web view with the message; past this, the rest load as before. */
const MAX_INLINED_CHARACTERS = 8 * 1024 * 1024;
const KEEP_MS = 30 * 24 * 60 * 60 * 1000;
const TIMEOUT_MS = 15_000;

interface Entry {
  mimeType: string;
  savedAt: number;
}

const ATTRIBUTE = /(<[a-z][a-z0-9]*\b[^>]*?\b(?:src|background)\s*=\s*)(["'])(https?:\/\/[^"'<>\s]+)\2/gi;

const decodeEntities = (value: string) => value.replace(/&amp;|&#38;|&#x26;/gi, '&');
const storageKey = (url: string) => `image1:${sha256Hex(url)}`;

function directory(): Directory {
  const images = new Directory(Paths.cache, 'images');
  if (!images.exists) images.create({ intermediates: true });
  return images;
}

const fileFor = (url: string) => new File(directory(), sha256Hex(url));

/** The image addresses a message loads, without duplicates, at most `limit`. */
export function imageUrls(html: string, limit = IMAGES_PER_MESSAGE): string[] {
  const urls: string[] = [];
  for (const match of html.matchAll(ATTRIBUTE)) {
    const url = decodeEntities(match[3]);
    if (!urls.includes(url)) urls.push(url);
    if (urls.length === limit) break;
  }
  return urls;
}

function entry(url: string): Entry | null {
  const saved = storage.getString(storageKey(url));
  if (!saved) return null;
  const parsed = JSON.parse(saved) as Entry;
  return Date.now() - parsed.savedAt < KEEP_MS ? parsed : null;
}

export function isImageCached(url: string): boolean {
  return entry(url) !== null && fileFor(url).exists;
}

/** Downloads the images not on disk yet, two at a time. Failures are left for the reader to retry. */
export async function prefetchImages(urls: string[]): Promise<void> {
  const missing = urls.filter((url) => !isImageCached(url));
  for (let index = 0; index < missing.length; index += 2) {
    await Promise.all(missing.slice(index, index + 2).map((url) => download(url).catch(() => undefined)));
  }
}

async function download(url: string): Promise<void> {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), TIMEOUT_MS);
  try {
    const response = await fetch(url, { credentials: 'omit', signal: controller.signal });
    const mimeType = response.headers.get('content-type')?.split(';')[0].trim().toLowerCase();
    if (!response.ok || !mimeType?.startsWith('image/')) return;
    const bytes = await response.bytes();
    if (bytes.length === 0 || bytes.length > MAX_IMAGE_BYTES) return;
    const file = fileFor(url);
    if (!file.exists) file.create();
    file.write(bytes);
    storage.set(storageKey(url), JSON.stringify({ mimeType, savedAt: Date.now() } satisfies Entry));
  } finally {
    clearTimeout(timeout);
  }
}

/** The message with the images already on disk put in as `data:` addresses. */
export async function withCachedImages(html: string): Promise<string> {
  const inlined = new Map<string, string>();
  let characters = 0;
  for (const url of imageUrls(html)) {
    const saved = entry(url);
    const file = fileFor(url);
    if (!saved || !file.exists) continue;
    const dataUri = `data:${saved.mimeType};base64,${await file.base64()}`;
    if (characters + dataUri.length > MAX_INLINED_CHARACTERS) break;
    characters += dataUri.length;
    inlined.set(url, dataUri);
  }
  if (inlined.size === 0) return html;
  return html.replace(ATTRIBUTE, (whole, start: string, quote: string, value: string) => {
    const dataUri = inlined.get(decodeEntities(value));
    return dataUri ? `${start}${quote}${dataUri}${quote}` : whole;
  });
}
