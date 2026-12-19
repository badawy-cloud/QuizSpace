import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  getCommunityPosts, createCommunityPost, likeCommunityPost, deleteCommunityPost,
  getDirectMessages, sendDirectMessage, markMessagesAsRead,
  getNotifications, sendPushEvent
} from '../lib/db';

export function useCommunity(userId?: string) {
  const queryClient = useQueryClient();

  // 1. Fetch community posts
  const { data: posts = [], refetch: refetchPosts } = useQuery<any[]>({
    queryKey: ['communityPosts'],
    queryFn: () => getCommunityPosts(),
    // No timer. Live conversation does not need a five second poll to feel live, and a poll
    // that runs while the tab is open is data the person never asked to spend.
    staleTime: 60_000,
    refetchOnWindowFocus: true,
    refetchInterval: false,
  });

  // 2. Fetch direct messages
  const { data: messages = [], refetch: refetchMessages } = useQuery<any[]>({
    queryKey: ['directMessages', userId],
    queryFn: () => getDirectMessages(userId || ''),
    enabled: !!userId,
    staleTime: 30_000,
    refetchOnWindowFocus: true,
    refetchInterval: false,
  });

  // 3. Fetch general notifications
  const { data: systemNotifications = [], refetch: refetchNotifications } = useQuery<any[]>({
    queryKey: ['notifications'],
    queryFn: () => getNotifications(),
    staleTime: 30_000,
    refetchOnWindowFocus: true,
    refetchInterval: false,
  });

  // Mutations for Community Posts
  const createPostMutation = useMutation({
    mutationFn: async (data: { text: string; authorId: string; authorName: string; authorBadgeSymbol?: string; authorBadgeColor?: string }) => {
      const post = await createCommunityPost(data.text, data.authorId, data.authorName, data.authorBadgeSymbol, data.authorBadgeColor);
      void sendPushEvent({ title: ' منشور جديد في المجتمع', body: `${data.authorName}: ${data.text.slice(0, 160)}`, url: 'https://www.quiz-space.live/#/community', category: 'community', postId: post.id });
      return post;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['communityPosts'] });
    }
  });

  const likePostMutation = useMutation({
    mutationFn: (data: { postId: string; userId: string }) => likeCommunityPost(data.postId, data.userId),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['communityPosts'] });
    }
  });

  const deletePostMutation = useMutation({
    mutationFn: deleteCommunityPost,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['communityPosts'] });
    }
  });

  // Mutations for Direct Messages
  const sendMessageMutation = useMutation({
    mutationFn: (data: { senderId: string; senderName: string; receiverId: string; receiverName: string; text: string }) =>
      sendDirectMessage(data.senderId, data.senderName, data.receiverId, data.receiverName, data.text),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['directMessages', userId] });
    }
  });

  const readMessagesMutation = useMutation({
    mutationFn: (data: { contactId: string }) => markMessagesAsRead(userId || '', data.contactId),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['directMessages', userId] });
    }
  });

  return {
    posts,
    refetchPosts,
    createPost: createPostMutation.mutateAsync,
    isCreatingPost: createPostMutation.isPending,
    likePost: likePostMutation.mutateAsync,
    deletePost: deletePostMutation.mutateAsync,

    messages,
    refetchMessages,
    sendMessage: sendMessageMutation.mutateAsync,
    isSendingMessage: sendMessageMutation.isPending,
    markMessagesAsRead: readMessagesMutation.mutateAsync,

    systemNotifications,
    refetchNotifications
  };
}
