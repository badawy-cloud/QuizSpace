import React, { useState } from 'react';
import { quizQuestionCount } from '../lib/quizQuestionCount';
import { summarizeCompletions, type PlayerStats } from '../lib/playerStats';
import { Quiz, QuizCompletion } from '../types';
import {
  LineChart, Line, XAxis, YAxis, CartesianGrid, Tooltip, ResponsiveContainer, BarChart, Bar, Cell, PieChart, Pie
} from 'recharts';
import {
  Activity, TrendingUp, Users, Award, BookOpen, Clock, BarChart3, CheckCircle2, Star, Calendar, RefreshCw, ChevronRight, Play, GraduationCap, Flame, Gem, Target, ShieldCheck
} from 'lucide-react';

interface AnalyticsDashboardProps {
  userId: string;
  quizzes: Quiz[];
  completions: QuizCompletion[];
  lang: 'ar' | 'en';
  onStartQuiz?: (quizId: string) => void;
  isLoading?: boolean;
  /** Canonical XP, level and accuracy. Analytics may not compute its own version of them. */
  playerStats?: PlayerStats | null;
}

export function AnalyticsDashboard({ userId, quizzes, completions, lang, onStartQuiz, isLoading = false, playerStats = null }: AnalyticsDashboardProps) {
  const isAr = lang === 'ar';
  const [activeTab, setActiveTab] = useState<'solving' | 'creating'>('solving');

  // ----------------------------------------------------
  // Aggregate Data: solving/taking progress
  // ----------------------------------------------------
  const mySolvingCompletions = completions
    .filter(c => c.takerId === userId)
    .sort((a, b) => new Date(a.createdAt).getTime() - new Date(b.createdAt).getTime());

  // One definition for the whole app: solved = attempts recorded, accuracy = the weighted score
  // the leaderboard ranks on. This page used to average per-attempt percentages and to invent
  // 100 XP per solve, which is why it showed a third XP total for the same person.
  const canonical = summarizeCompletions(mySolvingCompletions);
  // The two counts below are the server's when the server answered, exactly as accuracy and xp
  // already are. The array this page receives can be one page of a longer history, so counting it
  // is counting a page: that is why this page said "0 quizzes completed" next to a real accuracy.
  // A failed read leaves both unknown, and an unknown number is a dash, never a zero.
  const statsUnknown = Boolean(playerStats?.loadFailed);
  const totalQuizzesSolved = playerStats?.solved ?? canonical.solved;

  // A rate is a number or nothing. Unknown is null here, and null renders as a dash, never as 0%.
  const avgRaw = playerStats ? playerStats.accuracy : canonical.accuracy;
  const avgSolvingPercentage = avgRaw !== null && avgRaw !== undefined && Number.isFinite(Number(avgRaw))
    ? Number(avgRaw)
    : null;

  const perfectCompletions = playerStats?.perfect ?? canonical.perfect;
  // XP is users.xp and nothing else. No page may add a formula of its own to it.
  const totalSolvedExp = playerStats?.xp ?? 0;
  // The best attempt is a maximum over rows, and Math.max() of no rows is -Infinity. That reached
  // the page as "-Infinity%" because the solved count comes from the server while the rows were
  // still empty. Rows first, then the server's own best, and null when neither can answer.
  const bestFromRows = mySolvingCompletions.reduce((max, completion) => {
    if (!(completion.totalQuestions > 0)) return max;
    const pct = Math.round((completion.score / completion.totalQuestions) * 100);
    return pct > max ? pct : max;
  }, Number.NEGATIVE_INFINITY);
  const serverBest = playerStats && Number.isFinite(Number(playerStats.best)) && Number(playerStats.best) > 0
    ? Number(playerStats.best)
    : null;
  const bestSolvingPercentage: number | null = Number.isFinite(bestFromRows) ? bestFromRows : serverBest;

  // Preparing data for Taking Score Chart (Line)
  const scoreProgressData = mySolvingCompletions.map((c, idx) => {
    const percent = c.totalQuestions > 0 ? Math.round((c.score / c.totalQuestions) * 100) : 0;
    return {
      index: idx + 1,
      quizTitle: c.quizTitle,
      percentage: percent,
      scoreText: `${c.score}/${c.totalQuestions}`,
      date: new Date(c.createdAt).toLocaleDateString(isAr ? 'ar-EG-u-nu-latn' : 'en-US', { month: 'short', day: 'numeric' })
    };
  });

  // Preparing data for score ranges (Bar)
  const rangeHigh = mySolvingCompletions.filter(c => c.totalQuestions > 0 && (c.score / c.totalQuestions) >= 0.8).length;
  const rangeMed = mySolvingCompletions.filter(c => c.totalQuestions > 0 && (c.score / c.totalQuestions) >= 0.5 && (c.score / c.totalQuestions) < 0.8).length;
  const rangeLow = mySolvingCompletions.filter(c => c.totalQuestions > 0 && (c.score / c.totalQuestions) < 0.5).length;

  const scoreRangeData = [
    { name: isAr ? 'ممتاز (80-100%)' : 'High (80-100%)', count: rangeHigh, color: '#10b981' },
    { name: isAr ? 'متوسط (50-79%)' : 'Medium (50-79%)', count: rangeMed, color: '#6366f1' },
    { name: isAr ? 'مقبول (<50%)' : 'Needs Review (<50%)', count: rangeLow, color: '#ef4444' }
  ];

  // ----------------------------------------------------
  // Aggregate Data: creating / authoring analytics
  // ----------------------------------------------------
  const myCreatedQuizzes = quizzes.filter(q => q.creatorId === userId);
  const myCreatedQuizIds = myCreatedQuizzes.map(q => q.id);
  const globalPlaysOnMyQuizzes = completions
    .filter(c => myCreatedQuizIds.includes(c.quizId))
    .sort((a, b) => new Date(a.createdAt).getTime() - new Date(b.createdAt).getTime());

  const totalPlays = globalPlaysOnMyQuizzes.length;
  const totalRatingsCount = myCreatedQuizzes.reduce((acc, q) => acc + (q.ratingsCount || 0), 0);

  const creatorAvgRating = myCreatedQuizzes.filter(q => q.ratingsCount > 0).length > 0
    ? (myCreatedQuizzes.reduce((acc, q) => acc + (q.avgRating || 0), 0) / myCreatedQuizzes.filter(q => q.ratingsCount > 0).length).toFixed(1)
    : '5.0';

  const averagePlaysPerCreatedQuiz = myCreatedQuizzes.length > 0 ? Math.round(totalPlays / myCreatedQuizzes.length) : 0;

  // Create category breakdown
  const categoryMap: { [key: string]: number } = {};
  myCreatedQuizzes.forEach(q => {
    const cat = q.category || (isAr ? 'عام' : 'General');
    categoryMap[cat] = (categoryMap[cat] || 0) + 1;
  });
  const categoryData = Object.keys(categoryMap).map(key => ({
    name: key,
    value: categoryMap[key]
  }));

  const COLORS = ['#6366f1', '#a855f7', '#06b6d4', '#10b981', '#f59e0b', '#ec4899'];

  const teacherQuizPerformance = myCreatedQuizzes.map((quiz) => {
    const attempts = globalPlaysOnMyQuizzes.filter((completion) => completion.quizId === quiz.id);
    const validAttempts = attempts.filter((completion) => completion.totalQuestions > 0);
    const averageAccuracy = validAttempts.length > 0
      ? Math.round(validAttempts.reduce((sum, completion) => sum + (completion.score / completion.totalQuestions) * 100, 0) / validAttempts.length)
      : 0;
    const passRate = validAttempts.length > 0
      ? Math.round((validAttempts.filter((completion) => completion.score / completion.totalQuestions >= 0.5).length / validAttempts.length) * 100)
      : 0;
    return {
      quiz,
      attempts,
      studentCount: new Set(attempts.map((completion) => completion.takerId).filter(Boolean)).size,
      averageAccuracy,
      passRate,
      bestAccuracy: validAttempts.length > 0 ? Math.max(...validAttempts.map((completion) => Math.round((completion.score / completion.totalQuestions) * 100))) : 0,
    };
  });
  const totalTeacherAttempts = teacherQuizPerformance.reduce((sum, item) => sum + item.attempts.length, 0);
  const totalTeacherStudents = new Set(globalPlaysOnMyQuizzes.map((completion) => completion.takerId).filter(Boolean)).size;
  const teacherAverageAccuracy = teacherQuizPerformance.filter((item) => item.attempts.length > 0).length > 0
    ? Math.round(teacherQuizPerformance.filter((item) => item.attempts.length > 0).reduce((sum, item) => sum + item.averageAccuracy, 0) / teacherQuizPerformance.filter((item) => item.attempts.length > 0).length)
    : 0;
  const hardestTeacherQuiz = [...teacherQuizPerformance].filter((item) => item.attempts.length > 0).sort((a, b) => a.averageAccuracy - b.averageAccuracy)[0];
  const mostEngagedTeacherQuiz = [...teacherQuizPerformance].sort((a, b) => b.attempts.length - a.attempts.length)[0];

  if (isLoading) {
    return (
      <div aria-busy="true" className="mx-auto max-w-7xl space-y-6" dir={isAr ? 'rtl' : 'ltr'}>
        <div className="h-32 animate-pulse rounded-[28px] bg-slate-100 dark:bg-slate-900" />
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
          {[0, 1, 2, 3].map((index) => <div key={index} className="h-32 animate-pulse rounded-3xl bg-slate-100 dark:bg-slate-900" />)}
        </div>
        <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
          <div className="h-80 animate-pulse rounded-[28px] bg-slate-100 lg:col-span-8 dark:bg-slate-900" />
          <div className="h-80 animate-pulse rounded-[28px] bg-slate-100 lg:col-span-4 dark:bg-slate-900" />
        </div>
      </div>
    );
  }

  return (
    <div className="mx-auto max-w-7xl space-y-6 sm:space-y-8" dir={isAr ? 'rtl' : 'ltr'}>

      {/* Title block */}
      <div data-guide="analytics-head" className="relative overflow-hidden rounded-[28px] border border-slate-200 bg-white p-5 shadow-sm dark:border-slate-800 dark:bg-slate-950/65 sm:p-6">
        <div className="pointer-events-none absolute -top-16 left-8 h-36 w-36 rounded-full bg-[#2AC3BB]/10 blur-3xl" />
        <div className="relative flex flex-col gap-5 md:flex-row md:items-center md:justify-between">
        <div className="flex items-center gap-4 text-right" style={{ textAlign: isAr ? 'right' : 'left' }}>
          <div className="w-12 h-12 bg-primary/10 text-primary rounded-2xl flex items-center justify-center border border-primary/20">
            <BarChart3 className="w-6 h-6" />
          </div>
          <div>
            <h2 className="font-display text-2xl font-black text-slate-900 dark:text-white">
              {isAr ? 'تحليلات التعلّم والأثر' : 'Learning and impact analytics'}
            </h2>
            <p className="mt-1 text-xs font-medium leading-5 text-slate-600 dark:text-slate-400">
              {isAr ? 'تابع تقدمك الفعلي، واكتشف أين تحتاج إلى مراجعة، وراقب أثر اختباراتك المنشورة.' : 'Track real progress, see where to review, and understand the reach of your published quizzes.'}
            </p>
          </div>
        </div>

        {/* Dynamic Glass Tabs Switcher */}
        <div className="flex bg-slate-100 dark:bg-slate-900/60 p-1.5 rounded-2xl border border-slate-200/50 dark:border-slate-800 shrink-0">
          <button
            onClick={() => setActiveTab('solving')}
            aria-pressed={activeTab === 'solving'}
            className={`flex min-h-11 items-center gap-2 px-4 py-2.5 rounded-xl font-black text-xs transition-all cursor-pointer ${
              activeTab === 'solving'
                ? 'bg-primary text-white shadow-md shadow-primary/15'
                : 'text-slate-500 hover:text-slate-800 dark:hover:text-slate-200'
            }`}
          >
            <GraduationCap className="w-4 h-4" />
            <span>{isAr ? 'نتائجي وتقدمي' : 'My progress'}</span>
          </button>

          <button
            onClick={() => setActiveTab('creating')}
            aria-pressed={activeTab === 'creating'}
            className={`flex min-h-11 items-center gap-2 px-4 py-2.5 rounded-xl font-black text-xs transition-all cursor-pointer ${
              activeTab === 'creating'
                ? 'bg-primary text-white shadow-md shadow-primary/15'
                : 'text-slate-500 hover:text-slate-800 dark:hover:text-slate-200'
            }`}
          >
            <BookOpen className="w-4 h-4" />
            <span>{isAr ? 'أداء اختباراتي المنشورة' : 'My published quizzes'}</span>
          </button>
        </div>
        </div>
      </div>


        {activeTab === 'solving' ? (
          <div




            className="space-y-8"
          >
            {/* SOLVING METRICS GRIDS */}
            <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-5">
              {[
                {
                  label: isAr ? 'معدل الدقة الإجمالي' : 'Overall Accuracy',
                  val: avgSolvingPercentage === null || statsUnknown ? '—' : `${avgSolvingPercentage}%`,
                  icon: <Activity className="w-5 h-5 text-[#007472] dark:text-[#2AC3BB]" />,
                  bg: 'bg-[#007472]/5 border-[#007472]/10 dark:bg-[#2AC3BB]/5 dark:border-[#2AC3BB]/10'
                },
                {
                  label: isAr ? 'الاختبارات المنجزة' : 'Quizzes Completed',
                  val: statsUnknown ? '—' : totalQuizzesSolved,
                  icon: <CheckCircle2 className="w-5 h-5 text-emerald-500" />,
                  bg: 'bg-emerald-500/5 border-emerald-500/10'
                },
                {
                  label: isAr ? 'الدرجات الكاملة (100%)' : 'Perfect Matches',
                  val: statsUnknown ? '—' : perfectCompletions,
                  icon: <Award className="w-5 h-5 text-amber-500" />,
                  bg: 'bg-amber-500/5 border-amber-500/10'
                },
                {
                  label: isAr ? 'نقاط الخبرة (XP)' : 'Knowledge XP',
                  val: `${totalSolvedExp.toLocaleString('en-US')} XP`,
                  icon: <Gem className="w-5 h-5 text-[#EE8361]" />,
                  bg: 'bg-[#EE8361]/5 border-[#EE8361]/10'
                }
              ].map((m) => (
                <div key={m.label} className="uipro-glass-surface flex items-center justify-between rounded-3xl border border-slate-200 p-5 shadow-sm transition-colors hover:border-[#007472]/40 dark:border-slate-800 dark:hover:border-[#2AC3BB]/50">
                  <div className="space-y-1 text-right" style={{ textAlign: isAr ? 'right' : 'left' }}>
                    <span className="text-xs text-slate-600 dark:text-slate-300 font-extrabold uppercase tracking-wider block">{m.label}</span>
                    <span className="text-xl font-black text-slate-800 dark:text-white font-mono block">{m.val}</span>
                  </div>
                  <div className={`p-3 rounded-xl border flex items-center justify-center shrink-0 ${m.bg}`}>
                    {m.icon}
                  </div>
                </div>
              ))}
            </div>

            {totalQuizzesSolved > 0 && (
              <div className="flex flex-col gap-3 rounded-3xl border border-[#007472]/20 bg-[#007472]/5 dark:border-[#2AC3BB]/20 dark:bg-[#007472]/10 p-5 sm:flex-row sm:items-center sm:justify-between">
                <div>
                  <p className="text-xs font-black text-[#007472] dark:text-[#2AC3BB]">{isAr ? 'قراءة سريعة لأدائك' : 'A quick read on your progress'}</p>
                  <p className="mt-1 text-sm font-bold text-slate-800 dark:text-slate-100">
                    {avgSolvingPercentage === null
                      ? (isAr ? 'لا توجد نسبة دقة بعد لقراءتها.' : 'There is no accuracy to read yet.')
                      : avgSolvingPercentage >= 80
                        ? (isAr
                            ? (bestSolvingPercentage === null
                                ? 'نتيجتك مستقرة. واصل على نفس النمط.'
                                : `نتيجتك مستقرة؛ أفضل دقة وصلت إلى ${bestSolvingPercentage}%. واصل على نفس النمط.`)
                            : (bestSolvingPercentage === null
                                ? 'Your performance is steady. Keep the pattern going.'
                                : `Your performance is steady; your best accuracy is ${bestSolvingPercentage}%. Keep the pattern going.`))
                        : (isAr ? `متوسطك ${avgSolvingPercentage}%؛ ابدأ بمراجعة آخر محاولة أقل من 80% ثم أعد التحدي.` : `Your average is ${avgSolvingPercentage}%; review the most recent attempt below 80%, then replay it.`)}
                  </p>
                </div>
                {bestSolvingPercentage !== null && (
                  <span className="inline-flex shrink-0 items-center rounded-xl bg-white px-3 py-2 text-xs font-black text-[#007472] shadow-sm dark:bg-slate-950 dark:text-[#2AC3BB]">{isAr ? `الأفضل ${bestSolvingPercentage}%` : `Best ${bestSolvingPercentage}%`}</span>
                )}
              </div>
            )}

            {/* CHARTS CONTAINER */}
            {!statsUnknown && totalQuizzesSolved === 0 ? (
              <div className="uipro-glass-surface text-center py-20 rounded-[32px] border border-slate-200/60 dark:border-slate-800 flex flex-col items-center justify-center space-y-4">
                <div className="w-16 h-16 bg-slate-100 dark:bg-slate-800 rounded-full flex items-center justify-center text-slate-600 dark:text-slate-300">
                  <GraduationCap className="w-8 h-8" />
                </div>
                <div className="space-y-2">
                  <h4 className="font-bold text-slate-700 dark:text-slate-200">{isAr ? 'لا توجد اختبارات محلولة بعد' : 'No Study Records Found'}</h4>
                  <p className="text-xs text-slate-600 dark:text-slate-300 font-medium max-w-sm mx-auto leading-relaxed">
                    {isAr ? 'قم بحل أي اختبار من الصفحة الرئيسية لتبدأ إحصاءاتك بالظهور والتحليل التفصيلي هنا!' : 'Solve any science quiz from the exploration catalog to initiate your intelligence charts here.'}
                  </p>
                </div>
              </div>
            ) : (
              <div className="grid grid-cols-1 lg:grid-cols-12 gap-8">

                {/* Score progress over time Line Chart */}
                <div className="uipro-glass-surface lg:col-span-8 border border-slate-200/80 dark:border-slate-800 p-6 rounded-[28px] shadow-xs">
                  <h3 className="text-sm font-black text-slate-700 dark:text-slate-200 mb-6 flex items-center gap-2">
                    <TrendingUp className="w-4.5 h-4.5 text-primary" />
                    <span>{isAr ? 'منحنى التطور المعرفي الأكاديمي' : 'Cognitive Growth Curve'}</span>
                  </h3>
                  <div className="h-[280px] w-full">
                    <ResponsiveContainer width="100%" height="100%">
                      <LineChart data={scoreProgressData} margin={{ left: -10, right: 10, top: 10, bottom: 5 }}>
                        <CartesianGrid strokeDasharray="3 3" vertical={false} stroke="rgba(148, 163, 184, 0.1)" />
                        <XAxis dataKey="date" tickLine={false} style={{ fontSize: 10, fontWeight: 700, fill: '#94a3b8' }} />
                        <YAxis tickLine={false} domain={[0, 100]} style={{ fontSize: 10, fontWeight: 700, fill: '#94a3b8' }} />
                        <Tooltip
                          content={({ active, payload }) => {
                            if (active && payload && payload.length) {
                              const item = payload[0].payload;
                              return (
                                <div className="bg-slate-900 text-white p-3.5 rounded-xl shadow-xl border border-slate-800 text-right space-y-1 text-xs">
                                  <p className="font-black text-slate-100">{item.quizTitle}</p>
                                  <p className="font-bold text-[#007472] dark:text-[#2AC3BB]">{isAr ? `الدرجة: %${item.percentage}` : `Accuracy: ${item.percentage}%`}</p>
                                  <p className="text-xs text-slate-400 font-mono">{isAr ? `النتيجة: ${item.scoreText}` : `Result: ${item.scoreText}`}</p>
                                </div>
                              );
                            }
                            return null;
                          }}
                        />
                        <Line
                          type="monotone"
                          dataKey="percentage"
                          stroke="#6366f1"
                          strokeWidth={4}
                          dot={{ r: 5, strokeWidth: 2, fill: '#fff' }}
                          activeDot={{ r: 8 }}
                        />
                      </LineChart>
                    </ResponsiveContainer>
                  </div>
                </div>

                {/* Score Range Distribution Bar Chart */}
                <div className="uipro-glass-surface lg:col-span-4 border border-slate-200/80 dark:border-slate-800 p-6 rounded-[28px] shadow-xs">
                  <h3 className="text-sm font-black text-slate-700 dark:text-slate-200 mb-6 flex items-center gap-2">
                    <Activity className="w-4.5 h-4.5 text-[#007472] dark:text-[#2AC3BB]" />
                    <span>{isAr ? 'توزيع درجات الإجابات' : 'Result Category Ratios'}</span>
                  </h3>
                  <div className="h-[280px] w-full">
                    <ResponsiveContainer width="100%" height="100%">
                      <BarChart data={scoreRangeData} margin={{ left: -20, right: 5, top: 10, bottom: 5 }}>
                        <CartesianGrid strokeDasharray="3 3" vertical={false} stroke="rgba(148, 163, 184, 0.1)" />
                        <XAxis dataKey="name" tickLine={false} style={{ fontSize: 9, fontWeight: 700, fill: '#94a3b8' }} />
                        <YAxis tickLine={false} allowDecimals={false} style={{ fontSize: 10, fontWeight: 700, fill: '#94a3b8' }} />
                        <Tooltip />
                        <Bar dataKey="count" radius={[8, 8, 0, 0]}>
                          {scoreRangeData.map((entry, index) => (
                            <Cell  fill={entry.color} />
                          ))}
                        </Bar>
                      </BarChart>
                    </ResponsiveContainer>
                  </div>
                </div>

              </div>
            )}

            {/* SOLVING LOG TABLE */}
            {totalQuizzesSolved > 0 && (
              <div className="uipro-glass-surface border border-slate-200/80 dark:border-slate-800 rounded-[28px] overflow-hidden shadow-xs">
                <div className="p-6 border-b border-slate-100 dark:border-slate-800 flex items-center justify-between">
                  <h3 className="text-sm font-black text-slate-700 dark:text-slate-100">{isAr ? 'سجل المحاولات والأداء التفصيلي ' : 'Study Attempt History '}</h3>
                  <span className="text-xs bg-slate-100 dark:bg-slate-800 px-2.5 py-1 rounded-lg text-slate-500 font-extrabold">{totalQuizzesSolved} {isAr ? 'محاولات' : 'Attempts'}</span>
                </div>

                <div className="overflow-x-auto">
                  <table className="w-full text-right" style={{ textAlign: isAr ? 'right' : 'left' }}>
                    <thead>
                      <tr className="bg-slate-50/70 dark:bg-slate-900/40 text-slate-400 font-black text-xs uppercase border-b border-slate-100 dark:border-slate-800">
                        <th className="px-6 py-4">{isAr ? 'الاختبار' : 'Quiz Title'}</th>
                        <th className="px-6 py-4">{isAr ? 'الدرجة' : 'Score'}</th>
                        <th className="px-6 py-4">{isAr ? 'نسبة الدقة' : 'Accuracy'}</th>
                        <th className="px-6 py-4">{isAr ? 'التاريخ والوقت' : 'Date Taken'}</th>
                        <th className="px-6 py-4 text-center">{isAr ? 'مراجعة وتقييم' : 'Feedback'}</th>
                        <th className="px-6 py-4 text-center">{isAr ? 'إعادة التحدي' : 'Action'}</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100 dark:divide-slate-800/80 text-xs text-slate-650 dark:text-slate-300 font-medium">
                      {[...mySolvingCompletions].reverse().map((completion) => {
                        const scoreRatio = completion.totalQuestions > 0 ? (completion.score / completion.totalQuestions) : 0;
                        const accuracyStr = `${Math.round(scoreRatio * 100)}%`;
                        let badgeColor = 'bg-red-500/10 text-red-500';
                        if (scoreRatio >= 0.8) badgeColor = 'bg-emerald-500/10 text-emerald-500';
                        else if (scoreRatio >= 0.5) badgeColor = 'bg-[#007472]/10 text-[#007472] dark:bg-[#2AC3BB]/10 dark:text-[#2AC3BB]';

                        return (
                          <tr  className="hover:bg-slate-50/50 dark:hover:bg-slate-900/30 transition-colors">
                            <td className="px-6 py-4.5 font-bold text-slate-800 dark:text-slate-200 max-w-[200px] truncate">{completion.quizTitle}</td>
                            <td className="px-6 py-4.5 font-mono font-bold text-slate-700 dark:text-slate-300">
                              <span dir="ltr">{completion.score} / {completion.totalQuestions}</span>
                            </td>
                            <td className="px-6 py-4.5">
                              <span className={`px-2.5 py-1 rounded-full text-xs font-black ${badgeColor}`}>{accuracyStr}</span>
                            </td>
                            <td className="px-6 py-4.5 text-slate-400 font-bold font-mono">
                              {new Date(completion.createdAt).toLocaleDateString(isAr ? 'ar-EG-u-nu-latn' : 'en-US')}
                            </td>
                            <td className="px-6 py-4.5">
                              <div className="flex flex-col items-center justify-center gap-1">
                                {completion.rating ? (
                                  <div className="flex items-center text-amber-500 font-bold gap-0.5">
                                    <Star className="w-3 h-3 fill-amber-500" />
                                    <span className="text-xs">{completion.rating} </span>
                                  </div>
                                ) : (
                                  <span className="text-xs text-slate-400">-</span>
                                )}
                                {completion.feedback && (
                                  <span className="text-xs text-slate-400 italic max-w-[120px] truncate" title={completion.feedback}>
                                    "{completion.feedback}"
                                  </span>
                                )}
                              </div>
                            </td>
                            <td className="px-6 py-4.5 text-center">
                              {onStartQuiz && (
                                <button
                                  onClick={() => onStartQuiz(completion.quizId)}
                                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-primary hover:bg-primary-hover text-white text-xs font-black transition-all hover:scale-103 cursor-pointer"
                                >
                                  <Play className="w-2.5 h-2.5 fill-white" />
                                  <span>{isAr ? 'ابدأ من جديد' : 'Replay'}</span>
                                </button>
                              )}
                            </td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
              </div>
            )}
          </div>
        ) : (
          <div




            className="space-y-8"
          >
            {/* CREATED QUIZZES METRICS GRIDS */}
            <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-5">
              {[
                {
                  label: isAr ? 'الاختبارات المؤلّفة' : 'Created Quizzes',
                  val: myCreatedQuizzes.length,
                  icon: <BookOpen className="w-5 h-5 text-[#007472] dark:text-[#2AC3BB]" />,
                  bg: 'bg-[#007472]/5 border-[#007472]/10 dark:bg-[#2AC3BB]/5 dark:border-[#2AC3BB]/10'
                },
                {
                  label: isAr ? 'إجمالي لعب الطلاب والمحاولات' : 'Global Student Plays',
                  val: totalPlays,
                  icon: <Users className="w-5 h-5 text-[#2AC3BB]" />,
                  bg: 'bg-[#2AC3BB]/5 border-[#2AC3BB]/10'
                },
                {
                  label: isAr ? 'متوسط تقييم اختباراتي' : 'Average Rating',
                  val: `${creatorAvgRating} `,
                  icon: <Star className="w-5 h-5 text-amber-500" />,
                  bg: 'bg-amber-500/5 border-amber-500/10'
                },
                {
                  label: isAr ? 'متوسط التفاعل لكل اختبار' : 'Average plays per quiz',
                  val: averagePlaysPerCreatedQuiz,
                  icon: <Activity className="w-5 h-5 text-emerald-500" />,
                  bg: 'bg-emerald-500/5 border-emerald-500/10'
                }
              ].map((m) => (
                <div key={m.label} className="uipro-glass-surface flex items-center justify-between rounded-3xl border border-slate-200 p-5 shadow-sm transition-colors hover:border-[#007472]/40 dark:border-slate-800 dark:hover:border-[#2AC3BB]/50">
                  <div className="space-y-1 text-right" style={{ textAlign: isAr ? 'right' : 'left' }}>
                    <span className="text-xs text-slate-600 dark:text-slate-300 font-extrabold uppercase tracking-wider block">{m.label}</span>
                    <span className="text-xl font-black text-slate-800 dark:text-white font-mono block">{m.val}</span>
                  </div>
                  <div className={`p-3 rounded-xl border flex items-center justify-center shrink-0 ${m.bg}`}>
                    {m.icon}
                  </div>
                </div>
              ))}
            </div>

              {myCreatedQuizzes.length === 0 ? (
              <div className="uipro-glass-surface text-center py-20 rounded-[32px] border border-slate-200/60 dark:border-slate-800 flex flex-col items-center justify-center space-y-4">
                <div className="w-16 h-16 bg-slate-100 dark:bg-slate-800 rounded-full flex items-center justify-center text-slate-600 dark:text-slate-300">
                  <BookOpen className="w-8 h-8" />
                </div>
                <div className="space-y-2">
                  <h4 className="font-bold text-slate-700 dark:text-slate-200">{isAr ? 'لم تقم بتأليف اختبارات بعد' : 'No Created Quizzes'}</h4>
                  <p className="text-xs text-slate-600 dark:text-slate-300 font-medium max-w-sm mx-auto leading-relaxed">
                    {isAr ? 'أنت لست ناشراً بعد. يمكنك استخدام صفحة إنشاء اختبار لتصميم اختبارات كوزمو الخاصة بك ومشاركتها مع الطلاب!' : 'Author dynamic quizzes inside the Creator workspace to populate student interaction logs and earn premium payout.'}
                  </p>
                </div>
              </div>
            ) : (
              <div className="grid grid-cols-1 lg:grid-cols-12 gap-8">

                {/* Creator Quiz Performance Plays (Bar) */}
                <div className="uipro-glass-surface lg:col-span-7 border border-slate-200/80 dark:border-slate-800 p-6 rounded-[28px] shadow-xs">
                  <h3 className="text-sm font-black text-slate-700 dark:text-slate-200 mb-6 flex items-center gap-2">
                    <Users className="w-4.5 h-4.5 text-primary" />
                    <span>{isAr ? 'معدل لعب الطلاب لكل اختبار' : 'Quiz Interactive Engagement'}</span>
                  </h3>
                  <div className="h-[280px] w-full">
                    <ResponsiveContainer width="100%" height="100%">
                      <BarChart
                        data={myCreatedQuizzes.map(q => ({ name: q.title, plays: q.totalPlays || 0 }))}
                        margin={{ left: -20, right: 5, top: 10, bottom: 5 }}
                      >
                        <CartesianGrid strokeDasharray="3 3" vertical={false} stroke="rgba(148, 163, 184, 0.1)" />
                        <XAxis dataKey="name" tickLine={false} style={{ fontSize: 9, fontWeight: 700, fill: '#94a3b8' }} />
                        <YAxis tickLine={false} allowDecimals={false} style={{ fontSize: 10, fontWeight: 700, fill: '#94a3b8' }} />
                        <Tooltip />
                        <Bar dataKey="plays" fill="#a855f7" radius={[8, 8, 0, 0]} />
                      </BarChart>
                    </ResponsiveContainer>
                  </div>
                </div>

                {/* Creator Category Breakdown (Pie) */}
                <div className="uipro-glass-surface lg:col-span-5 border border-slate-200/80 dark:border-slate-800 p-6 rounded-[28px] shadow-xs">
                  <h3 className="text-sm font-black text-slate-700 dark:text-slate-200 mb-6 flex items-center gap-2">
                    <BarChart3 className="w-4.5 h-4.5 text-[#2AC3BB]" />
                    <span>{isAr ? 'توزيع الاختبارات حسب الفئات' : 'Category Authored Ratios'}</span>
                  </h3>
                  <div className="h-[250px] w-full flex items-center justify-center relative">
                    <ResponsiveContainer width="100%" height="100%">
                      <PieChart>
                        <Pie
                          data={categoryData}
                          cx="50%"
                          cy="50%"
                          innerRadius={60}
                          outerRadius={90}
                          paddingAngle={3}
                          dataKey="value"
                        >
                          {categoryData.map((entry, index) => (
                            <Cell  fill={COLORS[index % COLORS.length]} />
                          ))}
                        </Pie>
                        <Tooltip />
                      </PieChart>
                    </ResponsiveContainer>
                    {/* Floating legend inside card */}
                    <div className="absolute inset-y-0 right-0 flex flex-col justify-center space-y-1 text-xs font-extrabold pr-4 text-slate-500 dark:text-slate-400">
                      {categoryData.map((entry, idx) => (
                        <div  className="flex items-center gap-1.5">
                          <span className="w-2 h-2 rounded-full shrink-0" style={{ backgroundColor: COLORS[idx % COLORS.length] }} />
                          <span>{entry.name}: {entry.value}</span>
                        </div>
                      ))}
                    </div>
                  </div>
                </div>

              </div>
            )}

            {myCreatedQuizzes.length > 0 && (
              <section className="uipro-glass-surface space-y-5 rounded-[28px] border border-[#007472]/20 p-5 shadow-sm dark:border-[#2AC3BB]/20 sm:p-6">
                <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
                  <div>
                    <h3 className="text-lg font-black text-slate-900 dark:text-white">{isAr ? 'أين يحتاج طلابك إلى دعم؟' : 'Where do your students need support?'}</h3>
                  </div>
                  <span className="rounded-xl bg-white/80 px-3 py-2 text-xs font-black text-[#007472] shadow-sm dark:bg-slate-950/70 dark:text-[#2AC3BB]">{totalTeacherStudents} {isAr ? 'طلاب فريدون' : 'unique students'}</span>
                </div>
                <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                  {[
                    { label: isAr ? 'متوسط دقة الطلاب' : 'Student accuracy', value: `${teacherAverageAccuracy}%`, icon: <ShieldCheck className="h-4 w-4 text-emerald-500" /> },
                    { label: isAr ? 'إجمالي المحاولات' : 'Total attempts', value: totalTeacherAttempts, icon: <Users className="h-4 w-4 text-[#EE8361]" /> },
                    { label: isAr ? 'يحتاج مراجعة' : 'Needs review', value: hardestTeacherQuiz?.quiz.title || (isAr ? 'لا توجد بيانات' : 'No data'), icon: <Target className="h-4 w-4 text-amber-500" /> },
                  ].map((item) => <div key={item.label} className="uipro-glass-surface rounded-2xl border border-white/80 p-4 dark:border-slate-800/80"><div className="flex items-center gap-2 text-xs font-black text-slate-600 dark:text-slate-300">{item.icon}{item.label}</div><p className="mt-2 truncate text-base font-black text-slate-900 dark:text-white" title={String(item.value)}>{item.value}</p></div>)}
                </div>
                <div className="uipro-glass-surface overflow-x-auto rounded-2xl border border-slate-200/80 dark:border-slate-800">
                  <table className="w-full min-w-[640px] text-right" style={{ textAlign: isAr ? 'right' : 'left' }}>
                    <thead><tr className="border-b border-slate-100 bg-slate-50/80 text-xs font-black text-slate-500 dark:border-slate-800 dark:bg-slate-900/70 dark:text-slate-400"><th className="px-4 py-3">{isAr ? 'الاختبار' : 'Quiz'}</th><th className="px-4 py-3">{isAr ? 'طلاب' : 'Students'}</th><th className="px-4 py-3">{isAr ? 'محاولات' : 'Attempts'}</th><th className="px-4 py-3">{isAr ? 'الدقة' : 'Accuracy'}</th><th className="px-4 py-3">{isAr ? 'الاجتياز' : 'Pass rate'}</th></tr></thead>
                    <tbody className="divide-y divide-slate-100 text-xs font-bold text-slate-700 dark:divide-slate-800 dark:text-slate-200">{teacherQuizPerformance.map((item) => <tr key={item.quiz.id} className="transition-colors hover:bg-[#007472]/5 dark:hover:bg-[#007472]/15"><td className="max-w-[230px] truncate px-4 py-3" title={item.quiz.title}>{item.quiz.title}</td><td className="px-4 py-3 font-mono">{item.studentCount}</td><td className="px-4 py-3 font-mono">{item.attempts.length}</td><td className="px-4 py-3"><span className={`rounded-lg px-2 py-1 font-mono ${item.averageAccuracy < 50 ? 'bg-rose-500/10 text-rose-600' : item.averageAccuracy < 80 ? 'bg-amber-500/10 text-amber-600' : 'bg-emerald-500/10 text-emerald-600'}`}>{item.averageAccuracy}%</span></td><td className="px-4 py-3 font-mono">{item.passRate}%</td></tr>)}</tbody>
                  </table>
                </div>
              </section>
            )}

            {/* AUTHORING QUIZZES LOG */}
            {myCreatedQuizzes.length > 0 && (
              <div className="uipro-glass-surface border border-slate-200/80 dark:border-slate-800 rounded-[28px] overflow-hidden shadow-xs">
                <div className="p-6 border-b border-slate-100 dark:border-slate-800 flex items-center justify-between">
                  <h3 className="text-sm font-black text-slate-700 dark:text-slate-100">{isAr ? 'تحليلات الاختبارات المؤلّفة ' : 'Authoring Performance Index '}</h3>
                  <span className="text-xs bg-slate-100 dark:bg-slate-800 px-2.5 py-1 rounded-lg text-slate-500 font-extrabold">{myCreatedQuizzes.length} {isAr ? 'اختبار' : 'Quizzes'}</span>
                </div>

                <div className="overflow-x-auto">
                  <table className="w-full text-right" style={{ textAlign: isAr ? 'right' : 'left' }}>
                    <thead>
                      <tr className="bg-slate-50/70 dark:bg-slate-900/40 text-slate-400 font-black text-xs uppercase border-b border-slate-100 dark:border-slate-800">
                        <th className="px-6 py-4">{isAr ? 'اسم الاختبار' : 'Quiz Title'}</th>
                        <th className="px-6 py-4">{isAr ? 'الأسئلة' : 'Questions'}</th>
                        <th className="px-6 py-4">{isAr ? 'مرات لعب الطلاب' : 'Total Plays'}</th>
                        <th className="px-6 py-4">{isAr ? 'متوسط تقييم النجوم' : 'Avg Rating'}</th>
                        <th className="px-6 py-4">{isAr ? 'فئة المحتوى' : 'Category'}</th>
                        <th className="px-6 py-4">{isAr ? 'صلاحية التوزيع' : 'Routing'}</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100 dark:divide-slate-800/80 text-xs text-slate-650 dark:text-slate-300 font-medium">
                      {myCreatedQuizzes.map((q) => (
                        <tr  className="hover:bg-slate-50/50 dark:hover:bg-slate-900/30 transition-colors">
                          <td className="px-6 py-4.5 font-bold text-slate-800 dark:text-slate-200 max-w-[200px] truncate">{q.title}</td>
                          <td className="px-6 py-4.5 font-mono text-slate-500 dark:text-slate-400 font-bold">{quizQuestionCount(q)}</td>
                          <td className="px-6 py-4.5">
                            <span className="px-2 py-1 rounded-md bg-[#2AC3BB]/10 text-[#007472] dark:text-[#2AC3BB] font-black font-mono">{q.totalPlays || 0}</span>
                          </td>
                          <td className="px-6 py-4.5">
                            <div className="flex items-center text-amber-500 font-bold gap-0.5">
                              <Star className="w-3 h-3 fill-amber-500" />
                              <span className="font-mono text-xs">{q.avgRating || '5.0'}  ({q.ratingsCount || 0})</span>
                            </div>
                          </td>
                          <td className="px-6 py-4.5">
                            <span className="px-2.5 py-1 text-xs font-black rounded-lg bg-[#007472]/5 dark:bg-[#007472]/20 text-[#007472] dark:text-[#2AC3BB] border border-[#007472]/15 dark:border-[#2AC3BB]/15">
                              {q.category || (isAr ? 'عام' : 'General')}
                            </span>
                          </td>
                          <td className="px-6 py-4.5">
                            <span className="text-xs text-slate-400 capitalize font-bold">
                              {q.distributionRouting || 'public'}
                            </span>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            )}
          </div>
        )}


    </div>
  );
}
