import { Folder, Inbox, Send } from 'lucide-react-native';
import { MailboxRole } from '@openmailbox/mail-core';

import {
  hiddenBadge,
  mailboxBadge,
  mailboxIcon,
  mailboxName,
  mainFolders,
  moreFolders,
  visibleFolders,
  visibleMoreFolders,
} from '@/features/mailboxes/mailboxPresentation';
import i18n from '@/utils/i18n';

import { makeMailbox } from '../../helpers/fixtures';

describe('mailbox presentation', () => {
  beforeAll(() => i18n.changeLanguage('en'));

  it('names special folders by role and others by their own name', () => {
    expect(mailboxName(makeMailbox({ name: 'INBOX' }), i18n.t)).toBe('Inbox');
    expect(mailboxName(makeMailbox({ name: 'Envoyés', role: MailboxRole.Sent }), i18n.t)).toBe('Sent');
    expect(mailboxName(makeMailbox({ name: 'Clients', role: undefined }), i18n.t)).toBe('Clients');
  });

  it('gives each role its icon and plain folders a folder icon', () => {
    expect(mailboxIcon(makeMailbox())).toBe(Inbox);
    expect(mailboxIcon(makeMailbox({ role: MailboxRole.Sent }))).toBe(Send);
    expect(mailboxIcon(makeMailbox({ role: undefined }))).toBe(Folder);
  });

  it('counts unread mail, all drafts, and nothing for sent or deleted mail', () => {
    expect(mailboxBadge(makeMailbox({ unreadCount: 4 }))).toBe(4);
    expect(mailboxBadge(makeMailbox({ role: MailboxRole.Drafts, totalCount: 2, unreadCount: 0 }))).toBe(2);
    expect(mailboxBadge(makeMailbox({ role: MailboxRole.Sent, unreadCount: 7 }))).toBe(0);
    expect(mailboxBadge(makeMailbox({ role: MailboxRole.Trash, unreadCount: 7 }))).toBe(0);
  });

  it('hides the subfolders of a collapsed folder at any depth, wherever the list puts them', () => {
    const folders = [
      makeMailbox({ id: 'inbox' }),
      makeMailbox({ id: 'sent', role: MailboxRole.Sent, depth: 1, parentId: 'inbox' }),
      makeMailbox({ id: 'junk', role: MailboxRole.Junk, depth: 2, parentId: 'spam' }),
      makeMailbox({ id: 'projects', role: undefined, depth: 0 }),
      makeMailbox({ id: '2025', role: undefined, depth: 1, parentId: 'projects' }),
      makeMailbox({ id: 'q1', role: undefined, depth: 2, parentId: '2025' }),
      makeMailbox({ id: 'spam', role: undefined, depth: 1, parentId: 'inbox' }),
    ];
    const rows = (collapsedIds: string[]) => visibleFolders(folders, collapsedIds).map(({ mailbox, parent }) => `${mailbox.id}${parent ? '+' : ''}`);
    expect(rows([])).toEqual(['inbox+', 'sent', 'junk', 'projects+', '2025+', 'q1', 'spam+']);
    expect(rows(['sent', 'spam'])).toEqual(['inbox+', 'sent', 'projects+', '2025+', 'q1', 'spam+']);
    expect(rows(['projects'])).toEqual(['inbox+', 'sent', 'junk', 'projects+', 'spam+']);
    expect(rows(['inbox'])).toEqual(['inbox+', 'projects+', '2025+', 'q1']);
  });
});

describe('folders behind More', () => {
  const folder = (id: string, name: string, overrides: Partial<Parameters<typeof makeMailbox>[0]> = {}) =>
    makeMailbox({ id, name, role: undefined, unreadCount: 0, ...overrides });
  // Gmail: system folders under "[Gmail]", labels at the top, as the core lists them.
  const gmail = [
    folder('travel', 'Travel', { unreadCount: 2 }),
    makeMailbox({ id: 'inbox', name: 'INBOX', role: MailboxRole.Inbox }),
    folder('notes', 'Notes'),
    folder('gmail', '[Gmail]', { selectable: false }),
    folder('all', 'All Mail', { role: MailboxRole.All, parentId: 'gmail', depth: 1 }),
    folder('drafts', 'Drafts', { role: MailboxRole.Drafts, parentId: 'gmail', depth: 1 }),
    folder('important', 'Important', { parentId: 'gmail', depth: 1 }),
    folder('sent', 'Sent Mail', { role: MailboxRole.Sent, parentId: 'gmail', depth: 1 }),
    folder('spam', 'Spam', { role: MailboxRole.Junk, parentId: 'gmail', depth: 1, unreadCount: 60 }),
    folder('starred', 'Starred', { role: MailboxRole.Flagged, parentId: 'gmail', depth: 1 }),
    folder('trash', 'Trash', { role: MailboxRole.Trash, parentId: 'gmail', depth: 1 }),
    folder('flights', 'Flights', { parentId: 'travel', depth: 1, unreadCount: 1 }),
  ];

  it('lists the standard folders first, at one level, in a fixed order', () => {
    expect(mainFolders(gmail).map((mailbox) => mailbox.id)).toEqual(['inbox', 'starred', 'drafts', 'sent', 'all', 'spam', 'trash']);
  });

  it('keeps the other folders and labels as a tree behind More', () => {
    const more = moreFolders(gmail);
    expect(more.map(({ mailbox, depth, parent }) => `${mailbox.id}:${depth}${parent ? '+' : ''}`)).toEqual([
      'travel:0+',
      'notes:0',
      'gmail:0+',
      'important:1',
      'flights:1',
    ]);
    // Spam's unread messages show on Junk, not on More.
    expect(hiddenBadge(more)).toBe(3);
  });

  it('drops a group left with nothing to show', () => {
    expect(moreFolders(gmail.filter((mailbox) => mailbox.id !== 'important')).map(({ mailbox }) => mailbox.id)).not.toContain('gmail');
  });

  it('moves folders kept under the inbox up a level', () => {
    const dovecot = [
      makeMailbox({ id: 'inbox' }),
      folder('drafts', 'Drafts', { role: MailboxRole.Drafts, parentId: 'inbox', depth: 1 }),
      folder('epidemic', 'Epidemic', { parentId: 'inbox', depth: 1 }),
      folder('permit', 'Permit', { parentId: 'epidemic', depth: 2 }),
    ];
    expect(mainFolders(dovecot).map((mailbox) => mailbox.id)).toEqual(['inbox', 'drafts']);
    expect(moreFolders(dovecot).map(({ depth }) => depth)).toEqual([0, 1]);
  });

  it('hides the children of collapsed folders', () => {
    expect(visibleMoreFolders(moreFolders(gmail), ['travel']).map(({ mailbox }) => mailbox.id)).toEqual(['travel', 'notes', 'gmail', 'important']);
  });
});
