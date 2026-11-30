import { Destination, MailboxRole, ThreadScope, type EmailSummary, type ThreadFilter } from '@openmailbox/mail-core';

import { mailCore } from '@/core/mailCore';
import { queryClient } from '@/core/queryClient';
import { normalizeSender, useSettingsStore } from '@/stores/settingsStore';

const SEARCH_LIMIT = 5000;
const SWEPT_CONVERSATIONS = 50;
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

type Located = { id: string; mailboxId: string };

export function isFromBlocked(email: Pick<EmailSummary, 'from'>, blockedSenders: string[]): boolean {
  return blockedSenders.length > 0 && email.from.some((address) => blockedSenders.includes(normalizeSender(address.email)));
}

/** Whether the app offers to block `sender`: never one of the user's own addresses. */
export function canBlock(sender: string | undefined, ownAddresses: string[]): sender is string {
  return !!sender && !ownAddresses.some((own) => normalizeSender(own) === normalizeSender(sender));
}

async function moveToTrash(emails: Located[]): Promise<void> {
  if (emails.length === 0) return;
  const mailboxes = await mailCore().listMailboxes(undefined);
  const trash = new Set(mailboxes.filter((mailbox) => mailbox.role === MailboxRole.Trash).map((mailbox) => mailbox.id));
  const byMailbox = new Map<string, string[]>();
  for (const { id, mailboxId } of emails) {
    if (!trash.has(mailboxId)) byMailbox.set(mailboxId, [...(byMailbox.get(mailboxId) ?? []), id]);
  }
  for (const [mailboxId, ids] of byMailbox) {
    await mailCore().moveEmails(ids, mailboxId, new Destination.Trash(), 0);
  }
  if (byMailbox.size > 0) queryClient.invalidateQueries({ queryKey: ['threads'] });
}

/** Blocks `sender` and moves the mail from them already on this device to Trash. */
export async function blockSender(sender: string): Promise<void> {
  const blocked = normalizeSender(sender);
  useSettingsStore.getState().setBlocked(blocked, true);
  const hits = await mailCore().search(blocked, SEARCH_LIMIT, []);
  await moveToTrash(hits.filter(({ email }) => isFromBlocked(email, [blocked])).map(({ email, mailboxId }) => ({ id: email.id, mailboxId })));
}

/** Stops sending `sender`'s new mail to Trash. What is already there stays there. */
export function unblockSender(sender: string): void {
  useSettingsStore.getState().setBlocked(sender, false);
}

/** Mail already sent to Trash, so that a move that failed is not retried on every change. */
const swept = new Set<string>();
let sweeping: Promise<void> | null = null;

/**
 * Sends new mail from blocked senders to Trash. New mail lands at the top of the inboxes, so the
 * newest conversations of All Inboxes are enough.
 */
export function sweepBlockedSenders(): Promise<void> {
  sweeping ??= (async () => {
    const { blockedSenders } = useSettingsStore.getState();
    if (blockedSenders.length === 0) return;
    const page = await mailCore().listThreads(new ThreadScope.Unified(), ANY_THREAD, undefined, undefined, SWEPT_CONVERSATIONS);
    const found: Located[] = [];
    for (const thread of page.threads) {
      if (!isFromBlocked(thread.latest, blockedSenders)) continue;
      const emails = await mailCore().threadEmails(thread.threadId, thread.mailboxId);
      for (const email of emails) {
        if (isFromBlocked(email, blockedSenders) && !swept.has(email.id)) found.push({ id: email.id, mailboxId: thread.mailboxId });
      }
    }
    for (const { id } of found) swept.add(id);
    await moveToTrash(found);
  })()
    .catch(() => undefined)
    .finally(() => {
      sweeping = null;
    });
  return sweeping;
}
