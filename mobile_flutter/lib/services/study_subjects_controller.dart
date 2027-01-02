// State + writes for «مذاكرتي» subjects, shared by the hub section and
// the subject detail screen so both always read the same tree.
//
// Completion ticks are optimistic and offline-safe: a tick made with
// no connection is persisted per account and retried when the hub
// opens or connectivity returns. On conflict the server wins — a
// queued tick whose material the server changed after it was queued
// (completed_at newer than the queue time, different value), deleted,
// or refused is dropped and the server's state stands.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/quizspace_repository.dart';
import '../models/study_subjects_models.dart';
import 'connectivity_service.dart';
import 'cosmo_attachments.dart';
import 'mobile_ai_service.dart';
import 'study_subjects_store.dart';

/// What a write wants the screen to say: nothing, or an Arabic line
/// and whether it is a plan-cap refusal that earns the upgrade door.
typedef StudyWriteResult = ({String? error, bool upgrade});

const StudyWriteResult studyWriteOk = (error: null, upgrade: false);

class StudySubjectsController extends ChangeNotifier {
  StudySubjectsController({
    required this.repository,
    required String uid,
    required this.month,
    StudySubjectsStore? store,
    ConnectivityService? connectivity,
  })  : _uid = uid.trim(),
        _store = store ?? StudySubjectsStore(),
        _connectivity = connectivity ?? ConnectivityService.instance;

  final QuizSpaceRepository repository;

  /// The month being shown, `YYYY-MM` (Cairo, from the hub's today).
  final String month;
  final StudySubjectsStore _store;
  final ConnectivityService _connectivity;

  String _uid;
  String get uid => _uid;

  StudyHubData? _data;
  StudyHubData? get data => _data;

  bool _loading = true;
  bool get loading => _loading;

  /// True while what is on screen is the cached copy, not a live answer.
  bool _fromCache = false;
  bool get fromCache => _fromCache;
  DateTime? _cachedAt;
  DateTime? get cachedAt => _cachedAt;

  String? _loadError;
  String? get loadError => _loadError;

  /// Busy keys with the write that owns each. Ownership matters on
  /// an account switch: the old account's write finishing must not
  /// lift the new account's guard on the same key, and its stale
  /// guard must not silently swallow the new account's first write.
  final Map<String, Object> _busyOwners = {};
  bool isBusy(String key) => _busyOwners.containsKey(key);
  bool get anyBusy => _busyOwners.isNotEmpty;

  Map<String, PendingCompletion> _pending = {};
  int get pendingCount => _pending.length;
  bool isPending(String materialId) => _pending.containsKey(materialId);

  bool _started = false;
  bool _disposed = false;
  int _loadGeneration = 0;

  /// First open: cached copy first (offline viewing), then live, with
  /// the pending queue reconciled against whatever the server says.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _connectivity.online.addListener(_onConnectivity);
    await _load();
  }

  /// The account settled after first frame (Firebase was not ready):
  /// drop everything of the previous identity and load as this one.
  Future<void> setUid(String uid) async {
    final next = uid.trim();
    if (next == _uid) return;
    // An empty uid after a real one is a sign-out, not "keep
    // showing the previous account": drop its tree, queue and
    // write guards, and load nothing until an account settles
    // (the repository would answer as whoever holds the session,
    // which is not provably the identity this controller shows).
    _uid = next;
    _loadGeneration++;
    _data = null;
    _pending = {};
    _busyOwners.clear();
    _fromCache = false;
    _cachedAt = null;
    _loadError = null;
    _loading = next.isNotEmpty;
    _notify();
    if (_started && next.isNotEmpty) await _load();
  }

  void _onConnectivity() {
    if (_connectivity.isOnline && _pending.isNotEmpty) {
      unawaited(_load());
    }
  }

  Future<void> refresh() => _load();

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final uid = _uid;
    if (_data == null) {
      _pending = await _store.loadPending(uid);
      final cached = await _store.loadCache(uid, month: month);
      if (_disposed || generation != _loadGeneration || uid != _uid) return;
      if (cached != null) {
        _data = _withPendingOverlay(StudyHubData.fromPayload(cached.payload));
        _fromCache = true;
        _cachedAt = cached.savedAt;
        _loading = false;
        _notify();
      }
    }
    try {
      final result = await repository.loadStudyHub(month: month);
      if (_disposed || generation != _loadGeneration || uid != _uid) return;
      var data = result.data;
      var payloadToCache = result.payload;
      // Reconcile the queue against the server's truth before sending
      // anything: already-matching ticks are done, ticks the server
      // moved past are dropped (server wins), the rest are sent.
      // Work from a snapshot and merge back at the end: a tick made
      // (or re-made) while this load is in flight is not in the
      // snapshot, or no longer matches it, and must survive — the
      // old replace-the-whole-queue ending erased it.
      final snapshot = Map<String, PendingCompletion>.of(_pending);
      final toSend = <String, PendingCompletion>{};
      final dropped = <String>{};
      var queueChanged = false;
      for (final entry in snapshot.entries) {
        final material = data.materialById(entry.key);
        if (material == null) {
          queueChanged = true; // deleted on the server; nothing to tick
          dropped.add(entry.key);
        } else if (material.completed == entry.value.completed) {
          queueChanged = true; // it landed (or was set elsewhere)
          dropped.add(entry.key);
        } else if (material.completedAt != null &&
            material.completedAt!.isAfter(entry.value.queuedAt)) {
          queueChanged = true; // server changed it after we queued
          dropped.add(entry.key);
        } else {
          toSend[entry.key] = entry.value;
        }
      }
      if (toSend.isNotEmpty) {
        final sent = <String>[];
        for (final entry in toSend.entries) {
          // A newer load (or an account switch) owns the queue now;
          // sending from this stale snapshot could undo its ticks.
          if (_disposed || generation != _loadGeneration || uid != _uid) {
            return;
          }
          // Re-toggled while we were sending earlier entries: the
          // newer tick sends itself, this stale value must not go.
          final current = _pending[entry.key];
          if (current == null ||
              current.completed != entry.value.completed ||
              current.queuedAt != entry.value.queuedAt) {
            continue;
          }
          try {
            await repository.setStudyMaterialCompleted(
              materialId: entry.key,
              completed: entry.value.completed,
            );
            sent.add(entry.key);
          } on OfflineNetworkException {
            break; // still offline; the rest stay queued
          } catch (_) {
            // The server refused this tick (deleted, over plan…):
            // drop it, the server's state stands.
            sent.add(entry.key);
          }
        }
        if (_disposed || uid != _uid) return;
        // Only the exact ticks we sent leave the queue; one re-made
        // during the send stays for its own send to settle.
        for (final id in sent) {
          final current = _pending[id];
          final was = snapshot[id];
          if (current != null &&
              was != null &&
              current.completed == was.completed &&
              current.queuedAt == was.queuedAt) {
            _pending.remove(id);
          }
        }
        queueChanged = true;
        if (sent.isNotEmpty && _pending.length < toSend.length) {
          // Read the server's final word after our writes.
          try {
            final again = await repository.loadStudyHub(month: month);
            if (!_disposed && generation == _loadGeneration && uid == _uid) {
              data = again.data;
              payloadToCache = again.payload;
            }
          } catch (_) {
            // Keep the pre-write copy with the overlay below.
          }
        }
      }
      if (queueChanged) {
        // Merge, never replace: drop only reconciled-away entries
        // that are still exactly as snapshotted. Ticks added or
        // re-made during this load, and unsent ones, all stay.
        for (final id in dropped) {
          final current = _pending[id];
          final was = snapshot[id];
          if (current != null &&
              was != null &&
              current.completed == was.completed &&
              current.queuedAt == was.queuedAt) {
            _pending.remove(id);
          }
        }
        unawaited(_store.savePending(uid, _pending));
      }
      if (_disposed || generation != _loadGeneration || uid != _uid) return;
      _data = _withPendingOverlay(data);
      _fromCache = false;
      _cachedAt = null;
      _loadError = null;
      _loading = false;
      unawaited(_store.saveCache(uid, payloadToCache, month: month));
      _notify();
    } catch (error) {
      if (_disposed || generation != _loadGeneration || uid != _uid) return;
      _loading = false;
      if (_data == null) {
        _loadError = _messageFor(error,
            fallback: 'تعذر تحميل موادك دلوقتي. اتأكد من الاتصال وجرّب تاني.');
      }
      // With a cached copy on screen the section labels it as such;
      // no error banner over data the member can still use.
      _notify();
    }
  }

  StudyHubData _withPendingOverlay(StudyHubData data) {
    var result = data;
    for (final entry in _pending.entries) {
      final material = result.materialById(entry.key);
      if (material != null && material.completed != entry.value.completed) {
        result = result.withMaterial(material.copyWith(
          completed: entry.value.completed,
          clearCompletedAt: !entry.value.completed,
        ));
      }
    }
    return result;
  }

  /// The مكتمل/غير مكتمل tick: optimistic at once, persisted, then
  /// sent. Offline keeps it queued; a server refusal reverts it.
  Future<StudyWriteResult> toggleCompleted(StudyMaterial material) async {
    final data = _data;
    if (data == null) return studyWriteOk;
    final uid = _uid;
    // Tick from the tree as it stands, not the row object the tap
    // captured: a fast double-tap hands over the same stale row
    // twice, and ticking from it sent the same value twice instead
    // of toggling back.
    final current = data.materialById(material.id) ?? material;
    final next = !current.completed;
    final queuedAt = DateTime.now();
    _pending = {
      ..._pending,
      material.id: PendingCompletion(completed: next, queuedAt: queuedAt),
    };
    _data = data.withMaterial(current.copyWith(
      completed: next,
      completedAt: next ? DateTime.now() : null,
      clearCompletedAt: !next,
    ));
    _notify();
    await _store.savePending(uid, _pending);
    try {
      await repository.setStudyMaterialCompleted(
        materialId: material.id,
        completed: next,
      );
      // Only clear the queue entry if a newer tick has not replaced
      // it — same value re-toggled later is a different tick, and
      // clearing it here would lose it if its own send then fails.
      // An account switch meanwhile owns _pending now; this tick's
      // stored copy stays under its own account to reconcile there.
      if (uid == _uid &&
          _pending[material.id]?.completed == next &&
          _pending[material.id]?.queuedAt == queuedAt) {
        _pending = {..._pending}..remove(material.id);
        unawaited(_store.savePending(uid, _pending));
        _notify();
      }
      return studyWriteOk;
    } on OfflineNetworkException {
      // Queued: it sends itself when the connection returns.
      return (
        error:
            'مفيش اتصال دلوقتي — العلامة محفوظة على جهازك وهتتبعت أول ما النت يرجع.',
        upgrade: false,
      );
    } catch (error) {
      if (uid != _uid) return studyWriteOk;
      if (_pending[material.id]?.completed == next &&
          _pending[material.id]?.queuedAt == queuedAt) {
        _pending = {..._pending}..remove(material.id);
        unawaited(_store.savePending(uid, _pending));
        // Server wins: put the tick back the way the server had it
        // when this tick was made.
        final shown = _data?.materialById(material.id);
        if (shown != null && _data != null) {
          _data = _data!.withMaterial(shown.copyWith(
            completed: current.completed,
            completedAt: current.completedAt,
            clearCompletedAt: current.completedAt == null,
          ));
        }
        _notify();
      }
      return _resultFor(error);
    }
  }

  Future<StudyWriteResult> _write(
    String busyKey,
    Future<void> Function() action,
  ) async {
    if (_busyOwners.containsKey(busyKey)) return studyWriteOk;
    final owner = Object();
    final uid = _uid;
    _busyOwners[busyKey] = owner;
    _notify();
    try {
      await action();
    } catch (error) {
      if (identical(_busyOwners[busyKey], owner)) {
        _busyOwners.remove(busyKey);
      }
      _notify();
      // A failure from the previous account is not this account's
      // banner to show.
      return uid == _uid ? _resultFor(error) : studyWriteOk;
    }
    if (identical(_busyOwners[busyKey], owner)) {
      _busyOwners.remove(busyKey);
    }
    // The account switched mid-write: setUid already loads the new
    // account's tree; re-reading here would only churn generations.
    if (uid != _uid || _disposed) return studyWriteOk;
    // The server is the truth for caps, ordering and progress counts:
    // re-read after every write instead of patching locally.
    await _load();
    return studyWriteOk;
  }

  Future<StudyWriteResult> upsertSubject({
    StudySubject? existing,
    required String name,
    String? examDate,
    required String colorKey,
    required String iconKey,
    bool? archived,
  }) =>
      _write(
          'subject-save',
          () => repository.upsertStudySubject(
                subjectId: existing?.id,
                name: name,
                targetMonth: existing?.targetMonth ?? month,
                examDate: examDate,
                colorKey: colorKey,
                iconKey: iconKey,
                sortOrder: existing?.sortOrder ?? 0,
                archived: archived ?? existing?.archived ?? false,
              ));

  Future<StudyWriteResult> setSubjectArchived(
          StudySubject subject, bool archived) =>
      upsertSubject(
        existing: subject,
        name: subject.name,
        examDate: subject.examDate,
        colorKey: subject.colorKey,
        iconKey: subject.iconKey,
        archived: archived,
      );

  Future<StudyWriteResult> deleteSubject(StudySubject subject) => _write(
      'subject-delete-${subject.id}',
      () => repository.deleteStudySubject(subject.id));

  Future<StudyWriteResult> addMaterial({
    required StudySubject subject,
    required StudyMaterialType type,
    required String kind,
    required String title,
    String? sourceRef,
    String? note,
  }) =>
      _write(
          'material-add',
          () => repository.addStudyMaterial(
                subjectId: subject.id,
                materialType: type,
                kind: kind,
                title: title,
                sourceRef: sourceRef,
                note: note,
              ));

  Future<StudyWriteResult> updateMaterial({
    required StudyMaterial material,
    required StudyMaterialType type,
    required String kind,
    required String title,
    String? sourceRef,
    String? note,
  }) =>
      _write(
          'material-update-${material.id}',
          () => repository.updateStudyMaterial(
                materialId: material.id,
                materialType: type,
                kind: kind,
                title: title,
                sourceRef: sourceRef,
                note: note,
              ));

  /// Save a kind=file material with a real upload: reserve → chunked
  /// PUT (progress to the form) → finalize, then re-read the hub.
  /// [existing] replaces that material's file in place; a failure
  /// after reserve cancels the reservation best-effort so nothing
  /// half-saved lingers.
  Future<StudyWriteResult> uploadMaterialFile({
    required StudySubject subject,
    StudyMaterial? existing,
    required StudyMaterialType type,
    required String title,
    String? note,
    required CosmoAttachment picked,
    required List<int> bytes,
    void Function(double fraction)? onProgress,
  }) async {
    final busyKey = 'material-file-${existing?.id ?? subject.id}';
    if (_busyOwners.containsKey(busyKey)) return studyWriteOk;
    try {
      CosmoAttachments.validateStudyFile(picked.name, bytes.length);
    } on CosmoAttachmentException catch (error) {
      return (error: error.message, upgrade: false);
    }
    final owner = Object();
    final uid = _uid;
    _busyOwners[busyKey] = owner;
    _notify();
    String? reservedId;
    try {
      final reservation = await repository.reserveStudyFile(
        subjectId: subject.id,
        materialType: type,
        title: title,
        note: note,
        fileName: picked.name,
        mimeType: picked.mimeType,
        sizeBytes: bytes.length,
        materialId: existing?.id,
      );
      reservedId = reservation.materialId;
      await repository.uploadStudyFileBytes(
        uploadUrl: reservation.uploadUrl,
        bytes: bytes,
        mimeType: picked.mimeType,
        onProgress: onProgress ?? (_) {},
      );
      await repository.finalizeStudyFile(reservation.materialId);
    } catch (error) {
      if (reservedId != null) {
        try {
          await repository.cancelStudyFile(reservedId);
        } catch (_) {
          // Best-effort: the original failure is the one to report.
        }
      }
      if (identical(_busyOwners[busyKey], owner)) {
        _busyOwners.remove(busyKey);
      }
      _notify();
      return uid == _uid ? _resultFor(error) : studyWriteOk;
    }
    if (identical(_busyOwners[busyKey], owner)) {
      _busyOwners.remove(busyKey);
    }
    if (uid != _uid || _disposed) return studyWriteOk;
    await _load();
    return studyWriteOk;
  }

  /// Signed URL for «افتح/نزّل». Throws MobileSessionException with
  /// Arabic copy (expired/missing included) for the screen to show.
  Future<StudyFileDownloadInfo> studyFileDownloadUrl(StudyMaterial material) =>
      repository.studyFileDownloadUrl(material.id);

  /// Saved bytes for «اشرحلي»/«اعملّي اختبار». Same error contract.
  Future<({StudyFileDownloadInfo info, List<int> bytes})>
  downloadMaterialFileBytes(StudyMaterial material) =>
      repository.downloadStudyFileBytes(material.id);


  Future<StudyWriteResult> deleteMaterial(StudyMaterial material) => _write(
      'material-delete-${material.id}',
      () => repository.deleteStudyMaterial(material.id));

  Future<StudyWriteResult> addExplanation({
    required StudySubject subject,
    required StudyMaterial material,
    required String title,
    required String bodyMd,
  }) =>
      _write(
          'explanation-add-${material.id}',
          () => repository.addStudyExplanation(
                subjectId: subject.id,
                materialId: material.id,
                title: title,
                bodyMd: bodyMd,
              ));

  /// «اشرحلي بكوزمو»: ask the server to produce the explanation for
  /// this material (pending row), then re-read the hub so the pending
  /// card shows at once. The شرح itself arrives later in the payload.
  Future<StudyWriteResult> requestExplanation(
    StudyMaterial material, {
    required CosmoAnswerer answerer,
  }) =>
      _write('explanation-request-${material.id}',
          () => answerer.explainStudyMaterial(material.id));

  /// «حاول تاني» on a failed explanation: same row back to pending.
  Future<StudyWriteResult> retryExplanation(
    StudyExplanation explanation, {
    required CosmoAnswerer answerer,
  }) =>
      _write('explanation-retry-${explanation.id}',
          () => answerer.retryStudyExplanation(explanation.id));

  Future<StudyWriteResult> deleteExplanation(StudyExplanation explanation) =>
      _write('explanation-delete-${explanation.id}',
          () => repository.deleteStudyExplanation(explanation.id));

  Future<StudyWriteResult> linkQuiz({
    required StudyMaterial material,
    required String quizId,
  }) =>
      _write(
          'quiz-link-${material.id}',
          () => repository.linkStudyMaterialQuiz(
              materialId: material.id, quizId: quizId));

  Future<StudyWriteResult> unlinkQuiz({
    required StudyMaterial material,
    required String quizId,
  }) =>
      _write(
          'quiz-unlink-${material.id}-$quizId',
          () => repository.unlinkStudyMaterialQuiz(
              materialId: material.id, quizId: quizId));

  Future<StudyWriteResult> setMonthFocus(String focus) => _write(
      'month-focus',
      () => repository.setStudyMonthFocus(
            month: month,
            focus: focus,
            goalQuizzes: _data?.goalQuizzes,
          ));

  StudyWriteResult _resultFor(Object error) {
    if (error is OfflineNetworkException) {
      return (
        error:
            'مفيش اتصال دلوقتي، فما اتحفظش حاجة. جرّب تاني أول ما النت يرجع.',
        upgrade: false,
      );
    }
    final code = error is MobileSessionException ? error.code : null;
    if (code != null) {
      return (
        error: studyHubErrorMessage(code, _data?.limits),
        upgrade: isStudyLimitCode(code),
      );
    }
    return (error: _messageFor(error), upgrade: false);
  }

  String _messageFor(Object error, {String? fallback}) {
    if (error is MobileSessionException) {
      final code = error.code;
      if (code != null) return studyHubErrorMessage(code, _data?.limits);
      if (error.message.trim().isNotEmpty) return error.message;
    }
    return fallback ?? 'حصلت مشكلة وما اتحفظش حاجة. جرّب تاني.';
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _connectivity.online.removeListener(_onConnectivity);
    super.dispose();
  }
}
