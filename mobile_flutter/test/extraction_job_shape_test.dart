// The extraction job as the worker sends it today, read by the app's own parser.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';

Map<String, dynamic> _job(List<Map<String, dynamic>> questions) => {
      'id': 'job-1',
      'status': 'complete',
      'progressPercentage': 100,
      'progressMessage': 'اكتمل الاستخراج: ${questions.length} سؤالاً جاهزاً للمراجعة.',
      'sourceFileName': 'uat-english-bank.pdf',
      'extractedQuestions': questions.length,
      'completedQuestions': questions.length,
      'reviewRequiredQuestions':
          questions.where((q) => (q['correctIndex'] as num) < 0).length,
      'quiz': {
        'title': 'Veterinary Economics',
        'description': 'بنك محلول',
        'questions': questions,
      },
      'errorMessage': null,
    };

void main() {
  test('reads the worker payload with types, keys and essays', () {
    final job = ExtractionJob.fromMap(_job([
      {
        'number': 1,
        'text': 'Demand is best defined as',
        'type': 'mcq',
        'options': ['a', 'b', 'c', 'd'],
        'correctIndex': 2,
        'correctAnswer': 'c',
        'explanation': '',
      },
      {
        'number': 2,
        'text': 'True or false: supply slopes upward',
        'type': 'tf',
        'options': ['True', 'False'],
        'correctIndex': 0,
        'correctAnswer': 'True',
        'explanation': '',
      },
      {
        'number': 3,
        'text': 'Explain elasticity in two lines',
        'type': 'essay',
        'options': <String>[],
        'correctIndex': -1,
        'correctAnswer': '',
        'explanation': '',
      },
    ]));

    expect(job.isComplete, isTrue);
    expect(job.title, 'Veterinary Economics');
    expect(job.questions, hasLength(3));

    // The form keeps what it can edit...
    final editable = job.questions.where((q) {
      final options = q['options'];
      return options is List && options.length >= 2;
    }).toList();
    expect(editable, hasLength(2));

    // ...and the essay is still there for the save, with its own shape.
    final essays = job.questions.where((q) => q['type'] == 'essay').toList();
    expect(essays, hasLength(1));
    expect(essays.single['options'], isEmpty);
    expect(essays.single['correctIndex'], -1);

    // Every editable question carries a resolvable key.
    for (final question in editable) {
      final index = question['correctIndex'] as int;
      expect(index, greaterThanOrEqualTo(0));
      expect(index, lessThan((question['options'] as List).length));
    }
  });

  test('a failed job reports the server\'s own reason', () {
    final job = ExtractionJob.fromMap({
      'id': 'job-2',
      'status': 'error',
      'progressPercentage': 40,
      'errorMessage': 'الملف مش فيه نص مقروء',
      'quiz': null,
    });
    expect(job.isFailed, isTrue);
    expect(job.error, 'الملف مش فيه نص مقروء');
    expect(job.questions, isEmpty);
  });
}
