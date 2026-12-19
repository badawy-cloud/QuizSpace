import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getUserProfileStats, saveUserProfile } from '../lib/db';
import { UserStats } from '../types';

export function useUserProfile(userId: string) {
  const queryClient = useQueryClient();

  const { data: profileStats, isLoading, error, refetch } = useQuery<UserStats>({
    queryKey: ['userProfile', userId],
    queryFn: () => getUserProfileStats(userId),
    enabled: !!userId,
    // A profile is not a live feed. The read is shared and cached for a short window by
    // getUserProfileStats itself, so a focus refetch costs nothing while that window holds.
    // What it must never do is re-run on a timer: a ten second poll of a chain this heavy is
    // exactly what a page "refreshing by itself" looks like, and on a phone it is data spent
    // for nothing. Refreshing a profile is an explicit act: refetch(), or a pull to refresh.
    staleTime: 60_000,
    refetchOnWindowFocus: true,
    refetchInterval: false,
  });

  const saveProfileMutation = useMutation({
    mutationFn: (data: {
      name: string;
      photoURL?: string;
      email?: string;
      bio?: string;
      location?: string;
      badgeSymbol?: string;
      badgeColor?: string;
      customId?: string;
      isStartupSync?: boolean;
    }) => saveUserProfile(
      userId,
      data.name,
      data.photoURL,
      data.email,
      data.bio,
      data.location,
      data.badgeSymbol,
      data.badgeColor,
      data.customId
    ),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['userProfile', userId] });
    },
  });

  return {
    profileStats,
    isLoadingProfile: isLoading,
    profileError: error,
    refetchProfile: refetch,
    saveUserProfile: saveProfileMutation.mutateAsync,
    isSavingProfile: saveProfileMutation.isPending,
  };
}
