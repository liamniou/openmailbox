import * as Network from 'expo-network';
import { ThreadScope, type ThreadFilter, type ThreadSummary } from '@openmailbox/mail-core';

import { mailCore } from '@/core/mailCore';
import { queryClient, queryKeys } from '@/core/queryClient';
import { useSettingsStore } from '@/stores/settingsStore';

import { imageUrls, prefetchImages } from './imageCache';

/** Conversations of the list on screen whose messages are downloaded in advance. */
export const LIST_CONVERSATIONS = 30;
/** Newest conversations of All Inboxes downloaded when new mail comes in. */
export const NEW_MAIL_CONVERSATIONS = 20;

const ANY_THREAD: ThreadFilter = {
  unread: false,
  flagged: false,
  toMe: false,
  ccMe: false,
  withAttachment: false,
  since: undefined,
  accountIds: [],
  keepThreadIds: [],
};

const done = new Set<string>();
let queue: string[] = [];
let draining = false;

/**
 * Downloads, one at a time, the messages a conversation opens on: its latest message and its
 * unread ones. The core keeps them in its database and fetches them with BODY.PEEK, so nothing is
 * marked as read. With remote images allowed, their images are downloaded too, over Wi-Fi only.
 */
export async function prefetchConversations(threads: ThreadSummary[], limit = LIST_CONVERSATIONS): Promise<void> {
  if (!useSettingsStore.getState().prefetchBodies) return;
  const emailIds: string[] = [];
  for (const thread of threads.slice(0, limit)) {
    emailIds.push(thread.latest.id);
    if (thread.unreadCount > 1) {
      const emails = await mailCore().threadEmails(thread.threadId, thread.mailboxId).catch(() => []);
      emailIds.push(...emails.filter((email) => !email.isSeen).map((email) => email.id));
    }
  }
  enqueue(emailIds);
}

let newMailTimer: ReturnType<typeof setTimeout> | undefined;

/** The core reported changes: looks for new mail once they settle, as a sync reports many. */
export function scheduleNewMailPrefetch(delayMs = 2000): void {
  if (!useSettingsStore.getState().prefetchBodies) return;
  clearTimeout(newMailTimer);
  newMailTimer = setTimeout(() => void prefetchNewMail(), delayMs);
}

/** New mail arrived: its conversations are at the top of All Inboxes. */
export async function prefetchNewMail(): Promise<void> {
  if (!useSettingsStore.getState().prefetchBodies) return;
  const page = await mailCore().listThreads(new ThreadScope.Unified(), ANY_THREAD, undefined, undefined, NEW_MAIL_CONVERSATIONS).catch(() => null);
  if (page) await prefetchConversations(page.threads, NEW_MAIL_CONVERSATIONS);
}

function enqueue(emailIds: string[]): void {
  const fresh = emailIds.filter((id, index) => !done.has(id) && emailIds.indexOf(id) === index && !queue.includes(id));
  // The newest request first: it is what is on screen now.
  queue = [...fresh, ...queue];
  if (!draining) void drain();
}

async function drain(): Promise<void> {
  draining = true;
  try {
    while (queue.length > 0 && useSettingsStore.getState().prefetchBodies) {
      const emailId = queue.shift()!;
      done.add(emailId);
      try {
        const body = await mailCore().body(emailId);
        queryClient.setQueryData(queryKeys.body(emailId), body);
        if (body.html && body.hasRemoteContent && useSettingsStore.getState().loadRemoteImages && (await onWifi())) {
          await prefetchImages(imageUrls(body.html));
        }
      } catch {
        // Offline or gone: the reader fetches it when it is opened.
        done.delete(emailId);
        queue = [];
      }
    }
  } finally {
    draining = false;
  }
}

async function onWifi(): Promise<boolean> {
  const state = await Network.getNetworkStateAsync().catch(() => null);
  return state?.type === Network.NetworkStateType.WIFI;
}

/** Tests only. */
export function resetPrefetcher(): void {
  done.clear();
  queue = [];
  draining = false;
}
