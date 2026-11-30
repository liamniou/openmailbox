import { Archive, File, Folder, Inbox, Mails, Send, ShieldAlert, Star, Trash2, type LucideIcon } from 'lucide-react-native';
import { MailboxRole, type Mailbox } from '@openmailbox/mail-core';
import type { TFunction } from 'i18next';

const ROLE_ICONS: Record<MailboxRole, LucideIcon> = {
  [MailboxRole.Inbox]: Inbox,
  [MailboxRole.Sent]: Send,
  [MailboxRole.Drafts]: File,
  [MailboxRole.Trash]: Trash2,
  [MailboxRole.Junk]: ShieldAlert,
  [MailboxRole.Archive]: Archive,
  [MailboxRole.All]: Mails,
  [MailboxRole.Flagged]: Star,
};

const ROLE_LABELS: Record<MailboxRole, string> = {
  [MailboxRole.Inbox]: 'mailboxes.roles.inbox',
  [MailboxRole.Sent]: 'mailboxes.roles.sent',
  [MailboxRole.Drafts]: 'mailboxes.roles.drafts',
  [MailboxRole.Trash]: 'mailboxes.roles.trash',
  [MailboxRole.Junk]: 'mailboxes.roles.junk',
  [MailboxRole.Archive]: 'mailboxes.roles.archive',
  [MailboxRole.All]: 'mailboxes.roles.all',
  [MailboxRole.Flagged]: 'mailboxes.roles.flagged',
};

export function mailboxIcon(mailbox: Mailbox): LucideIcon {
  return mailbox.role === undefined ? Folder : ROLE_ICONS[mailbox.role];
}

export function mailboxName(mailbox: Mailbox, t: TFunction): string {
  return mailbox.role === undefined ? mailbox.name : t(ROLE_LABELS[mailbox.role]);
}

export interface FolderRow {
  mailbox: Mailbox;
  parent: boolean;
}

export function visibleFolders(mailboxes: Mailbox[], collapsedIds: string[]): FolderRow[] {
  const byId = new Map(mailboxes.map((mailbox) => [mailbox.id, mailbox]));
  const parentIds = new Set(mailboxes.flatMap((mailbox) => (mailbox.parentId ? [mailbox.parentId] : [])));
  const folded = (mailbox: Mailbox): boolean => {
    const parent = mailbox.parentId ? byId.get(mailbox.parentId) : undefined;
    return parent !== undefined && (collapsedIds.includes(parent.id) || folded(parent));
  };
  return mailboxes.filter((mailbox) => !folded(mailbox)).map((mailbox) => ({ mailbox, parent: parentIds.has(mailbox.id) }));
}

export function mailboxBadge(mailbox: Mailbox): number {
  if (mailbox.role === MailboxRole.Drafts) return mailbox.totalCount;
  if (mailbox.role === MailboxRole.Sent || mailbox.role === MailboxRole.Trash || mailbox.role === MailboxRole.All) return 0;
  return mailbox.unreadCount;
}

/** The standard folders, in the order the mailboxes screen lists them. */
const ROLE_ORDER: MailboxRole[] = [
  MailboxRole.Inbox,
  MailboxRole.Flagged,
  MailboxRole.Drafts,
  MailboxRole.Sent,
  MailboxRole.Archive,
  MailboxRole.All,
  MailboxRole.Junk,
  MailboxRole.Trash,
];

/**
 * An account's standard folders, always shown, at one level whether the server nests them under
 * "[Gmail]" or "INBOX.", in a fixed order.
 */
export function mainFolders(mailboxes: Mailbox[]): Mailbox[] {
  const rank = (mailbox: Mailbox) => (mailbox.role === undefined ? ROLE_ORDER.length : ROLE_ORDER.indexOf(mailbox.role));
  return mailboxes
    .map((mailbox, index) => ({ mailbox, index }))
    .filter(({ mailbox }) => mailbox.role !== undefined && mailbox.selectable)
    .sort((first, second) => rank(first.mailbox) - rank(second.mailbox) || first.index - second.index)
    .map(({ mailbox }) => mailbox);
}

export interface MoreFolderRow extends FolderRow {
  /** Counts only the ancestors listed under "More". */
  depth: number;
}

/** Every other folder or label, as a tree, shown behind "More". */
export function moreFolders(mailboxes: Mailbox[]): MoreFolderRow[] {
  const byId = new Map(mailboxes.map((mailbox) => [mailbox.id, mailbox]));
  const others = mailboxes.filter((mailbox) => mailbox.role === undefined);
  const children = new Map<string, Mailbox[]>();
  for (const mailbox of others) {
    if (mailbox.parentId) children.set(mailbox.parentId, [...(children.get(mailbox.parentId) ?? []), mailbox]);
  }
  // A folder that only groups others, like "[Gmail]", stays only while it still groups something.
  const worthShowing = (mailbox: Mailbox): boolean => mailbox.selectable || (children.get(mailbox.id) ?? []).some(worthShowing);
  const kept = others.filter(worthShowing);
  const keptIds = new Set(kept.map((mailbox) => mailbox.id));
  const depth = (mailbox: Mailbox) => {
    let count = 0;
    for (let parent = mailbox.parentId ? byId.get(mailbox.parentId) : undefined; parent; parent = parent.parentId ? byId.get(parent.parentId) : undefined) {
      if (keptIds.has(parent.id)) count += 1;
    }
    return count;
  };
  return kept.map((mailbox) => ({
    mailbox,
    depth: depth(mailbox),
    parent: (children.get(mailbox.id) ?? []).some((child) => keptIds.has(child.id)),
  }));
}

/** The rows left once the children of collapsed folders are hidden. */
export function visibleMoreFolders(rows: MoreFolderRow[], collapsedIds: string[]): MoreFolderRow[] {
  const byId = new Map(rows.map((row) => [row.mailbox.id, row.mailbox]));
  const folded = (mailbox: Mailbox): boolean => {
    const parent = mailbox.parentId ? byId.get(mailbox.parentId) : undefined;
    return parent !== undefined && (collapsedIds.includes(parent.id) || folded(parent));
  };
  return rows.filter((row) => !folded(row.mailbox));
}

/** The unread count "More" shows while it hides its folders. */
export function hiddenBadge(rows: MoreFolderRow[]): number {
  return rows.reduce((total, row) => total + mailboxBadge(row.mailbox), 0);
}
