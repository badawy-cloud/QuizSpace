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
}
