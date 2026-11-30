import { MailboxRole } from '@openmailbox/mail-core';

import { blockSender, canBlock, isFromBlocked, sweepBlockedSenders, unblockSender } from '@/features/blocking/blockedSenders';
import { useSettingsStore } from '@/stores/settingsStore';

import { core, makeEmail, makeMailbox, makeThread } from '../../helpers/fixtures';

const SPAMMER = { name: 'Deals', email: 'Deals@Shop.example' };

describe('blocked senders', () => {
  beforeEach(() => {
    jest.clearAllMocks();
    useSettingsStore.setState({ blockedSenders: [] });
    core.listMailboxes.mockResolvedValue([makeMailbox(), makeMailbox({ id: 'trash', role: MailboxRole.Trash }), makeMailbox({ id: 'archive', role: MailboxRole.Archive })]);
  });

  it('recognises mail from a blocked sender whatever the case of the address', () => {
    expect(isFromBlocked(makeEmail({ from: [SPAMMER] }), ['deals@shop.example'])).toBe(true);
    expect(isFromBlocked(makeEmail(), ['deals@shop.example'])).toBe(false);
    expect(isFromBlocked(makeEmail({ from: [SPAMMER] }), [])).toBe(false);
  });

  it('never offers to block one of the own addresses', () => {
    expect(canBlock('deals@shop.example', ['me@example.org'])).toBe(true);
    expect(canBlock('Me@Example.org', ['me@example.org'])).toBe(false);
    expect(canBlock(undefined, [])).toBe(false);
  });

  it('moves the mail already here from the sender to Trash, mailbox by mailbox', async () => {
    core.search.mockResolvedValue([
      { mailboxId: 'mailbox-inbox', email: makeEmail({ id: 'a', from: [SPAMMER] }) },
      { mailboxId: 'archive', email: makeEmail({ id: 'b', from: [SPAMMER] }) },
      { mailboxId: 'trash', email: makeEmail({ id: 'c', from: [SPAMMER] }) },
      // Mentions the address without being from it.
      { mailboxId: 'mailbox-inbox', email: makeEmail({ id: 'd' }) },
    ]);
    await blockSender(SPAMMER.email);
    expect(useSettingsStore.getState().blockedSenders).toEqual(['deals@shop.example']);
    expect(core.search).toHaveBeenCalledWith('deals@shop.example', expect.any(Number), []);
    expect(core.moveEmails.mock.calls.map(([ids, from]) => [ids, from])).toEqual([
      [['a'], 'mailbox-inbox'],
      [['b'], 'archive'],
    ]);

    unblockSender(SPAMMER.email);
    expect(useSettingsStore.getState().blockedSenders).toEqual([]);
  });

  it('sends their new mail to Trash once', async () => {
    useSettingsStore.setState({ blockedSenders: ['deals@shop.example'] });
    core.listThreads.mockResolvedValue({ threads: [makeThread({ latest: makeEmail({ id: 'new', from: [SPAMMER] }) }), makeThread({ threadId: 'other' })] });
    core.threadEmails.mockResolvedValue([makeEmail({ id: 'new', from: [SPAMMER] }), makeEmail({ id: 'reply' })]);
    await sweepBlockedSenders();
    expect(core.threadEmails).toHaveBeenCalledTimes(1);
    expect(core.moveEmails).toHaveBeenCalledWith(['new'], 'mailbox-inbox', expect.anything(), 0);

    core.moveEmails.mockClear();
    await sweepBlockedSenders();
    expect(core.moveEmails).not.toHaveBeenCalled();
  });
});
