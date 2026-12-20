import 'dart:io';

import 'package:test/test.dart';

// ACKNOWLEDGE & START JOB must patch only the fields the jobs update rule allows.
// createOrUpdate writes the whole fetched job and drops stored nulls, which Firestore
// rejects with PERMISSION_DENIED.
void main() {
  test('acknowledgeJob patches only acknowledgment fields', () {
    final src = File('lib/services/firebase_service.dart').readAsStringSync();
    final start = src.indexOf('Future<void> acknowledgeJob(');
    expect(start, greaterThan(-1));
    final end = src.indexOf('Future<void> expireJobAcknowledgment(', start);
    expect(end, greaterThan(start));
    final body = src.substring(start, end);

    expect(body.contains("createOrUpdate('jobs/\$jobId'"), isFalse);
    expect(body.contains("setDocument('jobs/\$jobId'"), isTrue);
    expect(body.contains("'status': 'In Progress'"), isTrue);
    expect(body.contains("'acknowledgmentStatus': 'acknowledged'"), isTrue);
    expect(body.contains("'acknowledgedAt':"), isTrue);
    expect(body.contains("'updatedAt':"), isTrue);
    expect(body.contains('...jobDoc'), isFalse);
  });

  test('handleConfirmRating patches only the rated flag', () {
    final src = File('lib/client/tranyx_app.dart').readAsStringSync();
    final start = src.indexOf('Future<void> handleConfirmRating(');
    expect(start, greaterThan(-1));
    final end = src.indexOf('void handleSkipRating(', start);
    expect(end, greaterThan(start));
    final body = src.substring(start, end);

    expect(body.contains("createOrUpdate('jobs/\$jobId'"), isFalse);
    expect(body.contains("setDocument('jobs/\$jobId'"), isTrue);
    expect(body.contains("'employerRated': true"), isTrue);
    expect(body.contains("'nyxianRated': true"), isTrue);
    expect(body.contains('...jobDoc'), isFalse);
  });
}
