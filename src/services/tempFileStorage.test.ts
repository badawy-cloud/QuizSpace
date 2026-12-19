import { describe, it, expect } from 'vitest';
import {
  saveTempAttachment,
  getLatestTempAttachmentForConversation,
  assignTempAttachmentToConversation,
  formatBytes,
} from './tempFileStorage';

describe('tempFileStorage service', () => {
  it('formats byte units correctly', () => {
    expect(formatBytes(0)).toBe('0 B');
    expect(formatBytes(1024)).toBe('1.0 KB');
    expect(formatBytes(1024 * 1024)).toBe('1.0 MB');
  });

  it('returns false when the stored file cannot be claimed for a conversation', async () => {
    // A file picked in a new chat is saved with no conversation; the send path claims it once the chat exists.
    await expect(assignTempAttachmentToConversation('tmp_missing', 'conv-test-123')).resolves.toBe(false);
    await expect(assignTempAttachmentToConversation('', 'conv-test-123')).resolves.toBe(false);
    await expect(assignTempAttachmentToConversation('tmp_missing', '')).resolves.toBe(false);
  });

  it('handles getLatestTempAttachmentForConversation without throwing in node test environment', async () => {
    // In node/vitest environment window.indexedDB might be absent, so it should resolve null gracefully
    const result = await getLatestTempAttachmentForConversation('conv-test-123');
    expect(result).toBeNull();
  });
});
