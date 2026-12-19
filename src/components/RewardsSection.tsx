import React from 'react';
import RewardsDashboard from './rewards/RewardsDashboard';

export interface RewardsSectionProps {
  userId: string;
  lang: 'ar' | 'en';
  /** Handed straight to the dashboard's arcade button: the app has one hub. */
  onOpenArcade?: () => void;
}

export default function RewardsSection({ userId, lang, onOpenArcade }: RewardsSectionProps) {
  return <RewardsDashboard userId={userId} lang={lang} onOpenArcade={onOpenArcade} />;
}
