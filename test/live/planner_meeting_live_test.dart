// The live own appointment of the run (#266): a private appointment
// ("Afspraak", `planned-meetings`) named after the run, made with
// PlannerService.planMeeting in the own calendar on a Saturday far ahead,
// with a text location named after the run (#268); found in the own
// calendar with getPlannedElements and read back with getDetail; renamed
// and its public info changed with renameElement and changePublicInfo
// (changePrivateInfo is refused, as an appointment has no private info);
// given a room of the own timetable that is free that weekend with
// changeMeetingLocations, which the room's calendar then lists, without
// locations, which it no longer does, and the room again (#268); moved to
// the whole Sunday and back to hours on the Saturday with
// rescheduleMeeting; and moved to the planner's trash again with
// trashMeeting, after which its detail is 404 and the weekend is as
// before, in the own calendar and in the room's. Against the live planner
// of credentials.yml.
//
// **Opt-in twice**: local and on demand only, as messages_live_test.dart
// (see there and dart_test.yaml), and only with
// DARTSCHOOL_LIVE_PLAN_MEETING=1 in the environment, since it writes in the
// account's own planner, which colleagues who may see that calendar see
// (the appointment is private, which hides it from them):
//
//   DARTSCHOOL_LIVE_PLAN_MEETING=1 \
//     dart test -P live test/live/planner_meeting_live_test.dart
//
// Without a credentials.yml in the package root, or without that variable,
// it skips.
//
// The weekend is the first one five weeks ahead or later; the run checks
// that its appointment is the only element that appears in it and that the
// weekend is as before once it is in the trash. The room is one that an
// element of the own planner of the coming two weeks takes place in, and
// whose calendar lists nothing that weekend (the room tests skip when
// there is none); the run lets LiveWireGuard know it (allowMeetingRoom).
// LiveWireGuard (support/live_wire_guard.dart) refuses on the wire a create
// that is not private, not in the own calendar only, with participants,
// organisers, courses, reservations or repeats, with another location than
// a text after the run or that room, without the run's tag, sooner than
// four weeks from today or over more than a week, a second create, and any
// change but the rename, public info, reschedule, locations and trash of
// the appointment the run made. At the end, also when a test failed, it moves
// the appointment to the trash if it is not there yet. As every live run,
// it takes the lock of the session first, logs in at most once, and prints
// no credential, no cookie and no name.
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

/// The variable that lets this file write in the own planner (#266).
const _optInVariable = 'DARTSCHOOL_LIVE_PLAN_MEETING';

void main() {
  final credentials = liveCredentialsFile();
  final optedIn = Platform.environment[_optInVariable]?.trim() == '1';

  group(
    'live, the own appointment of the run (#266):',
    skip: credentials == null
        ? 'no credentials.yml in the package root; the live suite needs one '
              '(#57)'
        : !optedIn
        ? 'writes an appointment in the own planner; set $_optInVariable=1 '
              'to run it'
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

      /// A room of the own timetable that is free in the weekend (#268), or
      /// `null` when the coming two weeks name none.
      PlannerLocation? room;

      /// The text location of the run (#268).
      late PlannerLocation lokaal;

      /// What the run made.
      PlannedElementDetail? meeting;
      var trashed = false;

      String name(String what) => '$liveSubjectPrefix ${run.tag} $what';

      T done<T>(T? value) {
        expect(value, isNotNull, reason: 'an earlier test made it');
        return value as T;
      }

      DateTime on(DateTime day, int hour, [int minute = 0]) =>
          DateTime(day.year, day.month, day.day, hour, minute);

      Future<List<PlannedElement>> weekend() => planner.getPlannedElements(
        own,
        from: saturday,
        to: on(sunday, 23, 59).add(const Duration(seconds: 59)),
      );

      Set<String> ids(List<PlannedElement> elements) => {
        for (final element in elements) element.id,
      };

      /// The elements of [location]'s calendar in the weekend (#268).
      Future<List<PlannedElement>> roomWeekend(PlannerLocation location) =>
          planner.getPlannedElements(
            location.calendar,
            from: saturday,
            to: on(sunday, 23, 59).add(const Duration(seconds: 59)),
          );

      /// The elements of [location]'s calendar in the weekend, read until
      /// [settled] holds for them, at most about 30 seconds.
      Future<List<PlannedElement>> roomWeekendUntil(
        PlannerLocation location,
        bool Function(List<PlannedElement> elements) settled,
      ) async {
        var elements = await roomWeekend(location);
        for (var i = 0; i < 15 && !settled(elements); i++) {
          await Future<void>.delayed(const Duration(seconds: 2));
          elements = await roomWeekend(location);
        }
        return elements;
      }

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
        lokaal = PlannerLocation.text(name('lokaal'));

        // A room an element of the own planner takes place in in the coming
        // two weeks, whose calendar lists nothing in the weekend (#268).
        final soon = await planner.getPlannedElements(
          own,
          from: on(today, 0),
          to: on(today, 0).add(const Duration(days: 14)),
        );
        final rooms = <String, PlannerLocation>{
          for (final element in soon)
            for (final location in element.locations)
              if (!location.isText && location.id.isNotEmpty)
                location.id.toLowerCase(): location,
        };
        for (final candidate in rooms.values.take(5)) {
          if ((await roomWeekend(candidate)).isEmpty) {
            room = candidate;
            run.guard.allowMeetingRoom(candidate.id);
            break;
          }
        }
      });

      tearDownAll(() async {
        try {
          final made = meeting;
          if (made != null && !trashed) await planner.trashMeeting(made);
          expect(run.guard.plannedMeetingsMade, isEmpty);
        } finally {
          await started?.close();
        }
      });

      test('planMeeting makes a private appointment of the user, in the own '
          'calendar, at the hours asked', () async {
        final from = on(saturday, 13, 40);
        final to = on(saturday, 15, 20);

        final made = meeting = await planner.planMeeting(
          name: name('afspraak'),
          from: from,
          to: to,
          private: true,
          locations: [lokaal],
        );

        expect(made.type, PlannedElementType.meeting);
        expect(made.locations, hasLength(1));
        expect(made.locations.single.isText, isTrue);
        expect(made.locations.single.title, lokaal.title);
        expect(made.name, name('afspraak'));
        expect(made.isPrivate, isTrue);
        expect(made.period.wholeDay, isFalse);
        expect(made.period.from.isAtSameMomentAs(from), isTrue);
        expect(made.period.to.isAtSameMomentAs(to), isTrue);
        expect(made.organiserUsers.map((u) => u.id), [own.id]);
        expect(made.icon, PlannerService.defaultMeetingIcon);
        expect(made.capabilities.canTrash, isTrue);
        expect(run.guard.plannedMeetingsMade, {made.id.toLowerCase()});
      });

      test('the own calendar lists it at once, as the only new element of '
          'the weekend, and its detail reads back', () async {
        final made = done(meeting);

        final elements = await weekendUntil(
          (elements) => ids(elements).contains(made.id),
        );
        expect(ids(elements), {...before, made.id});
        final listed = elements.singleWhere((e) => e.id == made.id);
        expect(listed.type, PlannedElementType.meeting);
        expect(listed.isPrivate, isTrue);

        final meetings = await planner.getPlannedElements(
          own,
          from: saturday,
          to: on(sunday, 23, 59),
          types: {PlannedElementType.meeting},
        );
        expect(meetings.map((e) => e.id), contains(made.id));

        final detail = await planner.getDetail(listed);
        expect(detail.name, made.name);
        expect(detail.isPrivate, isTrue);
      });

      test('renameElement and changePublicInfo change it, the info follows '
          'the public info, and changePrivateInfo is refused', () async {
        final made = done(meeting);

        final renamed = await planner.renameElement(
          made,
          name('afspraak (hernoemd)'),
        );
        expect(renamed.name, name('afspraak (hernoemd)'));
        final informed = meeting = await planner.changePublicInfo(
          renamed,
          '<p>dartschool test</p>',
        );
        expect(informed.publicInfo, contains('dartschool test'));
        expect(informed.info, informed.publicInfo);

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

      test('changeMeetingLocations gives it a free room of the own timetable, '
          'which the room\'s calendar lists; without locations it no longer '
          'does; and the room again (#268)', () async {
        final made = done(meeting);
        final free = room;
        if (free == null) {
          markTestSkipped(
            'no room of the own planner of the coming two weeks is free in '
            'the weekend',
          );
          return;
        }

        final roomed = await planner.changeMeetingLocations(made, [
          free,
          lokaal,
        ]);
        expect(
          {for (final location in roomed.locations) location.title},
          {free.title, lokaal.title},
        );
        expect(roomed.raw['reservations'], isEmpty);
        expect(
          ids(
            await roomWeekendUntil(
              free,
              (elements) => ids(elements).contains(made.id),
            ),
          ),
          {made.id},
        );

        final none = await planner.changeMeetingLocations(roomed, const []);
        expect(none.locations, isEmpty);
        expect(
          await roomWeekendUntil(free, (elements) => elements.isEmpty),
          isEmpty,
        );

        final again = meeting = await planner.changeMeetingLocations(none, [
          free,
        ]);
        expect(again.locations.single.id.toLowerCase(), free.id.toLowerCase());
      });

      test('rescheduleMeeting moves it to the whole Sunday and back to hours '
          'on the Saturday', () async {
        final made = done(meeting);

        final days = await planner.rescheduleMeeting(
          made,
          from: sunday,
          to: sunday,
          wholeDay: true,
        );
        expect(days.period.wholeDay, isTrue);
        final period = days.raw['period'] as Map;
        final day = PlannerService.formatDate(sunday);
        expect(period['dateTimeFrom'], startsWith(day));
        expect(period['dateTimeTo'], startsWith(day));

        final from = on(saturday, 9);
        final to = on(saturday, 10, 30);
        final hours = meeting = await planner.rescheduleMeeting(
          days,
          from: from,
          to: to,
        );
        expect(hours.period.wholeDay, isFalse);
        expect(hours.period.from.isAtSameMomentAs(from), isTrue);
        expect(hours.period.to.isAtSameMomentAs(to), isTrue);
        expect(hours.name, name('afspraak (hernoemd)'));
      });

      test('trashMeeting moves it to the trash: its detail is gone and the '
          'weekend is as before', () async {
        final made = done(meeting);

        await planner.trashMeeting(made);
        trashed = true;

        expect(run.guard.plannedMeetingsMade, isEmpty);
        await expectLater(
          planner.getDetail(made),
          throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
        );
        final elements = await weekendUntil(
          (elements) => !ids(elements).contains(made.id),
        );
        expect(ids(elements), before);
        final free = room;
        if (free != null) {
          expect(
            await roomWeekendUntil(free, (elements) => elements.isEmpty),
            isEmpty,
          );
        }
      });
    },
  );
}
