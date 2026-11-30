import * as Network from 'expo-network';

import { queryClient, queryKeys } from '@/core/queryClient';
import { prefetchImages } from '@/features/prefetch/imageCache';
import { prefetchConversations, resetPrefetcher } from '@/features/prefetch/prefetcher';
import { useSettingsStore } from '@/stores/settingsStore';

import { core, makeEmail, makeThread } from '../../helpers/fixtures';

jest.mock('@/features/prefetch/imageCache', () => ({
  imageUrls: jest.fn(() => ['https://cdn.example/a.png']),
  prefetchImages: jest.fn(async () => undefined),
}));
jest.mock('expo-network', () => ({
  NetworkStateType: { WIFI: 'WIFI', CELLULAR: 'CELLULAR' },
  getNetworkStateAsync: jest.fn(async () => ({ type: 'WIFI' })),
}));

const BODY = { html: '<img src="https://cdn.example/a.png">', text: '', hasRemoteContent: true, attachments: [] };
const settled = () => new Promise((resolve) => setTimeout(resolve, 0));

describe('prefetcher', () => {
  beforeEach(() => {
    jest.clearAllMocks();
    resetPrefetcher();
    queryClient.clear();
    useSettingsStore.setState({ prefetchBodies: true, loadRemoteImages: false });
    core.body.mockResolvedValue(BODY as never);
  });

  it('downloads the latest and the unread messages of the conversations, once', async () => {
    core.threadEmails.mockResolvedValue([makeEmail({ id: 'old', isSeen: true }), makeEmail({ id: 'unread', isSeen: false }), makeEmail({ id: 'latest', isSeen: false })]);
    const threads = [makeThread({ latest: makeEmail({ id: 'latest' }), unreadCount: 2 }), makeThread({ threadId: 'two', latest: makeEmail({ id: 'other' }) })];
    await prefetchConversations(threads);
    await settled();
    expect(core.body.mock.calls.map(([id]) => id)).toEqual(['latest', 'unread', 'other']);
    expect(queryClient.getQueryData(queryKeys.body('latest'))).toEqual(BODY);

    await prefetchConversations(threads);
    await settled();
    expect(core.body).toHaveBeenCalledTimes(3);
  });

  it('downloads images only when remote images are on, and over Wi-Fi', async () => {
    useSettingsStore.setState({ loadRemoteImages: true });
    await prefetchConversations([makeThread({ latest: makeEmail({ id: 'a' }) })]);
    await settled();
    expect(prefetchImages).toHaveBeenCalledWith(['https://cdn.example/a.png']);

    (Network.getNetworkStateAsync as jest.Mock).mockResolvedValueOnce({ type: 'CELLULAR' });
    await prefetchConversations([makeThread({ latest: makeEmail({ id: 'b' }) })]);
    await settled();
    expect(prefetchImages).toHaveBeenCalledTimes(1);
  });

  it('does nothing when turned off', async () => {
    useSettingsStore.setState({ prefetchBodies: false });
    await prefetchConversations([makeThread()]);
    await settled();
    expect(core.body).not.toHaveBeenCalled();
  });
});
