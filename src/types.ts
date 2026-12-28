/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

export interface Question {
  id: string;
  number?: number;
  type: 'mcq' | 'tf' | 'essay';
  text: string;
  coverageId?: string;
  options: string[]; // empty for True/False, or contains ["صح", "خطأ"]. empty for essay.
  correctIndex: number; // 0-indexed correct option (e.g., 0 for True, 1 for False, or 0-3 for MCQ). For essay, 0.
  correctAnswer?: string; // model correct answer for open-ended essay questions
  explanation?: string;
  imageUrl?: string;
  /** Where the correct answer came from in the file. Shown on the row in the editor. */
  answerSource?: AnswerSource;
  /** True when the row needs a person to look at it: no key, or two reads that disagree. */
  reviewRequired?: boolean;
  /** Set when the extractor turned a statement into a question. */
  questionShape?: 'statement';
  /** The fields whose language differs from the file's language, comma separated. */
  languageMismatch?: string;
  /** Set when the row's text does not look right, so a person should read it before it ships. */
  textUnclear?: string;
  /** Set when the row came out of a model reading a scan rather than the file's own text. */
  ocrReview?: boolean;
  /**
   * The number the paper itself printed on this question, when the extractor read one. Two rows
   * carrying different paper numbers are two questions however alike their stems, so every dedupe
   * and merge downstream needs it; dropping it here is what let the client's collapse delete the
   * physiology bank's Q22 as a repeat of Q1.
   */
  paperNumber?: number;
  /** The section that number belongs to; numbering restarts per section. */
  paperSection?: string;
}

export interface Quiz {
  id: string;
  title: string;
  description: string;
  creatorId: string;
  creatorName: string;
  creatorPhotoURL?: string;
  creatorBadgeTier?: string;
  creatorBadgeColor?: string;
  creatorNameColor?: string;
  creatorQuizFrameId?: string;
  creatorIsPremium?: boolean;
  questions: Question[];
  /** Server-side count of questions, when the select asks for it. */
  questionCount?: number;
  createdAt: string;
  totalPlays: number;
  avgRating: number;
  ratingsCount: number;
  timeLimit?: number; // Optional countdown timer duration in seconds
  category?: string;
  /** Short topic tags from the classifier, for finding related quizzes. */
  tags?: string[];
  distributionRouting?: 'public' | 'classroom' | 'community';
  classroomId?: string;
  essayGradingMode?: 'manual' | 'ai';
}

export interface QuizCompletion {
  id: string;
  quizId: string;
  quizTitle: string;
  takerId: string;
  takerName: string;
  score: number; // number of correct answers
  totalQuestions: number;
  rating?: number; // 1-5 stars (optional)
  feedback?: string; // written review
  createdAt: string;
  attemptNumber?: number;
  isBest?: boolean;
  essayAnswers?: Record<string, string> | string[];
  reviewStatus?: 'completed' | 'pending_creator_review';
  creatorFeedback?: string;
  reviewedAt?: string;
  hasPendingEssay?: boolean;
}

export interface PendingEssayReview {
  completionId: string;
  quizId: string;
  quizTitle: string;
  takerId: string;
  takerName: string;
  isGuest: boolean;
  score: number;
  totalQuestions: number;
  essayAnswers?: Record<string, string> | string[];
  questions: Question[];
  createdAt: string;
  reviewStatus: 'completed' | 'pending_creator_review';
  creatorFeedback?: string;
  attemptNumber?: number;
}

export interface SubscriptionPlan {
  id: string;
  name: string;
  nameAr?: string;
  price: number;
  currency?: string;
  durationMonths: number;
  features: string[];
  badgeStyle: 'pro' | 'premium' | 'team' | 'enterprise' | 'lifetime' | 'founder';
  badgeColor: string;
  priorityLevel: number;
  isLifetime?: boolean;
  isActive?: boolean;
}

export interface AccountCategory {
  id: string;
  name: string;
  nameAr?: string;
  description?: string;
  descriptionAr?: string;
  icon?: string;
  color?: string;
  minQuizzes?: number;
  minScore?: number;
  isHidden?: boolean;
  sortOrder?: number;
}

export interface CouponUsage {
  id: string;
  couponId: string;
  userId: string;
  discountPercent: number;
  planId?: string;
  orderId?: string;
  createdAt: string;
}

export interface Season {
  id: string;
  name: string;
  nameAr?: string;
  description?: string;
  descriptionAr?: string;
  startDate: string;
  endDate: string;
  isActive: boolean;
  isArchived: boolean;
  prizeDescription?: string;
  prizeImageUrl?: string;
  maxParticipants?: number;
  rulesText?: string;
  rulesTextAr?: string;
  createdAt: string;
  updatedAt?: string;
}

export interface SeasonMember {
  id: string;
  seasonId: string;
  userId: string;
  userName?: string;
  rankPosition?: number;
  totalScore: number;
  quizzesCompleted: number;
  joinedAt: string;
  updatedAt?: string;
}

export interface Promotion {
  id: string;
  discountPercent: number;
  endDate: string;
  applicablePlans: string[]; // e.g., ["silver", "gold", "diamond"]
  isActive: boolean;
  createdAt: string;
}

export interface Coupon {
  id: string;
  code: string;
  discountPercent?: number;
  discount_percent?: number;
  maxUses?: number;
  max_uses?: number;
  usedCount?: number;
  used_count?: number;
  expiryDate?: string;
  expiry_date?: string;
  isActive?: boolean;
  is_active?: boolean;
  createdAt?: string;
  created_at?: string;
  applicablePlans?: string;
  applicable_plans?: string;
}

export interface PaymentProof {
  id: string;
  userId: string;
  userName: string;
  planId: string;
  planName: string;
  planPrice?: number | string;
  amount: number | string;
  method: 'vodafone' | 'vodafone_cash' | 'instapay' | 'bank_transfer' | 'request';
  paymentMethod?: string;
  status: 'pending' | 'approved' | 'rejected' | 'needs_info';
  receiptUrl?: string;
  trialDurationDays?: 7 | 14 | 30;
  submittedAt: string;
  notes?: string;
}

export interface RewardLevel {
  level: number;
  name: string;
  nameAr: string;
  minPoints: number;
}

export type BadgeRarity = 'common' | 'rare' | 'legendary';

export interface RewardBadge {
  id: string;
  name: string;
  nameAr: string;
  description: string;
  descriptionAr: string;
  icon: string;
  sortOrder: number;
  earnedAt?: string;
  rarity?: BadgeRarity;
}

export interface CosmoTourState {
  currentStep: string;
  dismissedSteps: string[];
  hasSeenArcadeIntro: boolean;
  seenFeatures?: string[];
}

export type MiniGameId = 'cosmic_match' | 'secret_word' | 'spin_wheel' | 'word_hunter';

export interface MiniGameSession {
  id: string;
  gameId: MiniGameId;
  score: number;
  completed: boolean;
  rewardCoins: number;
  rewardXp: number;
}

export interface MiniGameResult {
  score: number;
  rewardCoins: number;
  rewardXp: number;
  completed: boolean;
  accuracy?: number;
  timeSpentSeconds?: number;
}

export interface AvatarFrameItem {
  id: string;
  name: string;
  nameAr: string;
  priceCoins: number;
  frameClass: string;
  unlocked?: boolean;
}

export interface RewardLedgerEntry {
  id: string;
  points: number;
  coins?: number;
  eventType: string;
  eventKey: string;
  referenceId?: string;
  metadata?: Record<string, unknown>;
  createdAt: string;
}

export interface RewardLedgerPage {
  entries: RewardLedgerEntry[];
  hasMore: boolean;
}

export interface PdfExportRecord {
  id: string;
  quizId?: string;
  quizTitle: string;
  questionCount: number;
  fileName: string;
  storagePath: string;
  fileSizeBytes: number;
  createdAt: string;
}

export interface WeeklyTask {
  id: string;
  name: string;
  nameAr: string;
  description: string;
  descriptionAr: string;
  eventType: string;
  target: number;
  pointsReward: number;
  coinsReward: number;
  icon: string;
  sortOrder: number;
  progress: number;
  completedAt?: string;
  claimedAt?: string;
}

export interface VipTier {
  id: string;
  name: string;
  nameAr: string;
  minPoints: number;
  pointsMultiplier: number;
  dailyCoinBonus: number;
  challengeSlots: number;
  color: string;
  sortOrder: number;
}

export interface RewardChallenge {
  id: string;
  name: string;
  nameAr: string;
  description: string;
  descriptionAr: string;
  eventType: string;
  target: number;
  pointsReward: number;
  coinsReward: number;
  icon: string;
  sortOrder: number;
  isActive: boolean;
  progress?: number;
  claimed?: boolean;
}

export interface DailyGiftStatus {
  claimed: boolean;
  claimDate?: string;
  dayNumber?: number;
  streak: number;
  points?: number;
  coins?: number;
}

export interface WeeklyVipLeaderboardEntry {
  leaderboardRank: number;
  userId: string;
  displayName: string;
  photoUrl?: string;
  vipTier: string;
  weeklyPoints: number;
  isMe: boolean;
}

export interface RewardsSummary {
  /**
   * True when the read failed. The numbers below are then unknown, not zero, and a
   * screen must show a dash (or nothing) rather than paint a 0 the database never said.
   */
  loadFailed?: boolean;
  points: number;
  coins: number;
  level: number;
  dailyStreak: number;
  lastDailyClaim?: string;
  vipTier: string;
  currentLevel?: RewardLevel;
  nextLevel?: RewardLevel;
  currentVip?: VipTier;
  nextVip?: VipTier;
  badges: RewardBadge[];
  recentEntries: RewardLedgerEntry[];
  dailyGift?: DailyGiftStatus;
  dailyChallenges?: RewardChallenge[];
}

export interface SmartReviewCard {
  topic: string;
  attempts: number;
  accuracy: number;
  lastAttemptAt?: string;
  quizIds: string[];
}

export interface PersonalLearningPeriod {
  days: number;
  completed: number;
  accuracy: number;
}

export interface PersonalLearningImprovement {
  currentPeriod: PersonalLearningPeriod;
  previousPeriod: PersonalLearningPeriod;
  accuracyChange: number;
  completionChange: number;
}

export interface LearningStreakStatus {
  currentStreak: number;
  longestStreak: number;
  protectionDays: number;
  checkedInToday: boolean;
  lastLoginDate?: string;
  lastProtectionEarnedAt?: string;
  lastProtectionUsedFor?: string;
}

export interface LearningClassChallenge {
  id: string;
  title: string;
  description: string;
  targetCount: number;
  currentCount: number;
  endsAt: string;
  completedAt?: string;
  rewardPoints: number;
  myContributions: number;
  claimed: boolean;
}

export interface LearningSeasonRewardChoice {
  key: string;
  type: 'points' | 'coins' | 'badge';
  amount: number;
  badgeId?: string;
  requiredQuizzes: number;
}

export interface ActiveLearningSeason {
  season: { id: string; name: string; nameAr?: string; description?: string; descriptionAr?: string; endsAt: string } | null;
  completedQuizzes: number;
  choices: LearningSeasonRewardChoice[];
  claimedChoice?: string;
}

export interface KnowledgeDuelRound {
  sequence: number;
  promptAr: string;
  promptEn: string;
  options: string[];
}

export interface KnowledgeDuelState {
  status: 'waiting' | 'active' | 'completed' | 'expired' | 'cancelled';
  questionCount: number;
  answeredCount: number;
  opponentFinished: boolean;
  round?: KnowledgeDuelRound;
  result?: { myScore: number; opponentScore: number; outcome: 'win' | 'tie' | 'loss' };
}

export type MotivationUsageTab = 'motivation' | 'motivation-lucky' | 'motivation-brain' | 'motivation-review' | 'motivation-season' | 'motivation-duel' | 'motivation-store';

export interface MotivationUsageTabMetric {
  tab: MotivationUsageTab;
  uniqueDailyOpens: number;
  uniqueLearners: number;
  uniqueDailyEngagements: number;
}

export interface MotivationUsageDailyMetric {
  date: string;
  uniqueDailyOpens: number;
  uniqueLearners: number;
}

export interface MotivationUsageSummary {
  windowDays: number;
  totalUniqueDailyOpens: number;
  totalUniqueLearners: number;
  totalUniqueDailyEngagements: number;
  tabs: MotivationUsageTabMetric[];
  daily: MotivationUsageDailyMetric[];
}

/** Whole-history counters read from public.get_player_stats, when that function exists. */
export interface PlayerCounters {
  xp: number;
  attempts: number;
  quizzesSolved: number;
  quizzesCreated: number;
  accuracy: number | null;
  perfect: number;
  best: number;
}

export interface UserStats {
  userId: string;
  /** Server-computed counters over every attempt; preferred over recomputing from a page. */
  counters?: PlayerCounters;
  /**
   * True when the row could not be read. Every counter on the object is then unknown
   * rather than zero; screens show a dash and offer a retry instead of printing 0.
   */
  loadFailed?: boolean;
  name: string;
  photoURL?: string;
  isPremium?: boolean;
  planId?: string;
  planName?: string;
  renewalDate?: string;
  membershipStatus?: 'free' | 'active' | 'expired';
  isMembershipExpired?: boolean;
  isLifetime?: boolean;
  isFounder?: boolean;
  isSuspended?: boolean;
  categoryId?: string;
  createdQuizzes: Quiz[];
  completions: QuizCompletion[];
  ratedQuestions?: QuestionRating[];
  bio?: string;
  location?: string;
  coverUrl?: string;
  email?: string;
  joinedDate?: string;
  badgeSymbol?: string;
  badgeColor?: string;
  customId?: string;
  followersCount?: number;
  followingCount?: number;
  isFollowing?: boolean;
  phone?: string;
  activeFrameId?: string;
  activeQuizFrameId?: string;
  /** Photo placement inside the active frame, shared by every viewer. Absent means centred. */
  framePhotoPan?: { x?: number; y?: number } | null;
  isAdmin?: boolean;
  badgeTier?: 'none' | 'verified' | 'pro' | 'premium' | 'team' | 'enterprise' | 'lifetime' | 'founder' | 'royal';
  nameColor?: 'default' | 'gold' | 'neon_green' | 'neon_pink' | 'neon_blue' | 'silver' | 'diamond';
  verificationBadge?: { id: string; name: string; nameAr: string; imageUrl: string; description?: string; descriptionAr?: string } | null;
  xp?: number;
  points?: number;
  coins?: number;
  rewardLevel?: number;
  onboarded?: boolean;
}

export interface GlobalLeaderboardUser {
  userId: string;
  customId: string;
  name: string;
  photoUrl: string;
  xp: number;
  level: number;
  // null means "no real data yet" - the UI shows a dash instead of inventing a number.
  accuracy: number | null;
  quizzesSolved: number | null;
  quizzesCreated: number;
  isPremium: boolean;
  badgeTier: string;
  activeFrameId?: string;
  coverUrl?: string;
  rank: number;
}

export interface UserSession {
  id: string;
  userId: string;
  device: string;
  ipAddress?: string;
  location?: string;
  lastActive: string;
  isCurrent?: boolean;
}

export interface QuestionRating {
  id: string; // userId_questionId
  userId: string;
  quizId: string;
  quizTitle: string;
  questionId: string;
  questionText: string;
  ratingValue: 'like' | 'dislike';
  createdAt: string;
}

export interface GeneratedQuestion {
  number?: number;
  text: string;
  coverageId?: string;
  type: 'mcq' | 'tf' | 'essay';
  options?: string[];
  correctIndex?: number;
  correctAnswer?: string;
  explanation?: string;
  imageUrl?: string;
  /** Where the correct answer came from in the file. Sent by the extractor, shown in the editor. */
  answerSource?: AnswerSource;
  /** True when the row needs a person to look at it: no key, or two reads that disagree. */
  reviewRequired?: boolean;
  /** Set when the extractor turned a statement into a question, so the editor can say so. */
  questionShape?: 'statement';
  /** The fields whose language differs from the file's language, comma separated. */
  languageMismatch?: string;
  /** Set when the row's text does not look right, so a person should read it before it ships. */
  textUnclear?: string;
  /** Set when the row came out of a model reading a scan rather than the file's own text. */
  ocrReview?: boolean;
}

/**
 * How the correct answer was established, so the editor can say where a key came from.
 *
 * Only the first group is evidence from the document itself: a mark inside the option, the file's own
 * font weight, a printed key entry, a key table, or the answer phrase found in the source. The second
 * group is a model's word for it — reviewed, repaired, guessed — and a model reading a photograph is
 * exactly what must not be shown as a confirmed answer.
 *
 * `audited` and `audited-corrected` sit with the document evidence by the owner's decision: the audit
 * is a second call that judges each answer against the source text alone, and its whole purpose is to
 * earn the green badge instead of asking the student for it. `audited-corrected` says the audit moved
 * the answer, so the editor can say so in the tooltip.
 */
export type AnswerSource =
  | 'marked'
  | 'font'
  | 'label'
  | 'key'
  | 'key-table'
  | 'grounded'
  | 'audited'
  | 'audited-corrected'
  | 'reviewed'
  | 'ai-accepted'
  | 'unsupported'
  | 'none';

export interface GenerationCoverage {
  sourceChars: number;
  sectionCount: number;
  sectionsProcessed: number;
  sectionsFailed: number;
  /** Sections the model answered with nothing usable. Not a failure: that part had no question. */
  sectionsEmpty?: number;
  /** Questions returned with no marked answer. They are kept with the key unset. */
  questionsWithoutMarkedAnswer?: number;
  /** The guard's reason for each refusal it made, so rejections can be read one by one. */
  groundingDropSamples?: Array<{ question: string; term: string }>;
  questionsProposed: number;
  questionsRepaired: number;
  questionsDropped: number;
  droppedByReason: { tooFewOptions: number; unresolvableAnswerKey: number; unsupportedGrounding: number; duplicates: number; /** Rows whose stem was not in the reading. The route counts them; the banner needs them. */ notInSource?: number };
  questionsReturned: number;
  /**
   * Whole sentences the run wants the reader to see, already in their language. A scanned file puts
   * the sentence saying the read is approximate here, and it has to reach the screen: it was written
   * into the response and nothing rendered it.
   */
  warnings?: string[];
}

export interface GeneratedQuiz {
  title: string;
  description: string;
  questions: GeneratedQuestion[];
  coverage?: GenerationCoverage;
}
export function getUserRoleAndPlan(stats: UserStats | null): { role: 'student' | 'teacher'; plan: 'Free' | 'Silver' | 'Gold' | 'Diamond' } {
  let plan: 'Free' | 'Silver' | 'Gold' | 'Diamond' = 'Free';

  if (stats && stats.planName) {
    const p = stats.planName.toLowerCase();
    if (p.includes('diamond') || p.includes('الماسية')) plan = 'Diamond';
    else if (p.includes('gold') || p.includes('الذهبية')) plan = 'Gold';
    else if (p.includes('silver') || p.includes('الفضية')) plan = 'Silver';
  }

  // Purely subscription-based role determination to erase Bio-Based/Text-Based Role Locking
  // ANY user account with 'Gold' or 'Diamond' plan is granted full 'teacher' (creator) capabilities, others are 'student'
  const role: 'student' | 'teacher' = (plan === 'Gold' || plan === 'Diamond') ? 'teacher' : 'student';

  return { role, plan };
}
