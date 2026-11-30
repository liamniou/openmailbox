import { Alert } from 'react-native';
import { useTheme } from 'expo-router';
import { useTranslation } from 'react-i18next';
import { Ban } from 'lucide-react-native';

import { unblockSender } from '@/features/blocking/blockedSenders';
import { SettingsPage } from '@/features/settings/components/SettingsPage';
import { useSettingsStore } from '@/stores/settingsStore';
import { FormSection, ListRow } from '@/ui/components';

export default function BlockedSendersScreen() {
  const { t } = useTranslation();
  const { colors } = useTheme();
  const blockedSenders = useSettingsStore((state) => state.blockedSenders);

  const confirmUnblock = (sender: string) =>
    Alert.alert(t('settings.unblockConfirm', { address: sender }), undefined, [
      { text: t('common.cancel'), style: 'cancel' },
      { text: t('reader.unblockSender'), onPress: () => unblockSender(sender) },
    ]);

  return (
    <SettingsPage title={t('settings.blockedSenders')}>
      <FormSection footer={blockedSenders.length === 0 ? t('settings.noBlockedSenders') : t('settings.blockedSendersHint')}>
        {[...blockedSenders].sort().map((sender) => (
          <ListRow
            key={sender}
            title={sender}
            leading={<Ban size={20} color={colors.textSecondary} />}
            chevron={false}
            onPress={() => confirmUnblock(sender)}
          />
        ))}
      </FormSection>
    </SettingsPage>
  );
}
