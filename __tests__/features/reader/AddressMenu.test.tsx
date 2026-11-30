import { Alert } from 'react-native';
import { fireEvent, screen, waitFor } from '@testing-library/react-native';

import { queryClient, queryKeys } from '@/core/queryClient';
import { AddressMenu } from '@/features/reader/components/AddressMenu';
import { showContactCard } from '@/services/contacts';
import { useSettingsStore } from '@/stores/settingsStore';
import i18n from '@/utils/i18n';

import { core, makeAccount, makeEmail } from '../../helpers/fixtures';
import { renderWithProviders } from '../../helpers/render';

const mockRouter = { push: jest.fn() };
jest.mock('expo-router', () => ({ ...jest.requireActual('expo-router'), useRouter: () => mockRouter }));
jest.mock('@/services/contacts', () => ({ showContactCard: jest.fn(async () => undefined) }));

const ADDRESS = { name: 'Forum Rust FR', email: 'notifications@forum.example' };

describe('address menu', () => {
  beforeAll(() => i18n.changeLanguage('en'));
  beforeEach(() => jest.clearAllMocks());

  it('names the sender and, when tapped, offers to write to it, search its messages or see its contact card', () => {
    renderWithProviders(<AddressMenu address={ADDRESS} />);
    const name = screen.getByRole('button', { name: 'Forum Rust FR <notifications@forum.example>' });
    expect(screen.getByText('Forum Rust FR')).toBeOnTheScreen();
    expect(screen.queryByText('notifications@forum.example')).toBeNull();

    fireEvent.press(name);
    expect(screen.getByText('notifications@forum.example')).toBeOnTheScreen();
    fireEvent.press(screen.getByText('New Message'));
    expect(mockRouter.push).toHaveBeenCalledWith({ pathname: '/compose', params: { to: 'notifications@forum.example' } });

    fireEvent.press(name);
    fireEvent.press(screen.getByText('Search for “Forum Rust FR”'));
    expect(mockRouter.push).toHaveBeenCalledWith({ pathname: '/search', params: { query: 'Forum Rust FR' } });

    fireEvent.press(name);
    fireEvent.press(screen.getByText('View Contact Card'));
    expect(showContactCard).toHaveBeenCalledWith(ADDRESS);
  });

  it('blocks the sender after asking, and unblocks it without asking', async () => {
    useSettingsStore.setState({ blockedSenders: [] });
    queryClient.setQueryData(queryKeys.accounts, [makeAccount()]);
    core.search.mockResolvedValue([{ mailboxId: 'mailbox-inbox', email: makeEmail({ id: 'old', from: [ADDRESS] }) }]);
    const alert = jest.spyOn(Alert, 'alert').mockImplementation((_title, _message, buttons) => buttons?.[1].onPress?.());
    renderWithProviders(<AddressMenu address={ADDRESS} />);
    const name = screen.getByRole('button', { name: 'Forum Rust FR <notifications@forum.example>' });

    fireEvent.press(name);
    fireEvent.press(screen.getByText('Block Sender'));
    expect(alert).toHaveBeenCalledWith('Block notifications@forum.example?', expect.any(String), expect.any(Array));
    await waitFor(() => expect(core.moveEmails).toHaveBeenCalledWith(['old'], 'mailbox-inbox', expect.anything(), 0));
    expect(useSettingsStore.getState().blockedSenders).toEqual(['notifications@forum.example']);

    alert.mockClear();
    fireEvent.press(name);
    fireEvent.press(screen.getByText('Unblock Sender'));
    expect(alert).not.toHaveBeenCalled();
    expect(useSettingsStore.getState().blockedSenders).toEqual([]);
  });

  it('never offers to block one of the own addresses', () => {
    queryClient.setQueryData(queryKeys.accounts, [makeAccount({ email: ADDRESS.email })]);
    renderWithProviders(<AddressMenu address={ADDRESS} />);
    fireEvent.press(screen.getByRole('button', { name: 'Forum Rust FR <notifications@forum.example>' }));
    expect(screen.queryByText('Block Sender')).toBeNull();
  });
});
