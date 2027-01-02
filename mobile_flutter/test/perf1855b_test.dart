// Performance rotation (slice B): whiteboard painter caches,
// discussion merge/auto-scroll decisions, classroom partitioning and
// lazy list building.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/classroom_models.dart';
import 'package:quizspace_mobile/screens/classroom_workspace_screen.dart';
import 'package:quizspace_mobile/screens/classrooms_screen.dart';
import 'package:quizspace_mobile/whiteboard/whiteboard_models.dart';
import 'package:quizspace_mobile/whiteboard/whiteboard_painter.dart';

ClassroomSummary _classroom(String id, String role) => ClassroomSummary(
      id: id,
      name: 'فصل $id',
      code: 'ABC123',
      createdBy: 'teacher',
      creatorName: 'معلم',
      myRole: role,
      memberCount: 10,
    );

ClassroomMessage _message(String id, int minute) => ClassroomMessage(
      id: id,
      senderId: 's-$id',
      senderName: 'طالب',
      encryptedText: 'x',
      createdAt: DateTime(2027, 1, 2, 12, minute),
    );

void main() {
  group('whiteboard painter caches', () {
    test('cachedSvgPath returns the identical path and parses geometry', () {
      const d = 'M 10 20 L 110 20 L 110 70 Z';
      final first = cachedSvgPath(d);
      expect(identical(first, cachedSvgPath(d)), isTrue);
      final bounds = first.getBounds();
      expect(bounds.left, 10);
      expect(bounds.top, 20);
      expect(bounds.width, 100);
      expect(bounds.height, 50);
    });

    test('partialPathOf skips metric work at the ends', () {
      final full = Path()
        ..moveTo(0, 0)
        ..lineTo(100, 0);
      expect(identical(partialPathOf(full, 1), full), isTrue);
      expect(identical(partialPathOf(full, 1.5), full), isTrue);
      expect(partialPathOf(full, 0).getBounds().isEmpty, isTrue);
      final half = partialPathOf(full, 0.5);
      final length =
          half.computeMetrics().fold<double>(0, (sum, m) => sum + m.length);
      expect(length, closeTo(50, 0.001));
    });

    test('gridPathFor is cached per canvas size and spans the board', () {
      final grid = gridPathFor(1280, 720);
      expect(identical(grid, gridPathFor(1280, 720)), isTrue);
      expect(identical(grid, gridPathFor(800, 600)), isFalse);
      final bounds = grid.getBounds();
      expect(bounds.width, 1280);
      expect(bounds.height, 720);
    });

    test('shouldRepaint notices duration and carried-content changes', () {
      final stepA = LessonStep(id: 'a', narration: 'أ', nodes: const []);
      final stepB = LessonStep(id: 'b', narration: 'ب', nodes: const []);
      final lesson = WhiteboardLesson(
        id: 'l',
        title: 'درس',
        lang: 'ar',
        canvasW: 1280,
        canvasH: 720,
        steps: [stepA, stepB],
      );
      WhiteboardPainter painter({
        List<LessonStep> carried = const [],
        double durationMs = 3000,
        double t = 100,
      }) =>
          WhiteboardPainter(
            lesson: lesson,
            step: stepB,
            carried: carried,
            tInStepMs: t,
            durationMs: durationMs,
            stickerPictures: const {},
            stickerVersion: 0,
          );

      final base = painter(carried: [stepA]);
      // Identical inputs: no repaint.
      expect(painter(carried: [stepA]).shouldRepaint(base), isFalse);
      // Teacher clip landed: same t, longer step => progress changed.
      expect(painter(carried: [stepA], durationMs: 5000).shouldRepaint(base),
          isTrue);
      // Same carried count, different carried step.
      expect(painter(carried: [stepB]).shouldRepaint(base), isTrue);
      // Time advanced.
      expect(painter(carried: [stepA], t: 150).shouldRepaint(base), isTrue);
    });
  });

  group('classrooms partitioning', () {
    test('splits created/joined in one pass, preserving order', () {
      final input = [
        _classroom('1', 'student'),
        _classroom('2', 'creator'),
        _classroom('3', 'co-moderator'),
        _classroom('4', 'creator'),
      ];
      final (created, joined) = partitionClassrooms(input);
      expect(created.map((c) => c.id), ['2', '4']);
      expect(joined.map((c) => c.id), ['1', '3']);
      final (noneCreated, noneJoined) = partitionClassrooms(const []);
      expect(noneCreated, isEmpty);
      expect(noneJoined, isEmpty);
    });
  });

  group('discussion merge', () {
    test('returns the identical list when a poll brings nothing new', () {
      final existing = [_message('a', 1), _message('b', 2)];
      expect(
          identical(
              mergeClassroomMessages(existing, [_message('b', 2)]), existing),
          isTrue);
      expect(identical(mergeClassroomMessages(existing, const []), existing),
          isTrue);
    });

    test('dedupes and sorts fresh messages into place', () {
      final existing = [_message('b', 2), _message('d', 4)];
      final merged = mergeClassroomMessages(
          existing, [_message('c', 3), _message('b', 2), _message('a', 1)]);
      expect(merged.map((m) => m.id), ['a', 'b', 'c', 'd']);
      expect(identical(merged, existing), isFalse);
    });

    test('auto-scroll only on first load or near the bottom', () {
      expect(
          shouldAutoScrollDiscussion(
              first: true, hasClients: false, pixels: 0, maxScrollExtent: 0),
          isTrue);
      expect(
          shouldAutoScrollDiscussion(
              first: false,
              hasClients: true,
              pixels: 950,
              maxScrollExtent: 1000),
          isTrue);
      // Reading history far above the end: do not yank down.
      expect(
          shouldAutoScrollDiscussion(
              first: false,
              hasClients: true,
              pixels: 100,
              maxScrollExtent: 1000),
          isFalse);
      expect(
          shouldAutoScrollDiscussion(
              first: false,
              hasClients: false,
              pixels: 0,
              maxScrollExtent: 1000),
          isFalse);
    });
  });

  testWidgets('classrooms list builds only the visible cards', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final many = [
      for (var i = 0; i < 60; i++) _classroom('c$i', 'creator'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClassroomsView(
            classrooms: many,
            loading: false,
            error: null,
            onRefresh: () async {},
            onOpen: (_) {},
            onCreate: () {},
            onJoin: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    final built = find.byType(ClassroomCard).evaluate().length;
    expect(built, greaterThan(0));
    // Lazy sliver builder: far fewer than all 60 cards exist.
    expect(built, lessThan(30));
    expect(find.text('فصول أنشأتها'), findsOneWidget);
  });
}
