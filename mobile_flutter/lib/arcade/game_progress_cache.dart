// Device copies of game progress belong to the account, not the phone:
// a second member signing in on this device must not inherit the first
// member's cleared levels or best score (and the unlocked ladder that
// comes with them). Signed out, the bare key is the guest copy — it is
// never read once an account is present, so guest progress cannot leak
// into a member's ladder either. The server ledger stays the record;
// these keys are only the offline shortcut.

/// The SharedPreferences key for [base] scoped to [uid].
String gameProgressCacheKey(String base, String? uid) {
  final account = uid?.trim() ?? '';
  return account.isEmpty ? base : '$base:$account';
}
