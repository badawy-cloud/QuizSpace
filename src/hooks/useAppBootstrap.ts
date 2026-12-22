import { useCallback, useEffect, useState } from 'react';
import { getQuizzes } from '../lib/db';
import { initAppOrigin } from '../lib/origin';
import type { Quiz } from '../types';

type QuizDetectedHandler = (quizId: string) => void;

export function useQuizCatalog() {
  const [quizzes, setQuizzes] = useState<Quiz[]>([]);
  const [isLoadingQuizzes, setIsLoadingQuizzes] = useState(false);

  const fetchQuizzesList = useCallback(async () => {
    setIsLoadingQuizzes(true);
    try {
      const data = await getQuizzes();
      setQuizzes(data);
    } catch (error) {
      console.error('Error fetching quizzes:', error);
    } finally {
      setIsLoadingQuizzes(false);
    }
  }, []);

  // Drop a deleted quiz from the screen immediately; the background refetch
  // (full table + profile enrichment) can take seconds.
  const removeQuizFromCatalog = useCallback((quizId: string) => {
    setQuizzes((prev) => prev.filter((quiz) => quiz.id !== quizId));
  }, []);

  return { quizzes, isLoadingQuizzes, fetchQuizzesList, removeQuizFromCatalog };
}

export function useAppBootstrap({ onQuizDetected, fetchQuizzesList, activeTab, activeQuizId }: {
  onQuizDetected: QuizDetectedHandler;
  fetchQuizzesList: () => Promise<void>;
  activeTab: string;
  activeQuizId: string | null;
}) {
  useEffect(() => {
    initAppOrigin();

    let path = window.location.pathname;
    if (path.startsWith('/quiz-space')) path = path.slice(11);

    let quizId: string | null = null;
    const hashClean = window.location.hash.replace(/^#\/?/, '').split('?')[0];
    const hashMatch = hashClean.match(/^quiz\/([^\/?#]+)/);
    if (hashMatch?.[1]) quizId = hashMatch[1];

    if (!quizId) {
      const pathMatch = path.match(/^\/quiz\/([^\/]+)/) || path.match(/^\/apps\/([^\/]+)/);
      if (pathMatch?.[1]) quizId = pathMatch[1];
    }

    if (quizId) onQuizDetected(quizId);
  }, [onQuizDetected]);

  useEffect(() => {
    // A quiz route does not read the catalogue: the player loads its own quiz, and the catalogue
    // plus the public-profile fan-out behind it were two sequential round trips in front of the
    // first question (2.1 s and 1.4 s on a cold load) for data the player never shows. The
    // catalogue is fetched when the reader leaves the player for a screen that draws one.
    const catalogRoutes = new Set(['landing', 'explore', 'categories', 'my-quizzes', 'analytics', 'classrooms', 'bookmarks', 'achievements', 'leaderboard']);
    if (catalogRoutes.has(activeTab)) void fetchQuizzesList();
  }, [activeTab, fetchQuizzesList]);
}
