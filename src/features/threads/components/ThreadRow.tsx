import { memo } from 'react';
import { Pressable, StyleSheet, View } from 'react-native';
import { useTheme } from 'expo-router';
import { useTranslation } from 'react-i18next';
import { ChevronRight, Flag, Paperclip, Pin, Reply } from 'lucide-react-native';
import type { ThreadSummary } from '@openmailbox/mail-core';

import { ContactAvatar } from '@/features/avatars/ContactAvatar';
import { useSettingsStore } from '@/stores/settingsStore';
import { Checkbox, Typography } from '@/ui/components';
import { displayName } from '@/utils/addresses';
import { formatListDate } from '@/utils/dates';
import { haptic, ImpactFeedbackStyle } from '@/utils/haptics';

interface ThreadRowProps {
  thread: ThreadSummary;
  /** The account's color, washed over the row in All Inboxes to tell accounts apart. */
  accountAccent?: string;
  onOpen: (thread: ThreadSummary) => void;
  onLongPress?: (thread: ThreadSummary) => void;
  selected?: boolean;
  showRecipients?: boolean;
}

function ThreadRowImpl({ thread, accountAccent, onOpen, onLongPress, selected, showRecipients }: ThreadRowProps) {
  const { colors, dark } = useTheme();
  const { t } = useTranslation();
  const recipients = [...thread.latest.to, ...thread.latest.cc];
  const sender = showRecipients ? recipients[0] : thread.latest.from[0];
  const senderName = showRecipients
    ? recipients.map(displayName).filter(Boolean).join(', ') || t('threads.noRecipients')
    : displayName(sender) || t('threads.unknownSender');
  const unread = thread.unreadCount > 0;
  const pinned = useSettingsStore((state) => state.pinnedThreadIds.includes(thread.threadId));

  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={[pinned ? t('threads.pinned') : null, unread ? t('threads.unread') : null, thread.latest.isAnswered ? t('threads.replied') : null, senderName, thread.latest.subject, formatListDate(thread.lastReceivedAt)].filter(Boolean).join(', ')}
      onPress={() => onOpen(thread)}
      onLongPress={
        onLongPress
          ? () => {
              haptic(ImpactFeedbackStyle.Medium);
              onLongPress(thread);
            }
          : undefined
      }
      delayLongPress={350}
      style={({ pressed }) => [styles.row, { backgroundColor: pressed ? colors.pressed : colors.background }]}
    >
      {/* Over an opaque row, so swipe actions behind it never show through. */}
      {accountAccent ? (
        <View testID="account-tint" pointerEvents="none" style={[StyleSheet.absoluteFill, { backgroundColor: `${accountAccent}${dark ? '29' : '14'}` }]} />
      ) : null}
      {selected !== undefined ? (
        <View style={styles.checkbox}>
          <Checkbox checked={selected} onPress={() => onOpen(thread)} accessibilityLabel={senderName} />
        </View>
      ) : null}
      <View style={styles.indicator}>
        {unread ? (
          <View style={[styles.unreadDot, { backgroundColor: colors.primary }]} />
        ) : thread.latest.isAnswered ? (
          <Reply size={15} strokeWidth={2.5} color={colors.primary} />
        ) : null}
      </View>
      <ContactAvatar email={showRecipients ? sender?.email : (thread.latest.originalSender ?? sender?.email)} name={senderName} size={40} />
      <View style={[styles.content, { borderBottomColor: colors.border }]}>
        <View style={styles.line}>
          <View style={styles.senderLine}>
            <Typography numberOfLines={1} style={[styles.sender, { color: colors.text, fontWeight: unread ? '700' : '600' }]}>
              {senderName}
            </Typography>
            {thread.messageCount > 1 ? (
              <Typography style={[styles.count, { color: colors.textSecondary }]}>{thread.messageCount}</Typography>
            ) : null}
          </View>
          <Typography style={[styles.date, { color: colors.textSecondary }]}>{formatListDate(thread.lastReceivedAt)}</Typography>
          <ChevronRight size={14} color={colors.textTertiary} />
        </View>
        <View style={styles.line}>
          <Typography numberOfLines={1} style={[styles.subject, { color: colors.text, fontWeight: unread ? '600' : '400' }]}>
            {thread.latest.subject || t('reader.noSubject')}
          </Typography>
          {thread.hasAttachment ? <Paperclip size={13} color={colors.textTertiary} /> : null}
          {thread.isFlagged ? <Flag size={13} color={colors.warning} fill={colors.warning} /> : null}
          {pinned ? (
            <View testID="pinned">
              <Pin size={13} color={colors.textSecondary} />
            </View>
          ) : null}
        </View>
        <Typography numberOfLines={2} style={[styles.preview, { color: colors.textSecondary }]}>
          {thread.latest.preview ?? ''}
        </Typography>
      </View>
    </Pressable>
  );
}

export const ThreadRow = memo(ThreadRowImpl);

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'flex-start', paddingTop: 12 },
  checkbox: { paddingLeft: 14, paddingTop: 20 },
  indicator: { width: 22, alignItems: 'center', paddingTop: 16 },
  unreadDot: { width: 9, height: 9, borderRadius: 4.5 },
  content: { flex: 1, marginLeft: 10, paddingRight: 16, paddingBottom: 12, gap: 1, borderBottomWidth: StyleSheet.hairlineWidth },
  line: { flexDirection: 'row', alignItems: 'center', gap: 6 },
  senderLine: { flex: 1, flexDirection: 'row', alignItems: 'center', gap: 6 },
  sender: { flexShrink: 1, fontSize: 16, lineHeight: 21 },
  count: { fontSize: 14, fontWeight: '400' },
  date: { fontSize: 14, fontWeight: '400' },
  subject: { flex: 1, fontSize: 15, lineHeight: 20 },
  preview: { fontSize: 14, lineHeight: 19, fontWeight: '400' },
});
