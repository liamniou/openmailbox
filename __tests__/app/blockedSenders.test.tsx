import { Alert } from 'react-native';
import { fireEvent, screen } from '@testing-library/react-native';

import BlockedSendersScreen from '../../app/settings/blocked';
import { useSettingsStore } from '@/stores/settingsStore';
import i18n from '@/utils/i18n';

import { renderWithProviders } from '../helpers/render';

describe('blocked senders', () => {
  beforeAll(() => i18n.changeLanguage('en'));

  it('lists the blocked senders and unblocks one once confirmed', () => {
    useSettingsStore.setState({ blockedSenders: ['spam@example.org', 'deals@shop.example'] });
    const alert = jest.spyOn(Alert, 'alert').mockImplementation((_title, _message, buttons) => buttons?.[1].onPress?.());
    renderWithProviders(<BlockedSendersScreen />);
    expect(screen.getAllByText(/@/).map((text) => text.props.children)).toEqual(['deals@shop.example', 'spam@example.org']);

    fireEvent.press(screen.getByText('spam@example.org'));
    expect(alert).toHaveBeenCalledWith('Unblock spam@example.org?', undefined, expect.any(Array));
    expect(useSettingsStore.getState().blockedSenders).toEqual(['deals@shop.example']);
  });

  it('explains how to block a sender when none is blocked', () => {
    useSettingsStore.setState({ blockedSenders: [] });
    renderWithProviders(<BlockedSendersScreen />);
    expect(screen.getByText(i18n.t('settings.noBlockedSenders'))).toBeOnTheScreen();
  });
});
