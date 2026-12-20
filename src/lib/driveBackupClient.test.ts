import { describe, expect, it } from 'vitest';
import { DRIVE_API_DISABLED, DRIVE_SCOPE_MISSING, classifyDriveFailure } from './driveBackupClient';

// A member only ever sees the sentence this function picks, so the two Google
// failures that are fixed outside the app have to be told apart from every
// other Drive error. Both arrive as the same 403.

describe('classifyDriveFailure', () => {
  it('names a Drive API that is turned off in the Google project', () => {
    const code = classifyDriveFailure(403, {
      error: {
        code: 403,
        message:
          'Google Drive API has not been used in project 477977939453 before or it is disabled. Enable it by visiting https://console.developers.google.com/apis/api/drive.googleapis.com/overview?project=477977939453 then retry.',
        errors: [{ reason: 'accessNotConfigured', domain: 'global' }],
        status: 'PERMISSION_DENIED',
      },
    } as never);
    expect(code).toBe(DRIVE_API_DISABLED);
  });

  it('names a token that was never granted Drive access', () => {
    const code = classifyDriveFailure(403, {
      error: {
        code: 403,
        message: 'Request had insufficient authentication scopes.',
        errors: [{ reason: 'insufficientPermissions', domain: 'global' }],
        status: 'PERMISSION_DENIED',
      },
    } as never);
    expect(code).toBe(DRIVE_SCOPE_MISSING);
  });

  it('keeps Google’s own message for anything else', () => {
    expect(
      classifyDriveFailure(404, { error: { code: 404, message: 'File not found: abc.' } } as never),
    ).toBe('File not found: abc.');
  });

  it('falls back to the status when Google sends no message', () => {
    expect(classifyDriveFailure(500, null)).toBe('drive_request_failed_500');
  });
});
