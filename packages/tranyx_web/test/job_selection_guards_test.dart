import 'dart:io';

import 'package:test/test.dart';
import 'package:tranyx_web/components/job_selection_guards.dart';

void main() {
  group('isStaleJobSelection', () {
    test('same job is not stale', () => expect(isStaleJobSelection('a', 'a'), isFalse));
    test('different job is stale', () => expect(isStaleJobSelection('b', 'a'), isTrue));
    test('closed selection is stale', () => expect(isStaleJobSelection(null, 'a'), isTrue));
  });

  group('applicationsBelongToJob', () {
    test('accepts apps for the selected job', () {
      expect(applicationsBelongToJob('a', 'a', [{'jobId': 'a'}, {}]), isTrue);
    });
    test('drops when selection moved', () {
      expect(applicationsBelongToJob('b', 'a', [{'jobId': 'a'}]), isFalse);
    });
    test('drops foreign records', () {
      expect(applicationsBelongToJob('a', 'a', [{'jobId': 'x'}]), isFalse);
    });
  });

  group('findApplicationFor', () {
    final apps = [
      {'applicantUid': 'u1', 'proposalRate': 100},
      {'applicantUid': 'u2'},
    ];
    test('finds an existing applicant', () => expect(findApplicationFor(apps, 'u1')?['proposalRate'], 100));
    test('null for unknown applicant', () => expect(findApplicationFor(apps, 'u9'), isNull));
    test('null for empty uid', () => expect(findApplicationFor(apps, ''), isNull));
  });

  group('isJobCreator', () {
    test('creator', () => expect(isJobCreator({'creatorId': 'u1'}, 'u1'), isTrue));
    test('other user', () => expect(isJobCreator({'creatorId': 'u1'}, 'u2'), isFalse));
    test('missing creator / uid / job', () {
      expect(isJobCreator({}, 'u1'), isFalse);
      expect(isJobCreator({'creatorId': 'u1'}, null), isFalse);
      expect(isJobCreator(null, 'u1'), isFalse);
    });
  });

  group('chatEventIsCurrent', () {
    test('same chat', () => expect(chatEventIsCurrent('c1', 'c1'), isTrue));
    test('other chat', () => expect(chatEventIsCurrent('c2', 'c1'), isFalse));
    test('closed chat', () => expect(chatEventIsCurrent('', 'c1'), isFalse));
  });

  group('jobIdFromChatId', () {
    test('scoped job chat yields the job id, not the chat id', () {
      expect(jobIdFromChatId('job_jb872059a698da40749c80ad0a533af3b4_worker1'), 'jb872059a698da40749c80ad0a533af3b4');
    });
    test('legacy job chat id is the job id', () {
      expect(jobIdFromChatId('jb872059a698da40749c80ad0a533af3b4'), 'jb872059a698da40749c80ad0a533af3b4');
    });
    test('rental and property chats are not jobs', () {
      expect(jobIdFromChatId('rental_r1_renter'), isNull);
      expect(jobIdFromChatId('property_p1_renter'), isNull);
      expect(jobIdFromChatId(''), isNull);
    });
  });

  group('canTouchJobLastActivity', () {
    final hired = {'creatorId': 'poster', 'acceptedApplicantId': 'worker'};
    final open = {'creatorId': 'poster', 'acceptedApplicantId': null};
    test('creator and accepted worker may touch', () {
      expect(canTouchJobLastActivity(hired, 'poster'), isTrue);
      expect(canTouchJobLastActivity(hired, 'worker'), isTrue);
    });
    test('unaccepted applicant and strangers may not', () {
      expect(canTouchJobLastActivity(open, 'applicant'), isFalse);
      expect(canTouchJobLastActivity(hired, 'eve'), isFalse);
      expect(canTouchJobLastActivity(hired, null), isFalse);
    });
  });

  test('chat send touches lastActivityAt on the real job for allowed parties only', () {
    final dart = File('lib/client/tranyx_app.dart').readAsStringSync();
    final start = dart.indexOf('void _touchJobActivity(');
    expect(start, greaterThan(-1));
    final end = dart.indexOf('Future<void> sendChatPhoto(', start);
    expect(end, greaterThan(start));
    final body = dart.substring(start, end);
    expect(body.contains("setDocument('jobs/\$chatId'"), isFalse);
    expect(body.contains('jobIdFromChatId(chatId)'), isTrue);
    expect(body.contains("setDocument('jobs/\$jobId'"), isTrue);
    expect(body.contains('canTouchJobLastActivity(job, uid)'), isTrue);

    final js = File('web/index.html').readAsStringSync();
    expect(js.contains('function touchJobLastActivity('), isTrue);
    expect(js.contains('senderId !== job.acceptedApplicantId'), isTrue);
    expect(js.contains('touchJobLastActivity(db, jobId, job, senderId);'), isTrue);
    expect(js.contains('touchJobLastActivity(db, chatId, job, senderId);'), isTrue);
    expect(RegExp(r"jobs'\)\.doc\([^)]+\)\.set\(\{ lastActivityAt").allMatches(js).length, 1);
  });
}
