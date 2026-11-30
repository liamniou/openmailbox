import { AppState } from 'react-native';
import * as BackgroundTask from 'expo-background-task';
import * as TaskManager from 'expo-task-manager';

import { boot } from '@/core/boot';
import { mailCore } from '@/core/mailCore';
import { isFromBlocked, sweepBlockedSenders } from '@/features/blocking/blockedSenders';
import { useSettingsStore } from '@/stores/settingsStore';

import { inboxUnreadCount, notifyNewMessages, updateBadge } from './notifications';

const TASK = 'openmailbox-new-mail';
const CHECK_BUDGET_MS = 20_000;
const MINIMUM_INTERVAL_MINUTES = 15;

export async function runBackgroundCheck(): Promise<'newData' | 'noData' | 'failed'> {
  try {
    await boot();
    const { notificationsEnabled, silencedAccountIds, hiddenAccountIds, blockedSenders } = useSettingsStore.getState();
    const messages = (await mailCore().checkNewMail(CHECK_BUDGET_MS)).filter(({ email }) => !isFromBlocked(email, blockedSenders));
    await sweepBlockedSenders();
    if (notificationsEnabled && AppState.currentState !== 'active') await notifyNewMessages(messages, { silencedAccountIds });
    await updateBadge(inboxUnreadCount(await mailCore().listMailboxes(undefined), hiddenAccountIds));
    return messages.length > 0 ? 'newData' : 'noData';
  } catch {
    return 'failed';
  }
}

TaskManager.defineTask(TASK, async () =>
  (await runBackgroundCheck()) === 'failed' ? BackgroundTask.BackgroundTaskResult.Failed : BackgroundTask.BackgroundTaskResult.Success,
);

export function registerBackgroundCheck(): Promise<void> {
  return BackgroundTask.registerTaskAsync(TASK, { minimumInterval: MINIMUM_INTERVAL_MINUTES });
}
