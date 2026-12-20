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

  test('Applicants panel renders the generateCode callable result', () {
    final view = File('lib/client/views/jobs_view.dart').readAsStringSync();
    final reviewStart = view.indexOf('class _ReviewApplicants');
    final overlayStart = view.indexOf('Component _generatedPaymentCodeOverlay(');
    expect(reviewStart, greaterThan(-1));
    expect(overlayStart, greaterThan(reviewStart));
    final review = view.substring(reviewStart, overlayStart);
    expect(review.contains('Generate Payment Code'), isTrue);
    expect(review.contains('s.generateCompletionCode()'), isTrue);
    expect(review.contains('_generatedPaymentCodeOverlay('), isTrue);
    expect(review.contains("job_secrets/"), isFalse);

    final detailsStart = view.indexOf('List<Component> _buildDetailsContent(');
    expect(detailsStart, greaterThan(-1));
    final details = view.substring(detailsStart, reviewStart);
    expect(details.contains('_generatedPaymentCodeOverlay('), isTrue);

    final overlay = view.substring(overlayStart);
    expect(overlay.contains('s.generatedCompletionCode!'), isTrue);
    expect(overlay.contains('Payment Code'), isTrue);

    final app = File('lib/client/tranyx_app.dart').readAsStringSync();
    final genStart = app.indexOf('Future<void> generateCompletionCode()');
    expect(genStart, greaterThan(-1));
    final genEnd = app.indexOf('Future<void> sendCompletionCodeToWorker()', genStart);
    expect(genEnd, greaterThan(genStart));
    final gen = app.substring(genStart, genEnd);
    expect(gen.contains("callMoney('jobAction', {'action': 'generateCode', 'jobId': jobId})"), isTrue);
    expect(gen.contains("res['code']"), isTrue);
    expect(gen.contains('generatedCompletionCode = code'), isTrue);
    expect(gen.contains("getDocument('job_secrets"), isFalse);
    expect(gen.contains('createOrUpdate'), isFalse);

    final rules = File('../../firestore_rules/30_workspace_jobs.rules').readAsStringSync();
    expect(rules.contains('match /job_secrets/{jobId}'), isTrue);
    expect(rules.contains('allow read, write: if false;'), isTrue);
  });
}
