import { fetch } from 'expo/fetch';

import { imageUrls, isImageCached, prefetchImages, withCachedImages } from '@/features/prefetch/imageCache';
import { storage } from '@/storage';

jest.mock('expo/fetch', () => ({ fetch: jest.fn() }));

const mockFiles = new Map<string, Uint8Array>();
const mockBase64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));
jest.mock('expo-file-system', () => {
  const join = (...parts: { uri?: string }[] | string[]) =>
    parts.map((part) => (typeof part === 'string' ? part : part.uri)).join('/');
  return {
    Paths: { cache: { uri: 'file:///cache' } },
    Directory: class {
      uri: string;
      constructor(...parts: string[]) {
        this.uri = join(...parts);
      }
      get exists() {
        return true;
      }
      create() {}
    },
    File: class {
      uri: string;
      constructor(...parts: string[]) {
        this.uri = join(...parts);
      }
      get exists() {
        return mockFiles.has(this.uri);
      }
      create() {
        mockFiles.set(this.uri, new Uint8Array());
      }
      write(bytes: Uint8Array) {
        mockFiles.set(this.uri, bytes);
      }
      async base64() {
        return mockBase64(mockFiles.get(this.uri) ?? new Uint8Array());
      }
    },
  };
});

const fetchMock = fetch as jest.Mock;
const PIXEL = new Uint8Array([1, 2, 3]);
const respond = (contentType = 'image/png', bytes = PIXEL, ok = true) => ({ ok, headers: new Headers({ 'content-type': contentType }), bytes: async () => bytes });

const HTML = `<p>Hi</p><img src="https://cdn.example/a.png?x=1&amp;y=2"><td background='https://cdn.example/b.gif'></td><img src="https://cdn.example/a.png?x=1&amp;y=2"><img src="data:image/png;base64,AA">`;

describe('image cache', () => {
  beforeEach(() => {
    mockFiles.clear();
    storage.clearAll();
    fetchMock.mockReset();
  });

  it('finds the remote images of a message once each', () => {
    expect(imageUrls(HTML)).toEqual(['https://cdn.example/a.png?x=1&y=2', 'https://cdn.example/b.gif']);
    expect(imageUrls(HTML, 1)).toEqual(['https://cdn.example/a.png?x=1&y=2']);
  });

  it('downloads images without cookies and puts them in the message as data addresses', async () => {
    fetchMock.mockImplementation(async (url: string) => (url.endsWith('b.gif') ? respond('text/html') : respond('image/png; charset=binary')));
    await prefetchImages(imageUrls(HTML));
    expect(fetchMock).toHaveBeenCalledWith('https://cdn.example/a.png?x=1&y=2', expect.objectContaining({ credentials: 'omit' }));
    expect(isImageCached('https://cdn.example/a.png?x=1&y=2')).toBe(true);
    // Not an image: not kept.
    expect(isImageCached('https://cdn.example/b.gif')).toBe(false);

    const inlined = await withCachedImages(HTML);
    expect(inlined).toContain(`<img src="data:image/png;base64,${mockBase64(PIXEL)}">`);
    expect(inlined).toContain("background='https://cdn.example/b.gif'");
    expect(inlined).not.toContain('cdn.example/a.png');

    fetchMock.mockClear();
    await prefetchImages(imageUrls(HTML));
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it('leaves out images too large to keep', async () => {
    fetchMock.mockResolvedValue(respond('image/jpeg', new Uint8Array(2 * 1024 * 1024)));
    await prefetchImages(['https://cdn.example/huge.jpg']);
    expect(isImageCached('https://cdn.example/huge.jpg')).toBe(false);
  });
});
