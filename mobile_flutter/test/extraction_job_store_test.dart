// Where the job id lives between openings of the app. Kept per account, so one
// member never resumes another's file, and a broken value is treated as nothing
// rather than as an error on the screen.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('a saved job is read back with the file it was reading', () async {
    const store = ExtractionJobStore();
    await store.save(memberId: 'member-a', jobId: 'job-9', fileName: 'ورقة.pdf');
    final stored = await store.read('member-a');
    expect(stored, isNotNull);
    expect(stored!.id, 'job-9');
    expect(stored.fileName, 'ورقة.pdf');
    expect(stored.isUsable, isTrue);
  });

  test('one member never sees another member\'s job', () async {
    const store = ExtractionJobStore();
    await store.save(memberId: 'member-a', jobId: 'job-a');
    expect(await store.read('member-b'), isNull);
    expect((await store.read('member-a'))!.id, 'job-a');
  });

  test('clearing removes it', () async {
    const store = ExtractionJobStore();
    await store.save(memberId: 'member-a', jobId: 'job-a');
    await store.clear('member-a');
    expect(await store.read('member-a'), isNull);
  });

  test('a broken value reads as no job, not as an error', () async {
    SharedPreferences.setMockInitialValues({
      '${ExtractionJobStore.keyPrefix}member-a': 'not json at all',
    });
    expect(await const ExtractionJobStore().read('member-a'), isNull);
  });

  test('an empty job id is never written', () async {
    const store = ExtractionJobStore();
    await store.save(memberId: 'member-a', jobId: '   ');
    expect(await store.read('member-a'), isNull);
  });

  test('a legacy job without a timestamp expires and is deleted', () async {
    SharedPreferences.setMockInitialValues({
      '${ExtractionJobStore.keyPrefix}member-a':
          '{"id":"job-old","name":"ورقة.pdf","mode":"literal"}',
    });
    expect(await const ExtractionJobStore().read('member-a'), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('${ExtractionJobStore.keyPrefix}member-a'), isNull,
        reason: 'the expired entry must not be re-read on every opening');
  });

  test('an expired job is deleted, not just ignored', () async {
    final old = DateTime.now()
        .subtract(const Duration(hours: 5))
        .millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      '${ExtractionJobStore.keyPrefix}member-a':
          '{"id":"job-old","saved_at_ms":$old}',
    });
    expect(await const ExtractionJobStore().read('member-a'), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('${ExtractionJobStore.keyPrefix}member-a'), isNull);
  });

  test('clearing an old job cannot delete the newer job in the slot',
      () async {
    const store = ExtractionJobStore();
    await store.save(memberId: 'member-a', jobId: 'job-new');
    await store.clear('member-a', jobId: 'job-old');
    expect((await store.read('member-a'))!.id, 'job-new',
        reason: 'a late clear for a finished job deleted its successor');
    await store.clear('member-a', jobId: 'job-new');
    expect(await store.read('member-a'), isNull);
  });

  test('a retry of the same file reuses its idempotency key', () async {
    const store = ExtractionJobStore();
    final first = await store.claimIdempotencyKey(
        memberId: 'member-a', fingerprint: 'file-1', candidate: 'ext-first');
    final retry = await store.claimIdempotencyKey(
        memberId: 'member-a', fingerprint: 'file-1', candidate: 'ext-second');
    expect(first, 'ext-first');
    expect(retry, 'ext-first',
        reason: 'a fresh key on retry mints a duplicate job and quota burn');
    final other = await store.claimIdempotencyKey(
        memberId: 'member-a', fingerprint: 'file-2', candidate: 'ext-other');
    expect(other, 'ext-other');
    final otherMember = await store.claimIdempotencyKey(
        memberId: 'member-b', fingerprint: 'file-2', candidate: 'ext-b');
    expect(otherMember, 'ext-b');
  });

  test('the stored job carries its idempotency key back', () async {
    const store = ExtractionJobStore();
    await store.save(
        memberId: 'member-a', jobId: 'job-1', idempotencyKey: 'ext-1');
    expect((await store.read('member-a'))!.idempotencyKey, 'ext-1');
  });
}
