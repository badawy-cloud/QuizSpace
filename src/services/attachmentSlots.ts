/**
 * Which slot a newly chosen file takes.
 *
 * The chat holds one primary attachment and one second attachment. Choosing a file reads and saves it
 * asynchronously, so the slot has to be decided at choose time, before that save: a person who picks a second file
 * while the first is still being saved must fill the second slot, not replace the first. The caller claims the slot
 * synchronously (by putting a reservation in its ref) and then swaps the saved attachment into it.
 */
export type AttachmentSlot = 'primary' | 'extra' | 'full' | 'too_big';

export interface SlotCandidate {
  sizeBytes?: number;
}

export function claimAttachmentSlot(
  primary: SlotCandidate | null,
  extra: SlotCandidate | null,
  incomingSize: number,
  maxTotalBytes: number,
): AttachmentSlot {
  if (primary && extra) return 'full';
  if (primary) {
    if ((primary.sizeBytes ?? 0) + incomingSize > maxTotalBytes) return 'too_big';
    return 'extra';
  }
  return 'primary';
}
