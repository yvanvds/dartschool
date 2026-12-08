// The live own to-do of the run (#267): a to-do ("Eigen to-do",
// `planned-to-dos`) named after the run, added with PlannerService.addToDo
// to the own planner on a Saturday far ahead (its end the default 30
// minutes after its start); found among the own to-do's with getToDos and
// read back with getDetail; marked as done and not done again with
// resolveToDo and unresolveToDo (a done one stays listed); renamed and its
// public info changed with renameElement and changePublicInfo
// (changePrivateInfo is refused, as a to-do has no private info); and moved
// to the planner's trash again with trashToDo, after which its detail is 404
// and the weekend is as before. Against the live planner of credentials.yml.
//
// **Opt-in twice**: local and on demand only, as messages_live_test.dart
// (see there and dart_test.yaml), and only with DARTSCHOOL_LIVE_PLAN_TODO=1
// in the environment, since it writes in the account's own planner:
//
//   DARTSCHOOL_LIVE_PLAN_TODO=1 \
//     dart test -P live test/live/planner_todo_live_test.dart
//
// Without a credentials.yml in the package root, or without that variable,
// it skips.
//
// The weekend is the first one five weeks ahead or later; the run checks
// that its to-do is the only element that appears in it and that the
// weekend is as before once it is in the trash. LiveWireGuard
// (support/live_wire_guard.dart) refuses on the wire a create with
// organisers, participants, courses, reservations or weblinks, without the
// run's tag, sooner than four weeks from today or over more than a week, a
// second create, and any change but the mark as done and not done, rename,
// public info and trash of the to-do the run made (never its pin, its
// colour or the user's to-do settings). At the end, also when a test
// failed, it moves the to-do to the trash if it is not there yet. As every
// live run, it takes the lock of the session first, logs in at most once,
// and prints no credential, no cookie and no name.
//
// It does not call forbidRealNetwork(): it talks to the live Smartschool on
// purpose (see network_guard_test.dart).
@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_smartschool/flutter_smartschool.dart';
import 'package:test/test.dart';

import 'support/live_client.dart';
import 'support/live_run.dart';
import 'support/live_wire_guard.dart';

/// The variable that lets this file write in the own planner (#267).
const _optInVariable = 'DARTSCHOOL_LIVE_PLAN_TODO';

void main() {
  final credentials = liveCredentialsFile();
  final optedIn = Platform.environment[_optInVariable]?.trim() == '1';

  group(
    'live, the own to-do of the run (#267):',
    skip: credentials == null
        ? 'no credentials.yml in the package root; the live suite needs one '
              '(#57)'
        : !optedIn
        ? 'writes a to-do in the own planner; set $_optInVariable=1 to run it'
        : null,
    timeout: const Timeout(Duration(minutes: 3)),
    () {
      LiveRun? started;
      late LiveRun run;
      late PlannerService planner;
      late PlannerCalendar own;

      /// The weekend written in: Saturday and Sunday.
      late DateTime saturday;
      late DateTime sunday;

      /// The IDs of the weekend's elements before the create.
      late Set<String> before;

      /// What the run made.
      PlannedElementDetail? toDo;
      var trashed = false;

      String name(String what) => '$liveSubjectPrefix ${run.tag} $what';

      T done<T>(T? value) {
        expect(value, isNotNull, reason: 'an earlier test made it');
        return value as T;
      }

      DateTime on(DateTime day, int hour, [int minute = 0]) =>
          DateTime(day.year, day.month, day.day, hour, minute);

      DateTime endOf(DateTime day) =>
          on(day, 23, 59).add(const Duration(seconds: 59));

      Future<List<PlannedElement>> weekend() =>
          planner.getPlannedElements(own, from: saturday, to: endOf(sunday));

      Set<String> ids(List<PlannedElement> elements) => {
        for (final element in elements) element.id,
      };

      /// The weekend's elements, read until [settled] holds for them (the
      /// list may lag behind a change for a few seconds), at most about 30
      /// seconds.
      Future<List<PlannedElement>> weekendUntil(
        bool Function(List<PlannedElement> elements) settled,
      ) async {
        var elements = await weekend();
        for (var i = 0; i < 15 && !settled(elements); i++) {
          await Future<void>.delayed(const Duration(seconds: 2));
          elements = await weekend();
        }
        return elements;
      }

      setUpAll(() async {
        run = started = await LiveRun.start(credentials!);
        planner = PlannerService(run.client);
        own = await planner.ownCalendar();

        // The first Saturday five weeks ahead or later.
        final today = DateTime.now();
        final ahead = DateTime(today.year, today.month, today.day + 35);
        saturday = DateTime(
          ahead.year,
          ahead.month,
          ahead.day + (DateTime.saturday - ahead.weekday) % 7,
        );
        sunday = DateTime(saturday.year, saturday.month, saturday.day + 1);
        before = ids(await weekend());
      });

      tearDownAll(() async {
        try {
          final made = toDo;
          if (made != null && !trashed) await planner.trashToDo(made);
          expect(run.guard.plannedToDosMade, isEmpty);
        } finally {
          await started?.close();
        }
      });

      test('addToDo adds a to-do of the user, not done, from the hour asked '
          'to 30 minutes later', () async {
        final from = on(saturday, 10);

        final made = toDo = await planner.addToDo(
          name: name('to-do'),
          from: from,
        );

        expect(made.type, PlannedElementType.toDo);
        expect(made.name, name('to-do'));
        expect(made.isResolved, isFalse);
        expect(made.period.wholeDay, isFalse);
        expect(made.period.from.isAtSameMomentAs(from), isTrue);
        expect(
          made.period.to.isAtSameMomentAs(
            from.add(PlannerService.defaultToDoDuration),
          ),
          isTrue,
        );
        expect(made.organiserUsers.map((u) => u.id), [own.id]);
        expect(made.participantUsers, isEmpty);
        expect(made.participantGroups, isEmpty);
        expect(made.icon, PlannerService.defaultToDoIcon);
        expect(made.capabilities.canResolve, isTrue);
        expect(made.capabilities.canTrash, isTrue);
        expect(run.guard.plannedToDosMade, {made.id.toLowerCase()});
      });

      test('getToDos lists it at once, as the only new element of the '
          'weekend, and its detail reads back', () async {
        final made = done(toDo);

        final elements = await weekendUntil(
          (elements) => ids(elements).contains(made.id),
        );
        expect(ids(elements), {...before, made.id});

        final toDos = await planner.getToDos(from: saturday, to: endOf(sunday));
        final listed = toDos.singleWhere((e) => e.id == made.id);
        expect(listed.type, PlannedElementType.toDo);
        expect(listed.isResolved, isFalse);

        final detail = await planner.getDetail(listed);
        expect(detail.name, made.name);
        expect(detail.publicInfo, '');
      });

      test('resolveToDo marks it done, it stays listed, and unresolveToDo '
          'marks it not done again', () async {
        final made = done(toDo);

        final resolved = toDo = await planner.resolveToDo(made);
        expect(resolved.isResolved, isTrue);
        final toDos = await planner.getToDos(from: saturday, to: endOf(sunday));
        expect(
          toDos.singleWhere((e) => e.id == made.id).isResolved,
          isTrue,
          reason: 'a done to-do stays listed',
        );

        final open = toDo = await planner.unresolveToDo(resolved);
        expect(open.isResolved, isFalse);
        // Not done already: nothing is sent.
        expect((await planner.unresolveToDo(open)).isResolved, isFalse);
      });

      test('renameElement and changePublicInfo change it, and '
          'changePrivateInfo is refused', () async {
        final made = done(toDo);

        final renamed = await planner.renameElement(
          made,
          name('to-do (hernoemd)'),
        );
        expect(renamed.name, name('to-do (hernoemd)'));
        final informed = toDo = await planner.changePublicInfo(
          renamed,
          '<p>dartschool test</p>',
        );
        expect(informed.publicInfo, contains('dartschool test'));
        expect(informed.privateInfo, '');

        await expectLater(
          planner.changePrivateInfo(informed, '<p>dartschool test</p>'),
          throwsA(
            isA<SmartschoolPlannerWriteRefusedError>().having(
              (e) => e.reason,
              'reason',
              PlannerWriteRefusalReason.notAllowed,
            ),
          ),
        );
      });

      test('trashToDo moves it to the trash: its detail is gone and the '
          'weekend is as before', () async {
        final made = done(toDo);

        await planner.trashToDo(made);
        trashed = true;

        expect(run.guard.plannedToDosMade, isEmpty);
        await expectLater(
          planner.getDetail(made),
          throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
        );
        final elements = await weekendUntil(
          (elements) => !ids(elements).contains(made.id),
        );
        expect(ids(elements), before);
        expect(
          (await planner.getToDos(
            from: saturday,
            to: endOf(sunday),
          )).map((e) => e.id),
          isNot(contains(made.id)),
        );
      });
    },
  );
}
