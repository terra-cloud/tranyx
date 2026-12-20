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

  group('shouldToastNotification', () {
    const listenStartedAtMs = 100000;

    test('first snapshot does not replay an older rental status', () {
      expect(
        shouldToastNotification(
          id: 'notif_byd_return',
          seenIds: <String>{},
          listenerPrimed: false,
          createdAtMs: 90000,
          listenStartedAtMs: listenStartedAtMs,
        ),
        isFalse,
      );
    });

    test('first snapshot still toasts a rental status created after listen start', () {
      expect(
        shouldToastNotification(
          id: 'notif_byd_return',
          seenIds: <String>{},
          listenerPrimed: false,
          createdAtMs: 100500,
          listenStartedAtMs: listenStartedAtMs,
        ),
        isTrue,
      );
    });

    test('already seen ids never toast again', () {
      expect(
        shouldToastNotification(
          id: 'notif_byd_return',
          seenIds: {'notif_byd_return'},
          listenerPrimed: true,
          createdAtMs: 100500,
          listenStartedAtMs: listenStartedAtMs,
        ),
        isFalse,
      );
    });

    test('after prime, a new id toasts even if createdAt is old', () {
      expect(
        shouldToastNotification(
          id: 'notif_new',
          seenIds: {'notif_byd_return'},
          listenerPrimed: true,
          createdAtMs: 1,
          listenStartedAtMs: listenStartedAtMs,
        ),
        isTrue,
      );
    });

    test('createdAt parser accepts ints and nums', () {
      expect(notificationCreatedAtMs(42), 42);
      expect(notificationCreatedAtMs(42.9), 42);
      expect(notificationCreatedAtMs(null), 0);
    });
  });

  test('web notification listener toasts through shouldToastNotification', () {
    final src = File('lib/client/tranyx_app.dart').readAsStringSync();
    final start = src.indexOf('void _startListeningNotifications()');
    expect(start, greaterThan(-1));
    final end = src.indexOf('void _updateDocumentTitle()', start);
    expect(end, greaterThan(start));
    final body = src.substring(start, end);
    expect(body.contains('shouldToastNotification('), isTrue);
    expect(body.contains('_seenNotificationIds'), isTrue);
    expect(body.contains("!notifications.any((existing) => existing['id'] == n['id'])"), isFalse);
  });
}
