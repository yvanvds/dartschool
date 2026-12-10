import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;

import '../exceptions.dart';
import '../models/goal_models.dart';
import '../models/planner_models.dart';
import '../session.dart';
import 'goal_refs.dart';
import 'lesson_content_service.dart';
import 'teaching_assignment_service.dart';

export '../models/planner_models.dart';

/// Reads Smartschool's **planner** (Planner): the elements planned in a
/// calendar in a period (lessons, assignments, timetable slots, ...) and the
/// full detail of one element. A calendar is the planner of a user (the
/// account itself, or another teacher), of a class or of a location, as
/// `/planner/main/user/...`, `/planner/main/group/...` and
/// `/planner/main/location/...` show it; [searchCalendars] finds one by
/// name, and [getCalendar] names one by its ID, or tells that the planner
/// does not know it.
///
/// In the authenticated user's own planner, it fills a lesson hour with a
/// new lesson ([planLesson]) or with a lesfiche of the Lesfiches library
/// ([planLessonContent], the lesfiches read with `LessonContentService`),
/// replaces a lesson by a lesfiche ([replaceWithLessonContent]), plans one
/// lesfiche into several hours at once ([planLessonContentInto]), saves a
/// lesson as a new lesfiche ([saveAsLessonContent]) and clears the hour
/// again ([clearLesson]); it adds an assignment (a test, a
/// task) for classes ([planAssignment]) and moves it to the planner's trash
/// again ([trashAssignment]); it changes the name and info of an own
/// lesson or assignment ([renameElement], [changePublicInfo],
/// [changePrivateInfo]), and the learning goals of an own lesson
/// ([changeGoals], read in [PlannedElementDetail.goals]); and it plans a
/// lesson cluster of a teaching assignment for classes over a period
/// ([planLessonCluster], linked to the cluster, #230), reads the planned
/// clusters back ([getPlannedLessonClusters], [getPlannedLessonClustersOf])
/// and moves one to the planner's trash ([trashPlannedLessonCluster]); it
/// adds an own appointment ("Afspraak", such as an exam supervision) to the
/// user's own calendar ([planMeeting], #266), with a room if wanted (#268),
/// reschedules it ([rescheduleMeeting]), gives it other rooms
/// ([changeMeetingLocations], #268) and moves it to the planner's trash
/// ([trashMeeting]); and it lists the own to-do's ([getToDos], #267), adds
/// one ([addToDo]), marks it as done or not done ([resolveToDo],
/// [unresolveToDo]) and moves it to the planner's trash ([trashToDo]). See
/// *Writes* below.
///
/// For the planner's workload view ("werkbelasting") it reads the school's
/// assignment types ([getAssignmentTypes]), the assignments of classes in a
/// period ([getAssignmentsOfGroups]) and the planner's workload figures of
/// those classes per day ([getWorkloadSchedule]) or for one moment
/// ([calculateWorkload]). It returns the facts as the planner gives them;
/// choosing a good moment for a test is up to the caller.
///
/// ```dart
/// final planner = PlannerService(client);
///
/// // A class found by name.
/// final hits = await planner.searchCalendars('6A1');
/// final klas = hits
///     .firstWhere((hit) => hit.kind == PlannerSearchResultKind.group)
///     .calendar!;
///
/// // A calendar named by its ID; null when the planner does not know it.
/// final named = await planner.getCalendar(PlannerCalendar.group('4069_2001'));
/// print(named?.name ?? 'no such planner'); // 6A1
///
/// final me = await planner.ownCalendar();
/// final week = await planner.getPlannedElements(
///   me,
///   from: DateTime(2026, 10, 5),
///   to: DateTime(2026, 10, 9, 23, 59, 59),
/// );
/// for (final element in week) {
///   print('${element.period.from} ${element.typeName} ${element.name ?? ''}');
/// }
///
/// // The tests of a class in a period.
/// final tests = await planner.getPlannedElements(
///   klas,
///   from: DateTime(2026, 10, 5),
///   to: DateTime(2026, 10, 9, 23, 59, 59),
///   types: {PlannedElementType.assignment},
/// );
/// final detail = await planner.getDetail(tests.first);
/// print(detail.publicInfo);
/// for (final file in detail.attachments ?? const <PlannerAttachment>[]) {
///   print('${file.name} (${file.size} bytes)');
/// }
/// for (final link in detail.weblinks ?? const <PlannerWeblink>[]) {
///   print('${link.name}: ${link.url}');
/// }
///
/// // The assignments of the class in that week, of all its teachers, and
/// // the planner's workload figures per day.
/// final assignments = await planner.getAssignmentsOfGroups(
///   groupIds: [klas.id],
///   from: DateTime(2026, 10, 5),
///   to: DateTime(2026, 10, 9, 23, 59, 59),
/// );
/// final load = await planner.getWorkloadSchedule(
///   groupIds: [klas.id],
///   from: DateTime(2026, 10, 5),
///   to: DateTime(2026, 10, 9, 23, 59, 59),
/// );
/// ```
///
/// The reads go through the planner's JSON API (`/planner/api/v1/`; the
/// assignment types through the lesson-content API,
/// `/lesson-content/api/v1/`): GET requests, and POSTs that only read: the
/// search of [searchCalendars], the lookup of [getCalendar] and the
/// workload calls of [getAssignmentsOfGroups], [getWorkloadSchedule] and
/// [calculateWorkload].
///
/// ### Writes
/// Only [planLesson], [planLessonContent], [replaceWithLessonContent],
/// [planLessonContentInto], [clearLesson], [planAssignment],
/// [trashAssignment], [renameElement], [changePublicInfo],
/// [changePrivateInfo], [changeGoals], [planLessonCluster],
/// [trashPlannedLessonCluster], [planMeeting], [rescheduleMeeting],
/// [changeMeetingLocations], [trashMeeting], [addToDo], [resolveToDo],
/// [unresolveToDo] and [trashToDo] change the planner, each with one POST for
/// one element ([planLessonContentInto]: one POST for all its hours);
/// [saveAsLessonContent] adds a lesfiche to the Lesfiches library through
/// the planner, with one POST, and leaves the lesson as it is:
///
/// ```dart
/// final me = await planner.ownCalendar();
/// final slot = (await planner.getPlannedElements(
///   me,
///   from: DateTime(2026, 11, 20, 11, 10),
///   to: DateTime(2026, 11, 20, 12),
///   types: {PlannedElementType.placeholder},
/// )).single;
///
/// final lesson = await planner.planLesson(
///   placeholder: slot,
///   name: 'Lussen: for en while',
///   publicInfo: '<p>Breng je laptop mee.</p>',
/// );
/// await planner.renameElement(lesson, 'Lussen: for, while en break');
/// await planner.changePrivateInfo(lesson, '<p>Oefening 3 overslaan.</p>');
///
/// final emptyAgain = await planner.clearLesson(lesson); // a new slot ID
///
/// // A lesfiche of the Lesfiches library into the same hour.
/// final fiche = (await LessonContentService(client).getItems())
///     .firstWhere((item) => item.type == LessonContentType.lesson);
/// final planned = await planner.planLessonContent(
///   placeholder: emptyAgain,
///   lessonContentId: fiche.id,
/// ); // named after the lesfiche
///
/// // A test for the classes of that hour, due at its start.
/// final ko = (await planner.getAssignmentTypes())
///     .firstWhere((type) => type.abbreviation == 'KO');
/// final test = await planner.planAssignment(
///   groupIds: [for (final group in slot.participantGroups) group.id],
///   course: slot.courses.first,
///   type: ko,
///   name: 'Test: lussen',
///   due: slot.period.from,
///   until: slot.period.to,
///   publicInfo: '<p>Leerstof: hoofdstuk 3.</p>',
/// );
/// await planner.renameElement(test, 'Test: lussen en functies');
/// await planner.trashAssignment(test); // to the planner's trash
///
/// // An own appointment, in the own calendar only, in the room of the slot.
/// final watch = await planner.planMeeting(
///   name: 'Toezicht examens',
///   from: DateTime(2027, 1, 18, 13, 40),
///   to: DateTime(2027, 1, 18, 15, 20),
///   locations: slot.locations,
/// );
/// await planner.rescheduleMeeting(
///   watch,
///   from: DateTime(2027, 1, 19, 13, 40),
///   to: DateTime(2027, 1, 19, 15, 20),
/// );
/// await planner.changeMeetingLocations(watch, [
///   const PlannerLocation.text('Sporthal'),
/// ]);
/// await planner.trashMeeting(watch); // to the planner's trash
///
/// // An own to-do, in the own planner only.
/// final todo = await planner.addToDo(
///   name: 'Rapportcommentaren nalezen',
///   from: DateTime(2027, 1, 20),
///   wholeDay: true,
/// );
/// await planner.resolveToDo(todo); // done
/// await planner.trashToDo(todo); // to the planner's trash
/// ```
///
/// Each write that changes an element reads it again first and refuses,
/// with a [SmartschoolPlannerWriteRefusedError] and without sending
/// anything, an element that is not organised by the authenticated user or
/// whose capabilities do not allow the change: a class calendar also shows
/// the elements of colleagues, which the service never changes. A new
/// assignment is organised by the authenticated user, of one of the school's
/// assignment types. An appointment that reaches others (extra
/// participants, other calendars) or repeats is not changed either. The
/// fill of a slot, the clear of a lesson, the create of an assignment, an
/// appointment or a to-do and their move to the trash are sent once, never
/// again after logging in again; the edits, the reschedule and the mark of
/// a to-do as done or not done, which set a value, are retried once after
/// logging in again, as a read is. A write that went
/// out without the planner's answer confirming it throws a
/// [SmartschoolPlannerSaveUnconfirmedError]. Of the planner's trash the
/// service only uses the move of one own assignment ([trashAssignment]),
/// planned lesson cluster ([trashPlannedLessonCluster]), appointment
/// ([trashMeeting]) or to-do ([trashToDo]); it never uses its permanent
/// delete
/// (`DELETE {plannedElementType}/{platformId}/{id}`), its restore, or its
/// bulk endpoints but `planned-elements/replace-with-lesson-content`
/// ([planLessonContentInto]): not `planned-elements/trash`,
/// `planned-elements/delete`, `planned-elements/bulk/...`, the other
/// `planned-elements/replace-with-...`, or
/// `planned-elements/{calendarType}/{calendarId}/trash?from=&to=`, which
/// moves everything in a period to the trash; nor an assignment's
/// `announce`, nor `update-in-source-module` (its `save-in-source-module`
/// is [saveAsLessonContent]'s).
///
/// [PlannedElementDetail.privateInfo] is not private to the teacher: other
/// teachers who can read the element see it too (see below). Pupils see the
/// name and [PlannedElementDetail.publicInfo] of a lesson as soon as it is
/// planned, and of an assignment as soon as it is created.
///
/// ### What a teacher sees
/// A class calendar holds the elements of all teachers of the class, and a
/// colleague's lessons and assignments can be read in full, their
/// [PlannedElementDetail.privateInfo] included: "private" info is the info
/// pupils do not see, not info only its teacher sees.
///
/// ### Timetable slots
/// The timetable shows as [PlannedElementType.placeholder] elements: one per
/// teacher per lesson hour, with the classes, the course and the room, and
/// no name. Do not keep their IDs: a slot that was filled and cleared again
/// comes back with a new ID. Find a slot again by its period, course and
/// groups.
///
/// ### The list lags behind
/// After a change in the planner, [getPlannedElements] may still show the old
/// state for a few seconds, while [getPlannedElement] and [getDetail] show
/// the new one at once: read an element's detail to check a change.
///
/// ### Errors
/// - [SmartschoolPlannerError]: the planner answered with something the
///   service cannot use: another HTTP status than `200` (its
///   [SmartschoolPlannerError.statusCode]), an HTML page, invalid JSON, or
///   data in an unknown shape. The session was accepted: signing in again
///   does not help. From a write, it (and each subtype) means nothing was
///   sent.
/// - [SmartschoolPlannedElementNotFoundError] (a [SmartschoolPlannerError]):
///   [getPlannedElement] or [getDetail] asked for an element the planner
///   does not have (`404`); so did a write, for the element it reads again
///   first (such as a slot that was filled since it was read).
/// - [SmartschoolPlannerWriteRefusedError] (a [SmartschoolPlannerError]): a
///   check before a write refused it. Nothing was sent. Its
///   [SmartschoolPlannerWriteRefusedError.reason] says which check (a
///   [PlannerWriteRefusalReason], such as
///   [PlannerWriteRefusalReason.notOwn]), and its
///   [SmartschoolPlannerWriteRefusedError.element] is the element as read
///   again, so an app can say why in its own words.
/// - [SmartschoolLessonContentError]: [planLessonContent],
///   [replaceWithLessonContent], [planLessonContentInto] or
///   [saveAsLessonContent] could not read the lesfiches before it sent
///   anything, or [planLessonCluster] the lesson cluster (other than a
///   `404`, which is a [SmartschoolPlannerWriteRefusedError]). Nothing was
///   sent.
/// - [SmartschoolPlannerSaveUnconfirmedError]: a write went out, but the
///   planner's answer does not confirm it. It may or may not have been
///   made: read the element again (for a new assignment, the calendar of
///   one of its classes; for a new to-do, [getToDos]).
/// - [SmartschoolSessionExpiredError]: Smartschool did not accept the
///   session, also after the client logged in again and retried the request
///   once; for the fill of a slot, the replace of a lesson, the plan of a
///   lesfiche into several hours, the save of a lesson as a lesfiche, the
///   clear of a lesson, the create and trash of an assignment, the plan
///   and trash of a lesson cluster, and the create and trash of an
///   appointment and of a to-do, which are not retried, at once. The
///   request was not carried out: call the method again, the client logs in
///   before its next request (#134).
/// - Another [SmartschoolAuthenticationError]: logging in again for the
///   request failed.
/// - [SmartschoolConnectionError]: Smartschool could not be reached.
/// - [ArgumentError]: a request the service refuses before sending it (see
///   each method).
class PlannerService {
  final SmartschoolClient _client;

  PlannerService(SmartschoolClient client) : _client = client;

  /// The base path of the planner's JSON API.
  ///
  /// The reads send GET requests, and POSTs that only read:
  /// `quick-search/planner/search` and `quick-search/planner/start`
  /// ([getCalendar], #127), and `workload/planned-elements`,
  /// `workload/schedule` and `workload/calculate` (checked in the web
  /// client's code: it reads with them, it sends `start` each time its
  /// search field opens, and `calculate` is the check it runs before it
  /// saves an assignment). The writes send, for one element each,
  /// `planned-placeholders/{platformId}/{id}/replace/planned-lessons/blanco`
  /// ([planLesson]), `.../replace/planned-lessons` ([planLessonContent]),
  /// `planned-lessons/replace/planned-lessons/{platformId}/{id}`
  /// ([replaceWithLessonContent]),
  /// `planned-elements/replace-with-lesson-content?waitForRefresh=true`
  /// (several hours, [planLessonContentInto]),
  /// `planned-elements/clear` ([clearLesson]),
  /// `planned-assignments/blanco?waitForRefresh=true` ([planAssignment]),
  /// `planned-assignments/{platformId}/{id}/trash` ([trashAssignment]), and
  /// `{plannedElementType}/{platformId}/{id}/rename`,
  /// `.../change-public-info` and `.../change-private-info` (the edits), and
  /// `planned-lessons/{platformId}/{id}/change-goals` ([changeGoals]),
  /// `planned-lesson-clusters/` ([planLessonCluster]) and
  /// `planned-lesson-clusters/{platformId}/{id}/trash`
  /// ([trashPlannedLessonCluster]), `planned-meetings/` ([planMeeting]),
  /// `planned-meetings/{platformId}/{id}/reschedule` ([rescheduleMeeting]),
  /// `planned-meetings/{platformId}/{id}/change-locations`
  /// ([changeMeetingLocations]) and
  /// `planned-meetings/{platformId}/{id}/trash` ([trashMeeting]),
  /// `planned-to-dos/` ([addToDo]),
  /// `planned-to-dos/{platformId}/{id}/resolve` ([resolveToDo]),
  /// `.../unresolve` ([unresolveToDo]) and `.../trash` ([trashToDo]); and
  /// `planned-lesson-clusters/list` ([getPlannedLessonClusters]), which only
  /// reads. The
  /// planner also answers POSTs on it that change the planner or the user's
  /// settings and that the service never sends: the favourites of the search
  /// (`quick-search/planner/mark-as-favourite` and `discard-as-favourite`),
  /// the restore from the trash (`.../trash/restore`), an assignment's
  /// `announce` and `remove-announcement`, `update-in-source-module`,
  /// `apply-curriculum-concordance`, `change-minidb-items`, an appointment's
  /// `change-privacy`, `change-extra-participants` (which invites),
  /// `change-calendars` and `reservations`, the `change-locations` of
  /// another element than an appointment, a to-do's `pin` and `unpin`,
  /// `change-user-color` and `user-settings/save/todo` (the user's own
  /// settings), the other bulk
  /// endpoints (`planned-elements/trash`,
  /// `planned-elements/delete`, `planned-elements/bulk/...`, the other
  /// `planned-elements/replace-with-...`), and
  /// `planned-elements/{calendarType}/{calendarId}/trash?from=&to=`, which
  /// moves everything in a period to the trash; nor its `DELETE` of an
  /// element, which deletes it for good.
  static const _apiPath = '/planner/api/v1';

  // ---------------------------------------------------------------------------
  // Reads
  // ---------------------------------------------------------------------------

  /// The planner of the authenticated user: [PlannerCalendar.user] with the
  /// whole user ID of the session (`authenticatedUser.id`,
  /// `{platformId}_{userId}_{coaccount}`, such as `4069_146_0`).
  ///
  /// Uses the user the client read at login; when it has none yet, the
  /// client reads it from a Smartschool page first.
  ///
  /// Throws a [SmartschoolParsingError] when the session's user ID is not in
  /// that form.
  Future<PlannerCalendar> ownCalendar() async {
    final user = await _client.authenticatedUser;
    final id = user['id'];
    if (id is! String || !_userId.hasMatch(id)) {
      throw SmartschoolParsingError(
        'Could not read a planner user ID from authenticatedUser.id "$id".',
      );
    }
    return PlannerCalendar.user(id);
  }

  /// Finds the calendars of the users, classes and locations whose name
  /// holds [text], as the search field of the planner ("Zoek een planner")
  /// does: `6A` finds `6A1` and `6A2`, `Janssens` every Janssens, `101` the
  /// room. Returns the hits in the planner's order; an empty list when
  /// nothing matches.
  ///
  /// Each hit has its [PlannerSearchResult.calendar], for
  /// [getPlannedElements]; a hit of a kind this library does not know is
  /// kept as [PlannerSearchResultKind.other], without a calendar.
  ///
  /// Users are not told apart: teachers, pupils and co-accounts come in the
  /// same form (a co-account with an ID of its own and a description such as
  /// `Interimaris van ...`). Telling teachers apart is up to the caller, for
  /// instance with the teacher list of `SkoreService.getTeachers()`, whose
  /// IDs are the middle part of a user's calendar ID.
  ///
  /// Sends `POST quick-search/planner/search` with
  /// `{"searchString": text, "searchOptions": []}` as the web client does:
  /// a POST that only reads. [text] goes out without the white space around
  /// it. The planner's `include-deleted` option is not sent, so the search
  /// leaves out what the planner counts as deleted; the user's favourites of
  /// the search are left alone.
  ///
  /// Throws an [ArgumentError], without sending anything, when [text] is
  /// empty or white space only.
  Future<List<PlannerSearchResult>> searchCalendars(String text) async {
    final searchString = text.trim();
    if (searchString.isEmpty) {
      throw ArgumentError.value(text, 'text', 'is empty');
    }
    final response = await _client.postJsonResponse(
      '$_apiPath/quick-search/planner/search',
      data: {'searchString': searchString, 'searchOptions': const <Object>[]},
    );
    return parseSearchResults(
      _decode(response, 'the search for "$searchString"'),
    );
  }

  /// Names [calendar] by its ID (#127): the user, class or location whose
  /// planner it is, as the planner's search names it, with its
  /// [PlannerSearchResult.name], [PlannerSearchResult.title] and
  /// [PlannerSearchResult.description] (a class's full name), and whether a
  /// user was deleted ([PlannerSearchResult.isDeleted]); its
  /// [PlannerSearchResult.calendar] is [calendar]. Returns `null` when the
  /// planner does not know the ID.
  ///
  /// This tells a calendar ID that names no planner from a planner with
  /// nothing planned, which [getPlannedElements] does not: it answers a
  /// location ID the planner does not have with an empty list, as a room
  /// with nothing planned, and a user or class ID it does not have with HTTP
  /// `500`, an error that does not say why (seen live, 2026-10-05).
  ///
  /// `null` means that the planner does not offer the calendar (seen live,
  /// 2026-10-05, with an account that may see other planners): no such
  /// user, class or location (a made-up ID, a co-account number the user
  /// does not have, an ID of another platform), and also a group that the
  /// planner's search does not find by name either, such as the groups with
  /// the icon `star_green` seen live. The planner's page still names the
  /// planner of such a group (`/planner/main/group/{id}`), and
  /// [getPlannedElements] answered the one tried with an empty list.
  /// Whether the planner names other users' calendars for an account that
  /// may not see other planners was not tried.
  ///
  /// A deleted user is named, with [PlannerSearchResult.isDeleted] set:
  /// unlike [searchCalendars], which leaves deleted users out. The own
  /// calendar ([ownCalendar]) is named after the authenticated user (from
  /// `authenticatedUser.name`, which the client read at login; when it has
  /// none yet, it reads it from a Smartschool page first): the planner names
  /// it `%quicksearch.me%` (`Mezelf` in the web client), which this replaces.
  ///
  /// Sends `POST quick-search/planner/start` with `{"users": [], "groups":
  /// [], "miniDbItems": []}` and the calendar ID in the list of its kind (a
  /// location in `miniDbItems`): the request with which the planner's web
  /// client opens its search field, whose answer names the calendars it is
  /// given (`selection`), next to the search's suggestions and the user's
  /// favourites, which are not returned. It only reads: the web client sends
  /// it each time the search field opens, and the favourites stayed as they
  /// were.
  ///
  /// Throws a [SmartschoolPlannerError] when the planner answers with
  /// another HTTP status (it answered a class ID whose part after the
  /// platform ID is not a number, `4069_abc`, with `500`), or names another
  /// calendar than [calendar]: it reads the parts of a user or class ID as
  /// numbers, and answered `4069_04256` as `4069_4256`.
  Future<PlannerSearchResult?> getCalendar(PlannerCalendar calendar) async {
    final id = calendar.id;
    final response = await _client.postJsonResponse(
      '$_apiPath/quick-search/planner/start',
      data: {
        'users': [if (calendar.type == PlannerCalendarType.user) id],
        'groups': [if (calendar.type == PlannerCalendarType.group) id],
        'miniDbItems': [if (calendar.type == PlannerCalendarType.location) id],
      },
    );
    final what = 'the lookup of $calendar';
    final named = parseCalendarLookup(_decode(response, what));
    if (named.isEmpty) return null;
    final hit = named.where((hit) => hit.calendar == calendar).firstOrNull;
    if (hit == null) {
      throw SmartschoolPlannerError(
        'The planner answered $what with ${named.join(', ')}, not with that '
        'calendar.',
      );
    }
    return _namedAfterOwnUser(hit);
  }

  /// Returns the elements of [calendar] in the period from [from] to [to],
  /// in the planner's order.
  ///
  /// [from] and [to] go out as ISO 8601 with their offset from UTC (see
  /// [formatDateTime]): a local [DateTime] in the local time of this machine,
  /// a UTC one in UTC. The planner returns the elements that fall in the
  /// period; a whole school year in one request works. Use
  /// `DateTime(2026, 10, 9, 23, 59, 59)` rather than midnight to include the
  /// last day.
  ///
  /// [types] keeps only the elements of those types (the planner's `types`
  /// filter); `null` (the default) returns every type. Several types go out
  /// comma-separated, as the planner's web client sends them; only one type
  /// at a time was tried on the live site.
  ///
  /// The planner does not check that [calendar] names a planner (seen live,
  /// 2026-10-05, #127): it answers a location ID it does not have with an
  /// empty list, the same as a room with nothing planned, and a user or
  /// class ID it does not have with HTTP `500`, a [SmartschoolPlannerError]
  /// with that [SmartschoolPlannerError.statusCode] that does not say why.
  /// [getCalendar] tells a calendar the planner does not know apart, and
  /// names one with nothing planned.
  ///
  /// Throws an [ArgumentError], without sending anything, when [to] is
  /// before [from], or [types] is empty or holds [PlannedElementType.other].
  Future<List<PlannedElement>> getPlannedElements(
    PlannerCalendar calendar, {
    required DateTime from,
    required DateTime to,
    Set<PlannedElementType>? types,
  }) async {
    _checkPeriod(from, to);
    if (types != null) {
      if (types.isEmpty) {
        throw ArgumentError.value(
          types,
          'types',
          'is empty; pass null for every type',
        );
      }
      if (types.contains(PlannedElementType.other)) {
        throw ArgumentError.value(
          types,
          'types',
          'holds PlannedElementType.other, which the planner cannot filter on',
        );
      }
    }
    final what = 'the elements of $calendar';
    final response = await _client.getResponse(
      '$_apiPath/planned-elements/${calendar.type.wireName}/'
      '${Uri.encodeComponent(calendar.id)}',
      query: {
        'from': formatDateTime(from),
        'to': formatDateTime(to),
        if (types != null)
          'types': [
            for (final type in PlannedElementType.values)
              if (types.contains(type)) type.wireName,
          ].join(','),
      },
    );
    return parsePlannedElements(_decode(response, what));
  }

  /// Returns the full detail of the element with ID [id] on platform
  /// [platformId], of [type] or of the type the planner calls [typeName]
  /// (the [PlannedElement.type] or [PlannedElement.typeName],
  /// [PlannedElement.platformId] and [PlannedElement.id] of a listed
  /// element; [getDetail] takes the element itself). Pass one of [type] and
  /// [typeName].
  ///
  /// [typeName] is the planner's name of the type (`planned-lessons`), as
  /// [PlannedElement.typeName] keeps it: it reads an element of any type,
  /// also one this library does not know ([PlannedElementType.other]), from
  /// the three parts a caller kept of it. A type name the planner does not
  /// have is answered with `404`, as an element it does not have.
  ///
  /// The detail holds what the list does not: the info texts, and the
  /// element's labels, attachments and weblinks
  /// ([PlannedElementDetail.labels], [PlannedElementDetail.attachments],
  /// [PlannedElementDetail.weblinks]; the files themselves are not
  /// downloaded). The detail is up to date at once after a change, unlike
  /// the list.
  ///
  /// Throws a [SmartschoolPlannedElementNotFoundError] when the planner has
  /// no such element (`404`), and an [ArgumentError], without sending
  /// anything, when neither or both of [type] and [typeName] are given, for
  /// [PlannedElementType.other] (which has no planner name: pass the
  /// element's [typeName] instead), for a [typeName] that is not of the form
  /// of the planner's type names (`planned-` and words of lowercase letters
  /// and digits joined by hyphens), or for an empty [id].
  Future<PlannedElementDetail> getPlannedElement({
    PlannedElementType? type,
    String? typeName,
    required int platformId,
    required String id,
  }) async {
    if (type == null && typeName == null) {
      throw ArgumentError.value(
        null,
        'type',
        'and typeName are both missing; pass one of them',
      );
    }
    if (type != null && typeName != null) {
      throw ArgumentError.value(
        typeName,
        'typeName',
        'is given together with type; pass one of them',
      );
    }
    if (type != null) {
      final wireName = type.wireName;
      if (wireName == null) {
        throw ArgumentError.value(
          type,
          'type',
          'has no planner name; pass the element\'s typeName instead',
        );
      }
      return _detail(wireName, platformId, id);
    }
    if (!_typeName.hasMatch(typeName!)) {
      throw ArgumentError.value(
        typeName,
        'typeName',
        'is not a planner element type such as planned-lessons',
      );
    }
    return _detail(typeName, platformId, id);
  }

  /// Returns the full detail of [element], an element of a calendar; see
  /// [getPlannedElement]. Works for an element of a type this library does
  /// not know too ([PlannedElementType.other]), as [getPlannedElement] with
  /// its [PlannedElement.typeName] does.
  Future<PlannedElementDetail> getDetail(PlannedElement element) =>
      _detail(element.typeName, element.platformId, element.id);

  // ---------------------------------------------------------------------------
  // Assignment types and workload
  // ---------------------------------------------------------------------------

  /// Returns the school's assignment types (such as `Kleine Overhoring`,
  /// `KO`), in the order the planner gives them: the types a teacher can
  /// choose for an assignment, and the same objects a planned assignment
  /// names as its [PlannedElement.assignmentType].
  ///
  /// Sends `GET /lesson-content/api/v1/assignments/applicable-assignment-types`
  /// as the planner's web client does: the list lives in the lesson-content
  /// API, not in the planner's. The type of the planner's lessons
  /// (`assignmentTypeConfig.customTypes.lesson` in the page config) is not
  /// in it.
  Future<List<PlannerAssignmentType>> getAssignmentTypes() async {
    final response = await _client.getResponse(
      '$_lessonContentPath/assignments/applicable-assignment-types',
    );
    return parseAssignmentTypes(_decode(response, 'the assignment types'));
  }

  /// Returns the assignments of the classes [groupIds] in the period from
  /// [from] to [to], of every teacher, in the planner's order (which is not
  /// by date): the assignments that the planner's workload view
  /// ("werkbelasting") shows for those classes, with their
  /// [PlannedElement.assignmentType] and their teacher
  /// ([PlannedElement.organiserUsers]).
  ///
  /// [groupIds] are class calendar IDs `{platformId}_{groupId}`
  /// ([PlannerCalendar.id] of a class, [PlannerGroup.id]); one request covers
  /// them all. An assignment of several classes comes once, with all its
  /// classes in [PlannedElement.participantGroups], also the classes that
  /// were not asked for. The same assignments are in each class calendar
  /// ([getPlannedElements] with [PlannedElementType.assignment]).
  ///
  /// Sends `POST workload/planned-elements?from=&to=` with
  /// `{"users": [], "groups": groupIds, "courses": []}` as the web client
  /// does: a POST that only reads. [from] and [to] go out as in
  /// [getPlannedElements]. Only assignments were seen in the answer; an
  /// element of another type would be returned as well.
  ///
  /// Throws an [ArgumentError], without sending anything, when [groupIds] is
  /// empty or holds an ID that is not a group ID, or [to] is before [from].
  Future<List<PlannedElement>> getAssignmentsOfGroups({
    required Iterable<String> groupIds,
    required DateTime from,
    required DateTime to,
  }) async {
    final groups = _checkedGroupIds(groupIds);
    _checkPeriod(from, to);
    final response = await _client.postJsonResponse(
      '$_apiPath/workload/planned-elements',
      query: {'from': formatDateTime(from), 'to': formatDateTime(to)},
      data: {
        'users': const <Object>[],
        'groups': groups,
        'courses': const <Object>[],
      },
    );
    return parsePlannedElements(
      _decode(response, 'the assignments of ${groups.join(', ')}'),
    );
  }

  /// Returns the workload of the classes [groupIds] per day of the period
  /// from [from] to [to], as the planner's workload view shows it: for every
  /// day the planner names, a [PlannerGroupWorkload] per class, with the
  /// planner's `weight` and `concurrentWeight` and the class's workload
  /// setting.
  ///
  /// The keys are the days as the planner names them (`2026-10-05`), as local
  /// [DateTime]s at midnight (`DateTime(2026, 10, 5)`), in date order; an
  /// empty map when the planner names no day. The figures are returned as
  /// the planner gives them: see [PlannerGroupWorkload] for what they say
  /// (at the school seen live: nothing, every weight was `0`). The
  /// assignments behind them are read with [getAssignmentsOfGroups].
  ///
  /// Sends `POST workload/schedule?from=&to=` with `{"groups": groupIds}` as
  /// the web client does: a POST that only reads. [from] and [to] go out as
  /// in [getPlannedElements].
  ///
  /// Throws an [ArgumentError], without sending anything, when [groupIds] is
  /// empty or holds an ID that is not a group ID, or [to] is before [from].
  Future<Map<DateTime, List<PlannerGroupWorkload>>> getWorkloadSchedule({
    required Iterable<String> groupIds,
    required DateTime from,
    required DateTime to,
  }) async {
    final groups = _checkedGroupIds(groupIds);
    _checkPeriod(from, to);
    final response = await _client.postJsonResponse(
      '$_apiPath/workload/schedule',
      query: {'from': formatDateTime(from), 'to': formatDateTime(to)},
      data: {'groups': groups},
    );
    return parseWorkloadSchedule(
      _decode(response, 'the workload schedule of ${groups.join(', ')}'),
    );
  }

  /// Returns the workload of the classes [groupIds] for an assignment from
  /// [from] to [to]: a [PlannerGroupWorkload] per class, as the planner
  /// computes it before it saves an assignment (the web client warns when a
  /// limit is passed). The figures are returned as the planner gives them;
  /// see [PlannerGroupWorkload].
  ///
  /// [wholeDay] and [deadline] are the period's flags as an assignment has
  /// them (an assignment is a deadline: `deadline` defaults to `true`).
  ///
  /// Sends `POST workload/calculate` with `{"period": {"dateTimeFrom",
  /// "dateTimeTo", "wholeDay", "deadline"}, "participants": {"users": [],
  /// "groups": groupIds, "groupFilters": {}}}` as the web client does: a
  /// POST that only reads, which saves nothing. [from] and [to] go out as
  /// [formatDateTime] writes them. The web client's `excludePlannedElement`,
  /// which leaves out an assignment that is being moved, is not sent.
  ///
  /// Throws an [ArgumentError], without sending anything, when [groupIds] is
  /// empty or holds an ID that is not a group ID, or [to] is before [from].
  Future<List<PlannerGroupWorkload>> calculateWorkload({
    required Iterable<String> groupIds,
    required DateTime from,
    required DateTime to,
    bool wholeDay = false,
    bool deadline = true,
  }) async {
    final groups = _checkedGroupIds(groupIds);
    _checkPeriod(from, to);
    final response = await _client.postJsonResponse(
      '$_apiPath/workload/calculate',
      data: {
        'period': {
          'dateTimeFrom': formatDateTime(from),
          'dateTimeTo': formatDateTime(to),
          'wholeDay': wholeDay,
          'deadline': deadline,
        },
        'participants': {
          'users': const <Object>[],
          'groups': groups,
          'groupFilters': const <String, Object>{},
        },
      },
    );
    return parseGroupWorkloads(
      _decode(response, 'the workload of ${groups.join(', ')}'),
    );
  }

  // ---------------------------------------------------------------------------
  // Writes: a lesson in a lesson hour of the own planner
  // ---------------------------------------------------------------------------

  /// The icon [planLesson] gives a lesson when the caller names none
  /// (`document_observation`): the icon of the lessons seen live, which the
  /// fill was tried with.
  static const defaultLessonIcon = 'document_observation';

  /// Fills [placeholder], an empty lesson hour (a timetable slot,
  /// [PlannedElementType.placeholder]) of the authenticated user's own
  /// planner, with a new lesson ("lesfiche") named [name], as the planner's
  /// "plan a blank lesson" does. Returns the lesson: a new element of type
  /// [PlannedElementType.lesson], with its own ID, in the slot's period, with
  /// its classes, course and room.
  ///
  /// [publicInfo] is what pupils see, [privateInfo] what they do not (but
  /// colleagues who read the element do: it is not private to the teacher);
  /// both are HTML, `""` (the default) for none, and go out as given. [icon]
  /// is the lesson's icon ([defaultLessonIcon] by default). [name] goes out
  /// without the white space around it. Pupils of the classes see the name
  /// and [publicInfo] as soon as the lesson is planned.
  ///
  /// Before it sends anything, it reads the slot again (its detail, which is
  /// up to date at once, unlike the list) and refuses with a
  /// [SmartschoolPlannerWriteRefusedError]:
  /// - a slot that is not organised by the authenticated user (a class
  ///   calendar also shows colleagues' slots);
  /// - a slot whose capabilities do not allow filling it (`canUserReplace`);
  /// - a slot whose period is no longer the one of [placeholder];
  /// - a slot with participant roles or group filters, which the timetable
  ///   slots seen live never had, and which the service does not know how to
  ///   send on.
  ///
  /// A slot that was filled (or cleared) since [placeholder] was read is gone
  /// under its ID, and reading it again throws a
  /// [SmartschoolPlannedElementNotFoundError]: read the calendar again.
  ///
  /// The lesson gets the slot's organisers, classes, course, period and rooms
  /// as reading the slot again gave them, not as [placeholder] holds them:
  /// `POST planned-placeholders/{platformId}/{id}/replace/planned-lessons/blanco`
  /// with the body the web client sends (tried live, 2026-10-02). The fill is
  /// sent **once**, never again after logging in again: a second one could
  /// plan a second lesson. When the planner's answer is not a lesson with
  /// [name] in the slot's period (or no usable answer comes in), this throws
  /// a [SmartschoolPlannerSaveUnconfirmedError]: read the slot again
  /// ([getDetail] of [placeholder] answers `404` once it was filled) before
  /// trying again. Calling this again is safe in itself: once the fill went
  /// through, reading the slot again fails.
  ///
  /// Throws an [ArgumentError], without sending anything, when [placeholder]
  /// is not a timetable slot, or [name] or [icon] is empty.
  Future<PlannedElementDetail> planLesson({
    required PlannedElement placeholder,
    required String name,
    String publicInfo = '',
    String privateInfo = '',
    String icon = defaultLessonIcon,
  }) async {
    final title = name.trim();
    if (title.isEmpty) {
      throw ArgumentError.value(name, 'name', 'is empty');
    }
    if (icon.trim().isEmpty) {
      throw ArgumentError.value(icon, 'icon', 'is empty');
    }
    return _fillSlot(
      'planLesson',
      placeholder,
      route: 'planned-lessons/blanco',
      content: {
        'name': title,
        'info': '',
        'publicInfo': publicInfo,
        'privateInfo': privateInfo,
        'icon': icon,
      },
      name: title,
    );
  }

  /// Fills [placeholder], an empty lesson hour (a timetable slot,
  /// [PlannedElementType.placeholder]) of the authenticated user's own
  /// planner, with the lesfiche [lessonContentId] of the Lesfiches library
  /// (a [LessonContentItem.id] of `LessonContentService.getItems`), as the
  /// planner's "plan a lesfiche" does. Returns the lesson: a new element of
  /// type [PlannedElementType.lesson], with its own ID, in the slot's period,
  /// with its classes, course and room, **named after the lesfiche** by the
  /// planner. Pupils of the classes see the lesson as soon as it is planned.
  ///
  /// The planner makes the lesson from the lesfiche: in the try live
  /// (2026-10-02) it took the lesfiche's name, labels and goals, and the
  /// lesfiche's (empty) info. From a richer lesfiche it copies the name,
  /// the icon, the public and private info, the goals, and the attachments
  /// and weblinks with their visibility (tried live, 2026-11-01, #224).
  /// Planning **copies** the lesfiche: the lesson has no field that points
  /// back to it, and a later change to the lesfiche does not reach the
  /// lesson (tried live). Planning does not change the lesfiche (the whole
  /// list was the same afterwards), and a hidden lesfiche
  /// ([LessonContentItem.isVisible] `false`) was planned like any other.
  ///
  /// Before it sends anything, it reads the lesfiches again
  /// (`LessonContentService.getItems`, without the course names: one
  /// request) and refuses with a
  /// [SmartschoolPlannerWriteRefusedError] a [lessonContentId] that is not
  /// among them, or that is not a lesson lesfiche
  /// ([LessonContentType.lesson]): an assignment lesfiche is planned as
  /// another element type (an assignment), which this method does not do
  /// ([planAssignment] adds a new assignment, not one from a lesfiche). It
  /// then reads the slot again
  /// and checks it as [planLesson] does (organised by the authenticated user,
  /// `canUserReplace`, the same period, no participant roles or group
  /// filters); a slot that is gone throws a
  /// [SmartschoolPlannedElementNotFoundError]. When the lesfiches cannot be
  /// read, the [SmartschoolLessonContentError] of
  /// `LessonContentService.getItems` is thrown: nothing was sent.
  ///
  /// Sends `POST planned-placeholders/{platformId}/{id}/replace/planned-lessons`
  /// (the route of [planLesson] without `/blanco`) with the slot's organisers,
  /// classes, course, period and rooms as reading the slot again gave them,
  /// the lesfiche's ID as `sourceId` and its icon ([defaultLessonIcon] when
  /// it has none), and no name or info (tried live, 2026-10-02). The fill is
  /// sent **once**, never again after logging in again. When the planner's
  /// answer is not a lesson named as the lesfiche in the slot's period (or no
  /// usable answer comes in), this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: read the slot again
  /// ([getDetail] of [placeholder] answers `404` once it was filled) before
  /// trying again. The lesson is cleared again with [clearLesson].
  ///
  /// Throws an [ArgumentError], without sending anything, when [placeholder]
  /// is not a timetable slot, or [lessonContentId] is empty.
  Future<PlannedElementDetail> planLessonContent({
    required PlannedElement placeholder,
    required String lessonContentId,
  }) async {
    const operation = 'planLessonContent';
    _checkSlot(placeholder);
    final fiche = await _lessonFiche(operation, lessonContentId);
    return _fillSlot(
      operation,
      placeholder,
      route: 'planned-lessons',
      content: _ficheContent(fiche),
      name: fiche.name,
    );
  }

  /// Replaces [lesson], a lesson in the authenticated user's own planner
  /// (one typed in with [planLesson], or planned from another lesfiche), by
  /// the lesfiche [lessonContentId] of the Lesfiches library, as the
  /// planner's "replace" in the detail of a lesson does (#224). Returns the
  /// new lesson: an element of type [PlannedElementType.lesson] with a **new
  /// ID**, in the lesson's period, with its classes, course and room, named
  /// after the lesfiche, with the lesfiche's icon, info, goals, attachments
  /// and weblinks (see [planLessonContent]). The old lesson is gone: its
  /// name, info and goals with it, and the planner answers its detail with
  /// `404`. Pupils of the classes see the new lesson at once.
  ///
  /// There is no lasting link between a lesson and a lesfiche: replacing
  /// copies the lesfiche, as planning it does.
  ///
  /// Before it sends anything, it checks the lesfiche as
  /// [planLessonContent] does (among the user's lesfiches, a lesson one),
  /// then reads the lesson again and refuses with a
  /// [SmartschoolPlannerWriteRefusedError] a lesson that is not organised by
  /// the authenticated user, whose capabilities do not allow replacing it
  /// (`canUserReplace`), that is another kind of element now
  /// ([PlannerWriteRefusalReason.noLongerASlot]), that is no longer in the
  /// period of [lesson], or that has participant roles or group filters. A
  /// lesson that is gone (one replaced or cleared since it was read) throws
  /// a [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-lessons/replace/planned-lessons/{platformId}/{id}`
  /// with the lesson's organisers, classes, course, period and rooms as
  /// reading it again gave them, the lesfiche's ID as `sourceId` and its
  /// icon, as [planLessonContent] sends them (tried live, 2026-11-01: the
  /// planner answered `201` with the new lesson). It is sent **once**, never
  /// again after logging in again. When the answer is not a lesson named as
  /// the lesfiche in the lesson's period (or no usable answer comes in), this
  /// throws a [SmartschoolPlannerSaveUnconfirmedError]: read the lesson
  /// again ([getDetail] of [lesson] answers `404` once it was replaced)
  /// before trying again.
  ///
  /// Throws an [ArgumentError], without sending anything, when [lesson] is
  /// not a [PlannedElementType.lesson] (an empty hour is filled with
  /// [planLessonContent]), or [lessonContentId] is empty.
  Future<PlannedElementDetail> replaceWithLessonContent({
    required PlannedElement lesson,
    required String lessonContentId,
  }) async {
    const operation = 'replaceWithLessonContent';
    if (lesson.type != PlannedElementType.lesson) {
      throw ArgumentError.value(
        lesson,
        'lesson',
        'is a ${lesson.typeName}, not a lesson (planned-lessons); an empty '
            'hour is filled with planLessonContent',
      );
    }
    final fiche = await _lessonFiche(operation, lessonContentId);
    final me = await _ownUserId();
    final current = await _readTarget(operation, lesson, me);
    final what = _describe(current);
    return _write(
      operation,
      path:
          '$_apiPath/planned-lessons/replace/planned-lessons/'
          '${current.platformId}/${Uri.encodeComponent(current.id)}',
      body: {..._slotBody(current), ..._ficheContent(fiche)},
      change: 'the replace of $what',
      retryAfterLogin: false,
      ok: const {200, 201},
      unconfirmed:
          'It may or may not have been replaced: read the lesson again '
          '(getDetail; the planner answers 404 once it was replaced) before '
          'trying again.',
      problemOf: (answer) => _lessonProblem(answer, fiche.name, current.period),
    );
  }

  /// Plans the lesfiche [lessonContentId] of the Lesfiches library into
  /// every hour of [targets] at once, as the planner's copy dialog does
  /// (#224): each target is an empty lesson hour
  /// ([PlannedElementType.placeholder]) or a lesson
  /// ([PlannedElementType.lesson]) of the authenticated user's own planner,
  /// and becomes a new lesson made from the lesfiche, as [planLessonContent]
  /// and [replaceWithLessonContent] make it for one hour. A lesson's old
  /// content is gone. Pupils of the classes see the new lessons at once.
  ///
  /// Returns a [PlannerBulkResult] with one [PlannerBulkOutcome] per target,
  /// in the order of [targets]: the new lesson (its detail, read after the
  /// plan), or, for a target the planner did not plan, its exception as the
  /// planner gave it. A target with an exception is reported, not retried.
  ///
  /// Before it sends anything, it checks the lesfiche as
  /// [planLessonContent] does, then reads every target again and checks it
  /// as [planLessonContent] checks a slot (organised by the authenticated
  /// user, `canUserReplace`, still of its type and in its period, no
  /// participant roles or group filters); the first target that fails a
  /// check refuses the whole call with a
  /// [SmartschoolPlannerWriteRefusedError], and a target that is gone throws
  /// a [SmartschoolPlannedElementNotFoundError]. Nothing is sent then.
  ///
  /// Sends `POST planned-elements/replace-with-lesson-content?waitForRefresh=true`
  /// **once** (never again after logging in again) with
  /// `{"platformId", "sourceId", "sourceType": "lesson", "courses",
  /// "visibility": [], "plannedElements": [{"plannedElementId", "platformId",
  /// "plannedElementType"}, ...]}`: the lesfiche's platform, ID and courses,
  /// the planner's own type of a lesson lesfiche (`lesson`; the Lesfiches
  /// module's `lessons` is answered with `400`), the visibility of the copy
  /// dialog's "publish now", and the targets as read again (tried live,
  /// 2026-11-01). The planner answers with a short element per planned
  /// target and its `exceptions` (an empty list, or an object keyed by
  /// `{platformId}_{id}` of the targets it did not plan); the call then
  /// reads the detail of each new lesson. When the answer is unusable, does
  /// not account for every target, or holds an element that is not a lesson
  /// named as the lesfiche in the hour of a target, or when a new lesson
  /// cannot be read, this throws a [SmartschoolPlannerSaveUnconfirmedError]:
  /// read the targets again (their [getDetail] answers `404` once they were
  /// replaced) before trying again.
  ///
  /// Throws an [ArgumentError], without sending anything, when [targets] is
  /// empty, holds an element that is neither an empty lesson hour nor a
  /// lesson, or holds one element twice, or when [lessonContentId] is empty.
  Future<PlannerBulkResult> planLessonContentInto({
    required String lessonContentId,
    required List<PlannedElement> targets,
  }) async {
    const operation = 'planLessonContentInto';
    if (targets.isEmpty) {
      throw ArgumentError.value(targets, 'targets', 'is empty');
    }
    final seen = <String>{};
    for (final target in targets) {
      if (target.type != PlannedElementType.placeholder &&
          target.type != PlannedElementType.lesson) {
        throw ArgumentError.value(
          targets,
          'targets',
          'holds ${target.typeName} ${target.id}, which is neither an empty '
              'lesson hour (planned-placeholders) nor a lesson '
              '(planned-lessons)',
        );
      }
      if (!seen.add(_targetKey(target))) {
        throw ArgumentError.value(
          targets,
          'targets',
          'holds ${target.typeName} ${target.id} twice',
        );
      }
    }
    final fiche = await _lessonFiche(operation, lessonContentId);
    final me = await _ownUserId();
    final current = [
      for (final target in targets) await _readTarget(operation, target, me),
    ];

    const unconfirmed =
        'Some or all of the targets may have been planned: read them again '
        '(getDetail; the planner answers 404 for a target that was '
        'replaced) before trying again.';
    final change =
        'the plan of lesfiche ${fiche.id} into ${current.length} '
        '${current.length == 1 ? 'hour' : 'hours'}';
    final response = await _send(
      operation,
      path: '$_apiPath/planned-elements/replace-with-lesson-content',
      query: const {'waitForRefresh': 'true'},
      body: {
        'platformId': fiche.platformId,
        'sourceId': fiche.id,
        'sourceType': 'lesson',
        'courses': [
          for (final course in fiche.courses)
            {'platformId': course.platformId, 'id': course.id},
        ],
        'visibility': const <Object>[],
        'plannedElements': [
          for (final target in current)
            {
              'plannedElementId': target.id,
              'platformId': target.platformId,
              'plannedElementType': target.typeName,
            },
        ],
      },
      change: change,
      retryAfterLogin: false,
      unconfirmed: unconfirmed,
    );
    Never unconfirmedBy(String problem, {Object? cause}) =>
        throw SmartschoolPlannerSaveUnconfirmedError(
          '$operation: $change was sent, but $problem. $unconfirmed',
          statusCode: response.statusCode,
          cause: cause,
        );

    final ({List<Map<String, dynamic>> planned, Map<String, Object?> failed})
    answer;
    final Map<String, dynamic> raw;
    try {
      final json = _decode(response, change);
      answer = parseBulkAnswer(json);
      raw = Map.unmodifiable(json as Map<String, dynamic>);
    } on SmartschoolPlannerError catch (e) {
      unconfirmedBy(
        'the planner\'s answer cannot be used (${e.message})',
        cause: e,
      );
    }

    // The targets the planner did not plan, by their key.
    final exceptions = <int, Object?>{};
    for (final MapEntry(:key, :value) in answer.failed.entries) {
      final index = current.indexWhere(
        (target) => _targetKey(target) == key.toLowerCase(),
      );
      if (index < 0) {
        unconfirmedBy(
          'the planner gave an exception for "$key", none of the targets',
        );
      }
      exceptions[index] = value;
    }
    final open = [
      for (var i = 0; i < current.length; i++)
        if (!exceptions.containsKey(i)) i,
    ];
    if (answer.planned.length != open.length) {
      unconfirmedBy(
        'the planner answered with ${answer.planned.length} planned '
        '${answer.planned.length == 1 ? 'element' : 'elements'} and '
        '${exceptions.length} ${exceptions.length == 1 ? 'exception' : 'exceptions'} '
        'for ${current.length} targets',
      );
    }

    // Each new lesson, read in full, in the hour of a target not yet taken.
    final lessons = <int, PlannedElementDetail>{};
    for (final element in answer.planned) {
      final id = element['id'];
      if (id is! String || id.trim().isEmpty) {
        unconfirmedBy('the planner gave a planned element without its id');
      }
      final typeName = element['plannedElementType'];
      if (typeName != null && typeName != _lessonType) {
        unconfirmedBy(
          'the planner answered with a $typeName instead of a lesson',
        );
      }
      final platformId = switch (element['platformId']) {
        int value => value,
        _ => fiche.platformId,
      };
      final PlannedElementDetail lesson;
      try {
        lesson = await _detail(_lessonType, platformId, id);
      } on SmartschoolPlannerError catch (e) {
        unconfirmedBy(
          'reading the new lesson $id failed (${e.message})',
          cause: e,
        );
      }
      final index = open.firstWhere(
        (i) =>
            !lessons.containsKey(i) &&
            _samePeriod(lesson.period, current[i].period),
        orElse: () => -1,
      );
      if (index < 0) {
        unconfirmedBy(
          'the new lesson $id is in none of the hours of the targets '
          '(${lesson.period.from} - ${lesson.period.to})',
        );
      }
      final problem = _lessonProblem(lesson, fiche.name, current[index].period);
      if (problem != null) unconfirmedBy('the planner made $problem');
      lessons[index] = lesson;
    }

    return PlannerBulkResult(
      outcomes: List.unmodifiable([
        for (var i = 0; i < current.length; i++)
          PlannerBulkOutcome(
            target: current[i],
            lesson: lessons[i],
            exception: exceptions[i],
          ),
      ]),
      raw: raw,
    );
  }

  /// Saves [lesson], a lesson of the authenticated user's own planner (one
  /// typed in with [planLesson], say), as a new lesfiche in the Lesfiches
  /// library, as the planner's "Opslaan in Lesfiches" does (#225). Returns
  /// the new lesfiche as `LessonContentService.getDetailById` reads it: a
  /// lesson lesfiche ([LessonContentType.lesson]) named [name], with the
  /// lesson's icon, public and private info and goals (tried live,
  /// 2026-11-01). Whether the lesson's attachments, weblinks and labels are
  /// copied too was not seen. The lesfiche is the teacher's own; it can then
  /// be planned into other hours ([planLessonContent],
  /// [replaceWithLessonContent], [planLessonContentInto]), and is moved to
  /// the module's trash with `LessonContentService.trash`.
  ///
  /// The lesson itself is left as it is (its name, info, goals,
  /// attachments, weblinks, labels and icon were the same before and after,
  /// tried live), and keeps no link to the lesfiche.
  ///
  /// [name] is the lesfiche's name, sent without the white space around it;
  /// `null` (the default) takes the lesson's name as reading it again gives
  /// it. The module keeps two lesfiches of one name (#129): a name that is
  /// taken makes another lesfiche of that name.
  ///
  /// Before it sends anything, it reads the lesson again (its detail) and
  /// refuses with a [SmartschoolPlannerWriteRefusedError] a lesson that is
  /// not organised by the authenticated user
  /// ([PlannerWriteRefusalReason.notOwn]), or whose capabilities do not
  /// allow saving it (`canUserSaveInSourceModule`,
  /// [PlannerWriteRefusalReason.notAllowed]); a lesson that is gone throws a
  /// [SmartschoolPlannedElementNotFoundError]. It then reads the lesfiches
  /// (`LessonContentService.getItems`, without the course names: one
  /// request); when they cannot be read, the [SmartschoolLessonContentError]
  /// of `getItems` is thrown: nothing was sent.
  ///
  /// Sends `POST planned-lessons/{platformId}/{id}/save-in-source-module`
  /// with `{"newName": name}` (as the lesson's own save in the planner's web
  /// client does: no `sourceId`), **once**: never again after logging in
  /// again, since a second send makes a second lesfiche. The planner answers
  /// `{}` (tried live): the answer does not name the new lesfiche, so the
  /// call reads the lesfiches again and takes the one lesson lesfiche named
  /// [name] that was not there before. When there is none, or more than one,
  /// or the lesfiches or the new lesfiche's detail cannot be read, this
  /// throws a [SmartschoolPlannerSaveUnconfirmedError]: look in the
  /// lesfiches (`LessonContentService.getItems`) before trying again, or the
  /// lesson ends up in the library twice.
  ///
  /// Throws an [ArgumentError], without sending anything, when [lesson] is
  /// not a [PlannedElementType.lesson] (an assignment was not tried), or
  /// [name] is empty; and, after reading the lesson again but before
  /// sending, when [name] is `null` and the lesson has no name.
  Future<LessonContentDetail> saveAsLessonContent(
    PlannedElement lesson, {
    String? name,
  }) async {
    const operation = 'saveAsLessonContent';
    if (lesson.type != PlannedElementType.lesson) {
      throw ArgumentError.value(
        lesson,
        'lesson',
        'is a ${lesson.typeName}, not a lesson (planned-lessons); the save '
            'of another kind of element was not tried',
      );
    }
    if (name != null && name.trim().isEmpty) {
      throw ArgumentError.value(name, 'name', 'is empty');
    }
    final me = await _ownUserId();
    final current = await _detail(
      lesson.typeName,
      lesson.platformId,
      lesson.id,
    );
    final what = _describe(current);
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const [
      'canUserSaveInSourceModule',
    ]);
    final title = (name ?? current.name ?? '').trim();
    if (title.isEmpty) {
      throw ArgumentError.value(
        name,
        'name',
        'is null and $what has no name: give the lesfiche one',
      );
    }

    final library = LessonContentService(_client);
    final before = {
      for (final item in await library.getItems(withCourseNames: false))
        item.id.toLowerCase(),
    };

    final change = 'the save of $what as lesfiche "$title"';
    const unconfirmed =
        'A lesfiche may or may not have been made: look in the lesfiches '
        '(LessonContentService.getItems) before trying again, or the lesson '
        'ends up in the library twice.';
    final response = await _send(
      operation,
      path:
          '$_apiPath/${Uri.encodeComponent(current.typeName)}/'
          '${current.platformId}/${Uri.encodeComponent(current.id)}/'
          'save-in-source-module',
      body: {'newName': title},
      change: change,
      retryAfterLogin: false,
      unconfirmed: unconfirmed,
    );
    final status = response.statusCode;
    final answered = status == 200
        ? 'answered'
        : 'answered with HTTP $status (${_preview(response.data ?? '')})';
    Never unconfirmedBy(String problem, {Object? cause}) =>
        throw SmartschoolPlannerSaveUnconfirmedError(
          '$operation: $change was sent and $answered, but $problem. '
          '$unconfirmed',
          statusCode: status,
          cause: cause,
        );

    // The answer (`{}`) does not name the lesfiche: the list does.
    final List<LessonContentItem> after;
    try {
      after = await library.getItems(withCourseNames: false);
    } on Exception catch (e) {
      unconfirmedBy('reading the lesfiches again failed ($e)', cause: e);
    }
    final added = [
      for (final item in after)
        if (!before.contains(item.id.toLowerCase())) item,
    ];
    final made = [
      for (final item in added)
        if (item.type == LessonContentType.lesson && item.name.trim() == title)
          item,
    ];
    if (made.length != 1) {
      unconfirmedBy(
        made.isEmpty
            ? 'the lesfiches hold no new lesson lesfiche of that name '
                  '(${added.length} new '
                  '${added.length == 1 ? 'lesfiche' : 'lesfiches'})'
            : 'the lesfiches hold ${made.length} new lesson lesfiches of '
                  'that name (${[for (final item in made) item.id].join(', ')})',
      );
    }
    try {
      return await library.getDetail(made.single);
    } on Exception catch (e) {
      unconfirmedBy(
        'reading the detail of lesfiche ${made.single.id}, which is new '
        'and of that name, failed ($e)',
        cause: e,
      );
    }
  }

  /// Renames [element], an element of the authenticated user's own planner
  /// (a lesson, an assignment, an appointment or a to-do), to [newName],
  /// which goes out without the white space around it. Returns the element
  /// as the planner holds it after the change.
  ///
  /// Sends `POST {plannedElementType}/{platformId}/{id}/rename` with
  /// `{"newName": newName}` (tried live on a lesson and on an assignment,
  /// 2026-10-02, and on an appointment and a to-do, 2026-12-08). See
  /// [changePublicInfo]
  /// for the checks before it, and for what this throws.
  ///
  /// Throws an [ArgumentError], without sending anything, when [newName] is
  /// empty.
  Future<PlannedElementDetail> renameElement(
    PlannedElement element,
    String newName,
  ) {
    final name = newName.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(newName, 'newName', 'is empty');
    }
    return _edit(
      'renameElement',
      element,
      action: 'rename',
      capability: 'canUserRename',
      field: 'name',
      body: {'newName': name},
      valueOf: (detail) => (detail.name ?? '').trim(),
      value: name,
    );
  }

  /// Sets the info that pupils see of [element], an element of the
  /// authenticated user's own planner (a lesson; an assignment the same
  /// way, at its own route), to [newInfo] (HTML, sent as given; `""` empties
  /// it). Returns the element as the planner holds it after the change.
  ///
  /// An appointment ([PlannedElementType.meeting], [planMeeting]) has no
  /// pupils: its public info is the one info its form shows, which those
  /// who see the appointment read. The planner sets its
  /// [PlannedElementDetail.info] to the same value (seen live, 2026-12-08),
  /// and gives it no private info. A to-do ([PlannedElementType.toDo],
  /// [addToDo]) has its public info only: no [PlannedElementDetail.info] and
  /// no private info (seen live, 2026-12-08).
  ///
  /// Before it sends anything, it reads the element again (its detail) and
  /// refuses with a [SmartschoolPlannerWriteRefusedError] an element that is
  /// not organised by the authenticated user (a class calendar also shows
  /// colleagues' elements), or whose capabilities do not allow the change
  /// (`canUserEdit` and `canUserChangePublicInfo`; for [renameElement]
  /// `canUserRename`, for [changePrivateInfo] `canUserChangePrivateInfo`,
  /// which an appointment and a to-do do not have). It refuses an
  /// appointment that reaches others or repeats as [rescheduleMeeting] does
  /// ([PlannerWriteRefusalReason.sharedMeeting],
  /// [PlannerWriteRefusalReason.recurring]). An element that is gone throws
  /// a [SmartschoolPlannedElementNotFoundError]. When the element already
  /// has that value, it sends nothing and returns the element as read.
  ///
  /// Sends `POST {plannedElementType}/{platformId}/{id}/change-public-info`
  /// with `{"newInfo": newInfo}` (tried live on a lesson, 2026-10-02, and on
  /// an appointment and a to-do, 2026-12-08). The
  /// change sets a value, so sending it again does not change the outcome:
  /// it is retried once after logging in again, as a read is. When the
  /// planner's answer is not the element with that value (or no usable
  /// answer comes in), this throws a [SmartschoolPlannerSaveUnconfirmedError]:
  /// read the element again before trying again.
  ///
  /// The planner keeps an info in its own form, which need not be [newInfo]
  /// character for character: it answers `&quot;`, `&#39;` and `&eacute;`
  /// as `"`, `'` and `é`, and keeps `&amp;`, `&lt;` and `&gt;` (seen live,
  /// 2026-10-27). So an info is compared as HTML, in the check before the
  /// write and in the answer (#155): the same text and markup, with its
  /// character references decoded, is the same value (`&quot;` and `"`,
  /// `&#233;` and `é`, `<BR/>` and `<br>`), and the element returned holds
  /// the info in the planner's form. That comparison is [sameInfo]: compare
  /// with it to tell whether the edit has anything to send (#250). A name
  /// ([renameElement]) is compared as it is.
  Future<PlannedElementDetail> changePublicInfo(
    PlannedElement element,
    String newInfo,
  ) => _edit(
    'changePublicInfo',
    element,
    action: 'change-public-info',
    capability: 'canUserChangePublicInfo',
    field: 'publicInfo',
    body: {'newInfo': newInfo},
    valueOf: (detail) => detail.publicInfo,
    value: newInfo,
    same: sameInfo,
  );

  /// Sets the info that pupils do not see of [element], an element of the
  /// authenticated user's own planner, to [newInfo] (HTML, sent as given;
  /// `""` empties it). Returns the element as the planner holds it after the
  /// change; its [PlannedElementDetail.info] follows (seen live).
  ///
  /// This info is **not private to the teacher**: colleagues who can read
  /// the element (in the calendar of one of its classes, for instance) see
  /// it too.
  ///
  /// Sends `POST {plannedElementType}/{platformId}/{id}/change-private-info`
  /// with `{"newInfo": newInfo}` (tried live on a lesson, 2026-10-02), after
  /// the checks of [changePublicInfo] with `canUserChangePrivateInfo`; it
  /// throws what [changePublicInfo] throws. The info is compared as there,
  /// with [sameInfo].
  Future<PlannedElementDetail> changePrivateInfo(
    PlannedElement element,
    String newInfo,
  ) => _edit(
    'changePrivateInfo',
    element,
    action: 'change-private-info',
    capability: 'canUserChangePrivateInfo',
    field: 'privateInfo',
    body: {'newInfo': newInfo},
    valueOf: (detail) => detail.privateInfo,
    value: newInfo,
    same: sameInfo,
  );

  /// Sets the learning goals of [lesson], a lesson of the authenticated
  /// user's own planner, to [goals] (empty clears them), and returns the
  /// lesson as the planner holds it after the change (#226). Meant for a
  /// lesson filled in by hand ([planLesson]); a lesson planned from a
  /// lesfiche gets the lesfiche's goals, and can be changed the same way.
  ///
  /// The list replaces the goals the lesson had, as in the planner's web
  /// client, which sends the whole selection every time: to add a goal, send
  /// [PlannedElementDetail.goals] with it (`[...?detail.goals, goal]`). A
  /// goal of `GoalService.getCurriculum` gives its reference with
  /// [SelectableGoal.ref]; `GoalService.resolve` names the goals of the
  /// answer. Pupils see a lesson's goals.
  ///
  /// Before it sends anything, it reads the lesson again (its detail) and
  /// refuses with a [SmartschoolPlannerWriteRefusedError] a lesson that is
  /// not organised by the authenticated user
  /// ([PlannerWriteRefusalReason.notOwn]), or whose capabilities do not
  /// allow the change (`canUserEdit` and `canUserChangeGoals`,
  /// [PlannerWriteRefusalReason.notAllowed]); a lesson that is gone throws a
  /// [SmartschoolPlannedElementNotFoundError]. When the lesson already has
  /// exactly these goals (in any order), it sends nothing and returns the
  /// lesson as read.
  ///
  /// Sends `POST planned-lessons/{platformId}/{id}/change-goals` with
  /// `{"goals": [{id, goalId, leerplanId, type}]}` (`goalId` the same as
  /// `id`, [LearningGoalRef.toWire]; the key is `goals` here, `newGoals` in
  /// the Lesfiches module), which the planner answers with `200` and the
  /// whole lesson (tried live, 2026-11-01, with a goal of a school
  /// mini-database on a lesson filled in by hand). A goal given twice is
  /// sent once. The change sets a value, so it is retried once after logging
  /// in again, as a read is. When the answer is not the lesson with exactly
  /// the goals sent (or no usable answer comes in), this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: read the lesson again before
  /// trying again. The planner, like the Lesfiches module, is not known to
  /// check that a goal exists: name the goals with `GoalService.resolve`
  /// when that matters.
  ///
  /// Throws an [ArgumentError], without sending anything, when [lesson] is
  /// not a [PlannedElementType.lesson] (the goals of an assignment were not
  /// tried), or for a goal whose `id` is not a UUID, with an empty
  /// `leerplanId` or `type` (or white space around one), or with the `id` of
  /// another goal of the list in another curriculum or of another type.
  Future<PlannedElementDetail> changeGoals(
    PlannedElement lesson,
    Iterable<LearningGoalRef> goals,
  ) async {
    const operation = 'changeGoals';
    if (lesson.type != PlannedElementType.lesson) {
      throw ArgumentError.value(
        lesson,
        'lesson',
        'is a ${lesson.typeName}, not a lesson (planned-lessons); the goals '
            'of another kind of element were not tried',
      );
    }
    final newGoals = GoalRefs.checked(goals);
    final me = await _ownUserId();
    final current = await _detail(
      lesson.typeName,
      lesson.platformId,
      lesson.id,
    );
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const [
      'canUserEdit',
      'canUserChangeGoals',
    ]);
    final held = current.goals;
    if (held != null && GoalRefs.same(held, newGoals)) return current;
    final what = _describe(current);
    return _write(
      operation,
      path:
          '$_apiPath/${Uri.encodeComponent(current.typeName)}/'
          '${current.platformId}/${Uri.encodeComponent(current.id)}/'
          'change-goals',
      body: {
        'goals': [for (final goal in newGoals) goal.toWire()],
      },
      change:
          'the change of the goals of $what to '
          '${GoalRefs.describe(newGoals)}',
      retryAfterLogin: true,
      unconfirmed:
          'They may or may not have been changed: read the lesson again '
          '(getDetail) before trying again.',
      problemOf: (answer) {
        if (answer.id.toLowerCase() != current.id.toLowerCase()) {
          return 'element ${answer.id}';
        }
        final answered = answer.goals;
        if (answered == null) return 'no goals';
        if (!GoalRefs.same(answered, newGoals)) {
          return 'the goals ${GoalRefs.describe(answered)}';
        }
        return null;
      },
    );
  }

  /// Clears [lesson], a lesson in a lesson hour of the authenticated user's
  /// own planner: the hour is an empty timetable slot again, as the
  /// planner's "delete and keep the placeholder" does. Returns that slot
  /// ([PlannedElementType.placeholder]), with the same period, classes,
  /// course and room, but a **new ID**. The lesson, its name and its info
  /// are gone: the planner answers its detail with `404`.
  ///
  /// Before it sends anything, it reads the lesson again (its detail) and
  /// refuses with a [SmartschoolPlannerWriteRefusedError]:
  /// - a lesson that is not organised by the authenticated user (a class
  ///   calendar also shows colleagues' lessons);
  /// - a lesson whose capabilities do not allow editing it (`canUserEdit`, as
  ///   the web client requires for this action);
  /// - a lesson that the planner lets the user trash or delete
  ///   (`canUserTrash`, `canUserDelete`): the lessons in a timetable hour seen
  ///   live allowed neither, clearing being the planner's way to remove them.
  ///   The clear of a lesson outside the timetable was not tried, so the
  ///   service does not send it.
  ///
  /// A lesson that is gone throws a [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-elements/clear` with `{"type": "planned-lessons",
  /// "elementId": id, "elementPlatformId": platformId}` (tried live,
  /// 2026-10-02), **once**: never again after logging in again. When the
  /// planner's answer is not a timetable slot of the authenticated user in
  /// the lesson's period (or no usable answer comes in), this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: read the lesson again
  /// ([getDetail] answers `404` once it was cleared) before trying again.
  ///
  /// After the clear, [getPlannedElements] may show the lesson for a few
  /// seconds more; the detail is up to date at once.
  ///
  /// Throws an [ArgumentError], without sending anything, when [lesson] is not
  /// a [PlannedElementType.lesson].
  Future<PlannedElementDetail> clearLesson(PlannedElement lesson) async {
    const operation = 'clearLesson';
    if (lesson.type != PlannedElementType.lesson) {
      throw ArgumentError.value(
        lesson,
        'lesson',
        'is a ${lesson.typeName}, not a lesson (planned-lessons)',
      );
    }
    final me = await _ownUserId();
    final current = await _detail(
      lesson.typeName,
      lesson.platformId,
      lesson.id,
    );
    final what = _describe(current);
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const ['canUserEdit']);
    final removable = [
      for (final flag in const ['canUserTrash', 'canUserDelete'])
        if (current.capabilities.can(flag)) flag,
    ];
    if (removable.isNotEmpty) {
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: the planner lets you trash or delete $what '
        '(${removable.first}), so it is not a lesson in a timetable hour as '
        'the service knows them, which only clearing removes. Nothing was '
        'sent.',
        reason: PlannerWriteRefusalReason.trashable,
        element: current,
        capabilityFlags: List.unmodifiable(removable),
      );
    }
    return _write(
      operation,
      path: '$_apiPath/planned-elements/clear',
      body: {
        'type': current.typeName,
        'elementId': current.id,
        'elementPlatformId': current.platformId,
      },
      change: 'the clear of $what',
      retryAfterLogin: false,
      unconfirmed:
          'It may or may not have been cleared: read the lesson again '
          '(getDetail; the planner answers 404 once it was cleared) before '
          'trying again.',
      problemOf: (answer) {
        if (answer.type != PlannedElementType.placeholder) {
          return 'a ${answer.typeName} instead of a timetable slot';
        }
        if (!_samePeriod(answer.period, current.period)) {
          return 'a slot in another period (${answer.period.from} - '
              '${answer.period.to})';
        }
        if (!_organisedBy(answer, me)) {
          return 'a slot that is not organised by $me';
        }
        return null;
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Writes: an assignment in the own planner
  // ---------------------------------------------------------------------------

  /// The icon [planAssignment] gives an assignment when the caller names
  /// none (`flags_red_yellow`): the icon of the assignments seen live, which
  /// the create was tried with. The planner requires an icon for an
  /// assignment (it answers the create without one with `400`).
  static const defaultAssignmentIcon = 'flags_red_yellow';

  /// Adds an assignment ("opdracht": a test, a task, something to bring
  /// along) to the authenticated user's own planner, for the classes
  /// [groupIds], as the planner's "new assignment" does. Returns the
  /// assignment: a new element of type [PlannedElementType.assignment],
  /// organised by the authenticated user, of [type], due at [due].
  ///
  /// **Pupils of the classes see the assignment at once**: the planner makes
  /// it visible from the moment it is created (its
  /// [PlannedElementDetail.visibleFrom]), with its name and [publicInfo].
  /// It is not announced
  /// ([PlannedElementDetail.isAnnounced] `false`); the planner's "announce"
  /// is not used.
  ///
  /// An assignment is not tied to a lesson hour: it is a deadline. [due] is
  /// the moment it is due (usually the start of a lesson hour, the
  /// [PlannerPeriod.from] of a timetable slot), [until] the end of its
  /// period (the end of that hour); both go out as [formatDateTime] writes
  /// them. In the class calendar it shows next to the timetable slot of that
  /// hour, which stays as it is.
  ///
  /// - [groupIds] are class IDs `{platformId}_{groupId}` (a class calendar's
  ///   [PlannerCalendar.id], a [PlannerGroup.id] of a slot), each sent once;
  /// - [course] is the course the assignment is about, such as one of the
  ///   [PlannedElement.courses] of a timetable slot;
  /// - [type] is one of the school's assignment types ([getAssignmentTypes]);
  /// - [name] goes out without the white space around it;
  /// - [publicInfo] is what pupils see, [privateInfo] what they do not (but
  ///   colleagues who read the assignment do: it is not private to the
  ///   teacher); both are HTML, `""` (the default) for none, and go out as
  ///   given;
  /// - [icon] is the assignment's icon ([defaultAssignmentIcon] by default);
  /// - [locations] are its rooms (none by default), such as the
  ///   [PlannedElement.locations] of a timetable slot.
  ///
  /// Before it sends anything, it reads the school's assignment types again
  /// ([getAssignmentTypes]) and refuses with a
  /// [SmartschoolPlannerWriteRefusedError] a [type] whose ID is not among
  /// them; the error carries the types it read as its
  /// [SmartschoolPlannerWriteRefusedError.assignmentTypes] (#119). When the
  /// types cannot be read, the [SmartschoolPlannerError] of
  /// [getAssignmentTypes] is thrown: nothing was sent either.
  ///
  /// Sends `POST planned-assignments/blanco?waitForRefresh=true` with the
  /// body the web client sends (tried live, 2026-10-02: the planner answered
  /// `201` with the assignment, and the class calendar showed it at once):
  /// the authenticated user as the only organiser, the classes as
  /// participants, the course, the period with `deadline` `true` and
  /// `dateTime` set to [due], the name, an empty `info`, the info texts, the
  /// type's ID as `assignmentType`, the icon and the locations. The create
  /// is sent **once**, never again after logging in again: a second one
  /// would add a second assignment. When the planner's answer is not an
  /// assignment of the authenticated user with [name] and [type], due at
  /// [due] (or no usable answer comes in), this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: look for the assignment in
  /// the calendar of one of its classes ([getPlannedElements] with
  /// [PlannedElementType.assignment], or [getAssignmentsOfGroups]) before
  /// trying again; **calling this again adds another assignment** when the
  /// first one was made.
  ///
  /// The assignment is changed with [renameElement], [changePublicInfo] and
  /// [changePrivateInfo], and moved to the planner's trash with
  /// [trashAssignment]. Rescheduling it, changing its type, classes or
  /// visibility, announcing it, hand-in folders, a linked Skore evaluation,
  /// attachments and the planning of an assignment lesfiche are not
  /// covered.
  ///
  /// Throws an [ArgumentError], without sending anything, when [groupIds] is
  /// empty or holds an ID that is not a group ID, [name] or [icon] is empty,
  /// [course] or [type] has an empty ID, or [until] is before [due].
  Future<PlannedElementDetail> planAssignment({
    required Iterable<String> groupIds,
    required PlannerCourse course,
    required PlannerAssignmentType type,
    required String name,
    required DateTime due,
    required DateTime until,
    String publicInfo = '',
    String privateInfo = '',
    String icon = defaultAssignmentIcon,
    Iterable<PlannerLocation> locations = const [],
  }) async {
    const operation = 'planAssignment';
    final groups = _checkedGroupIds(groupIds);
    final title = name.trim();
    if (title.isEmpty) {
      throw ArgumentError.value(name, 'name', 'is empty');
    }
    if (icon.trim().isEmpty) {
      throw ArgumentError.value(icon, 'icon', 'is empty');
    }
    if (course.id.trim().isEmpty) {
      throw ArgumentError.value(course, 'course', 'has an empty ID');
    }
    if (type.id.trim().isEmpty) {
      throw ArgumentError.value(type, 'type', 'has an empty ID');
    }
    if (until.isBefore(due)) {
      throw ArgumentError.value(until, 'until', 'is before due ($due)');
    }
    final me = await _ownUserId();
    final types = await getAssignmentTypes();
    final known = types
        .where((known) => known.id.toLowerCase() == type.id.toLowerCase())
        .firstOrNull;
    if (known == null) {
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: assignment type ${type.id} "${type.name}" is not one of '
        'the school\'s ${types.length} assignment types '
        '(getAssignmentTypes). Nothing was sent.',
        reason: PlannerWriteRefusalReason.unknownAssignmentType,
        assignmentTypes: List.unmodifiable(types),
      );
    }
    final dueAt = formatDateTime(due);
    final what =
        'assignment "$title" (${known.name}) for ${groups.join(', ')}, due '
        '$dueAt';
    return _write(
      operation,
      path: '$_apiPath/planned-assignments/blanco',
      query: const {'waitForRefresh': 'true'},
      ok: const {200, 201},
      body: {
        'organisers': {
          'users': [me],
          'groups': const <Object>[],
        },
        'participants': {
          'groups': groups,
          'users': const <Object>[],
          'userRoles': const <Object>[],
        },
        'courses': [
          {'platformId': course.platformId, 'id': course.id},
        ],
        'period': {
          'dateTimeFrom': dueAt,
          'dateTimeTo': formatDateTime(until),
          'wholeDay': false,
          'deadline': true,
          'dateTime': dueAt,
        },
        'name': title,
        'info': '',
        'publicInfo': publicInfo,
        'privateInfo': privateInfo,
        'assignmentType': known.id,
        'icon': icon,
        'locations': [
          for (final location in locations) _locationBody(location),
        ],
      },
      change: 'the creation of $what',
      retryAfterLogin: false,
      unconfirmed:
          'It may or may not have been made: look for it in the calendar of '
          'one of its classes (getPlannedElements with '
          'PlannedElementType.assignment) before trying again; trying again '
          'adds another assignment if it was made.',
      problemOf: (answer) {
        if (answer.type != PlannedElementType.assignment) {
          return 'a ${answer.typeName} instead of an assignment';
        }
        if ((answer.name ?? '').trim() != title) {
          return 'an assignment named "${answer.name ?? ''}" instead of '
              '"$title"';
        }
        final answerType = answer.assignmentType;
        if (answerType == null ||
            answerType.id.toLowerCase() != known.id.toLowerCase()) {
          return 'an assignment of type ${answerType?.id} '
              '"${answerType?.name ?? ''}" instead of ${known.id}';
        }
        if (!answer.period.deadline) {
          return 'an assignment that is not a deadline';
        }
        if (!answer.period.from.isAtSameMomentAs(due)) {
          return 'an assignment due at ${answer.period.from}';
        }
        if (!_organisedBy(answer, me)) {
          return 'an assignment that is not organised by $me';
        }
        return null;
      },
    );
  }

  /// Moves [assignment], an assignment of the authenticated user's own
  /// planner, to the planner's trash, as the planner's "delete" of one
  /// assignment does. Afterwards the planner answers its detail with `404`
  /// and the class calendars no longer show it; pupils no longer see it.
  ///
  /// The planner keeps what is in its trash for 30 days (as its page
  /// configuration says, `daysTrashedSaved`), and its web client can restore
  /// it from there (`.../trash/restore`); the service does neither read nor
  /// restore the trash (the restore was not tried), nor empty it.
  ///
  /// Before it sends anything, it reads the assignment again (its detail)
  /// and refuses with a [SmartschoolPlannerWriteRefusedError]:
  /// - an assignment that is not organised by the authenticated user (a
  ///   class calendar also shows colleagues' assignments);
  /// - an assignment the planner does not let the user trash
  ///   (`canUserTrash`, which the web client's delete requires);
  /// - an assignment with a linked Skore evaluation
  ///   ([PlannedElementDetail.hasLinkedEvaluation]): the trash of one was not
  ///   tried.
  ///
  /// An assignment that is gone (also one that was trashed already) throws a
  /// [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-assignments/{platformId}/{id}/trash` without a body
  /// (tried live, 2026-10-02: the planner answered `200` with `[]`),
  /// **once**: never again after logging in again. It then reads the
  /// assignment's detail again, which is up to date at once, and returns
  /// when the planner answers it with `404`. When the planner's answer to
  /// the trash is not a list with status `200`, the detail is still there,
  /// or it cannot be read, this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: read the assignment again
  /// ([getDetail]; `404` once it was trashed) before trying again.
  ///
  /// The service never sends the planner's `DELETE` of an element (which
  /// deletes it for good, without the trash) or its trash of several
  /// elements or of a whole period.
  ///
  /// Throws an [ArgumentError], without sending anything, when [assignment]
  /// is not a [PlannedElementType.assignment].
  Future<void> trashAssignment(PlannedElement assignment) async {
    const operation = 'trashAssignment';
    if (assignment.type != PlannedElementType.assignment) {
      throw ArgumentError.value(
        assignment,
        'assignment',
        'is a ${assignment.typeName}, not an assignment (planned-assignments)',
      );
    }
    final me = await _ownUserId();
    final current = await _detail(
      assignment.typeName,
      assignment.platformId,
      assignment.id,
    );
    final what = _describe(current);
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const ['canUserTrash']);
    if (current.hasLinkedEvaluation ?? false) {
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: $what has a linked Skore evaluation '
        '(hasLinkedEvaluation); the trash of such an assignment was not '
        'tried, so the service does not send it. Nothing was sent.',
        reason: PlannerWriteRefusalReason.linkedEvaluation,
        element: current,
      );
    }

    await _trash(operation, current, kind: 'assignment');
  }

  // ---------------------------------------------------------------------------
  // Writes: a lesson cluster planned for classes over a period
  // ---------------------------------------------------------------------------

  /// Plans the lesson cluster [cluster] of a teaching assignment (#229) for
  /// the classes [groupIds] and the courses [courses] over the days from
  /// [from] to [to], as the planner's "plan lesson cluster" does (#230).
  /// Returns the planned cluster: a new element of type
  /// [PlannedElementType.lessonCluster], organised by the authenticated
  /// user, over whole days, that **keeps its link** to [cluster]
  /// ([PlannedLessonCluster.lessonCluster]): unlike a lesson planned from a
  /// lesfiche, which is a copy.
  ///
  /// In the period, the planner turns the lesson hours of those classes and
  /// courses in the authenticated user's planner into
  /// [PlannedElementType.lessonClusterMoment] elements, which
  /// [getPlannedElements] lists instead of the timetable slots (tried live,
  /// 2026-11-01: two hours of a class and course in a week of thirteen).
  /// **Pupils of the classes see the moments.** [trashPlannedLessonCluster]
  /// gives the hours back.
  ///
  /// - [cluster] is a cluster of one of the user's teaching assignments (a
  ///   [LessonCluster] of `TeachingAssignmentService`, or a
  ///   [LessonClusterRef] kept by its IDs);
  /// - [from] and [to] are days: only their date counts (in the local time
  ///   of this machine), and they go out as `yyyy-MM-dd`, the whole days;
  /// - [groupIds] are class IDs `{platformId}_{groupId}` (a class
  ///   calendar's [PlannerCalendar.id], a [PlannerGroup.id] of a timetable
  ///   slot), each sent once;
  /// - [courses] are the courses, such as the [PlannedElement.courses] of a
  ///   timetable slot of those classes, each sent once.
  ///
  /// Before it sends anything, it reads the cluster
  /// (`TeachingAssignmentService.getCluster`): one the Lesfiches module
  /// answers with `404` is refused with a
  /// [SmartschoolPlannerWriteRefusedError]
  /// ([PlannerWriteRefusalReason.unknownLessonCluster]); another failure of
  /// that read is its [SmartschoolLessonContentError]. Nothing was sent
  /// then.
  ///
  /// Sends `POST planned-lesson-clusters/` with the body the planner's web
  /// client builds: `{"lessonClusterId", "lessonClusterPlatformId",
  /// "period": {"dateTimeFrom", "dateTimeTo", "wholeDay": true},
  /// "participants": {"users": [], "groups", "groupFilters":
  /// {"additionalUsers": [], "filters": []}, "excludedUsers": []},
  /// "courses": [{"id", "platformId"}], "isCrossCurricular": false}`, with
  /// a course's `platformId` as a **string** (tried live, 2026-11-01: the
  /// planner answered `201` with the planned cluster). It is sent **once**,
  /// never again after logging in again: a second one would plan the
  /// cluster twice. When the answer is not a planned cluster of [cluster]
  /// over the days from [from] to [to], organised by the authenticated user
  /// (or no usable answer comes in), this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: look for it with
  /// [getPlannedLessonClusters] or [getPlannedLessonClustersOf] before
  /// trying again.
  ///
  /// Not covered: a cluster planned across courses (`isCrossCurricular`,
  /// with users), rescheduling, clearing a moment, and the planning of the
  /// cluster's assignments.
  ///
  /// Throws an [ArgumentError], without sending anything, when [groupIds]
  /// is empty or holds an ID that is not a group ID, [courses] is empty or
  /// holds a course with an empty ID, [to] is a day before [from], or [from]
  /// and [to] are in different school years (1 September to 31 August).
  Future<PlannedLessonCluster> planLessonCluster({
    required LessonClusterRef cluster,
    required DateTime from,
    required DateTime to,
    required Iterable<String> groupIds,
    required Iterable<PlannerCourse> courses,
  }) async {
    const operation = 'planLessonCluster';
    final groups = _checkedGroupIds(groupIds);
    final courseList = <PlannerCourse>[];
    for (final course in courses) {
      if (course.id.trim().isEmpty) {
        throw ArgumentError.value(courses, 'courses', 'holds an empty ID');
      }
      if (!courseList.any(
        (known) =>
            known.id.toLowerCase() == course.id.toLowerCase() &&
            known.platformId == course.platformId,
      )) {
        courseList.add(course);
      }
    }
    if (courseList.isEmpty) {
      throw ArgumentError.value(courses, 'courses', 'is empty');
    }
    final firstDay = DateTime(from.year, from.month, from.day);
    final lastDay = DateTime(to.year, to.month, to.day);
    if (lastDay.isBefore(firstDay)) {
      throw ArgumentError.value(to, 'to', 'is a day before from ($from)');
    }
    if (_schoolYear(firstDay) != _schoolYear(lastDay)) {
      throw ArgumentError.value(
        to,
        'to',
        'is in another school year than from ($from); a school year runs '
            'from 1 September to 31 August',
      );
    }

    final me = await _ownUserId();
    try {
      await TeachingAssignmentService(_client).getCluster(cluster);
    } on SmartschoolLessonContentError catch (e) {
      if (e.statusCode != 404) rethrow;
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: the Lesfiches module has no lesson cluster ${cluster.id} '
        'in teaching assignment ${cluster.teachingAssignment.id} (HTTP 404). '
        'Nothing was sent.',
        reason: PlannerWriteRefusalReason.unknownLessonCluster,
      );
    }

    final dayFrom = formatDate(firstDay);
    final dayTo = formatDate(lastDay);
    final what =
        'lesson cluster ${cluster.id} for ${groups.join(', ')} from $dayFrom '
        'to $dayTo';
    final answer = await _write(
      operation,
      path: '$_apiPath/planned-lesson-clusters/',
      ok: const {200, 201},
      body: {
        'lessonClusterId': cluster.id,
        'lessonClusterPlatformId': cluster.platformId,
        'period': {
          'dateTimeFrom': dayFrom,
          'dateTimeTo': dayTo,
          'wholeDay': true,
        },
        'participants': {
          'users': const <Object>[],
          'groups': groups,
          'groupFilters': {
            'additionalUsers': const <Object>[],
            'filters': const <Object>[],
          },
          'excludedUsers': const <Object>[],
        },
        'courses': [
          for (final course in courseList)
            {'id': course.id, 'platformId': '${course.platformId}'},
        ],
        'isCrossCurricular': false,
      },
      change: 'the plan of $what',
      retryAfterLogin: false,
      unconfirmed:
          'It may or may not have been planned: look for it '
          '(getPlannedLessonClusters, getPlannedLessonClustersOf) before '
          'trying again; trying again plans the cluster a second time if it '
          'was planned.',
      problemOf: (answer) {
        if (answer is! PlannedLessonCluster) {
          return 'a ${answer.typeName} instead of a planned lesson cluster';
        }
        final planned = answer.lessonCluster;
        if (planned == null ||
            planned.id.toLowerCase() != cluster.id.toLowerCase()) {
          return 'a planned cluster of lesson cluster ${planned?.id}';
        }
        if (_periodDay(answer, 'dateTimeFrom') != dayFrom ||
            _periodDay(answer, 'dateTimeTo') != dayTo) {
          return 'a planned cluster from ${answer.period.from} to '
              '${answer.period.to}';
        }
        if (!_organisedBy(answer, me)) {
          return 'a planned cluster that is not organised by $me';
        }
        return null;
      },
    );
    return answer as PlannedLessonCluster;
  }

  /// Returns the lesson clusters planned in the authenticated user's planner
  /// in the days from [from] to [to] (#230), in the planner's order: those
  /// that [planLessonCluster] made, and those planned in the web client.
  /// The planner gives them in the short form: name, period, classes,
  /// courses and capabilities, without the info, the content or the cluster
  /// they were planned from ([PlannedLessonCluster.lessonCluster] is
  /// `null`); [getDetail] of one reads it in full.
  ///
  /// Sends `POST planned-lesson-clusters/list` with `{"id", "type": "user",
  /// "period": {"dateTimeFrom", "dateTimeTo", "wholeDay": true}}` (the
  /// authenticated user's whole ID, the days as `yyyy-MM-dd`), which only
  /// reads (tried live, 2026-11-01); retried once after logging in again,
  /// as a read is.
  ///
  /// Throws an [ArgumentError], without sending anything, when [to] is a day
  /// before [from].
  Future<List<PlannedLessonCluster>> getPlannedLessonClusters({
    required DateTime from,
    required DateTime to,
  }) async {
    final firstDay = DateTime(from.year, from.month, from.day);
    final lastDay = DateTime(to.year, to.month, to.day);
    if (lastDay.isBefore(firstDay)) {
      throw ArgumentError.value(to, 'to', 'is a day before from ($from)');
    }
    final me = await _ownUserId();
    final what =
        'the planned lesson clusters from ${formatDate(firstDay)} to '
        '${formatDate(lastDay)}';
    final response = await _client.postJsonResponse(
      '$_apiPath/planned-lesson-clusters/list',
      data: {
        'id': me,
        'type': PlannerCalendarType.user.wireName,
        'period': {
          'dateTimeFrom': formatDate(firstDay),
          'dateTimeTo': formatDate(lastDay),
          'wholeDay': true,
        },
      },
    );
    return parsePlannedLessonClusters(_decode(response, what));
  }

  /// Returns where the lesson cluster [cluster] was planned (#230): its
  /// planned clusters, as the Lesfiches module lists them for the cluster,
  /// in the module's order, in the short form of
  /// [getPlannedLessonClusters], with [cluster] as their
  /// [PlannedLessonCluster.lessonCluster]. A planned cluster moved to the
  /// planner's trash is not listed (tried live).
  ///
  /// Sends `GET /lesson-content/api/v1/teaching-assignments/{taPlatformId}/
  /// {taId}/lesson-clusters/{platformId}/{id}/planned-lesson-clusters`
  /// (tried live, 2026-11-01). An answer the service cannot use is a
  /// [SmartschoolPlannerError], as for the other reads; a cluster the
  /// module does not know a [SmartschoolPlannerError] with its
  /// [SmartschoolPlannerError.statusCode].
  ///
  /// Throws an [ArgumentError], without sending anything, when an ID of
  /// [cluster] or its teaching assignment is empty.
  Future<List<PlannedLessonCluster>> getPlannedLessonClustersOf(
    LessonClusterRef cluster,
  ) async {
    if (cluster.id.trim().isEmpty) {
      throw ArgumentError.value(cluster, 'cluster', 'has an empty ID');
    }
    final plan = cluster.teachingAssignment;
    if (plan.id.trim().isEmpty) {
      throw ArgumentError.value(
        cluster,
        'cluster',
        'has a teaching assignment with an empty ID',
      );
    }
    final what = 'the planned lesson clusters of lesson cluster ${cluster.id}';
    final response = await _client.getResponse(
      '$_lessonContentPath/teaching-assignments/${plan.platformId}/'
      '${Uri.encodeComponent(plan.id)}/lesson-clusters/${cluster.platformId}/'
      '${Uri.encodeComponent(cluster.id)}/planned-lesson-clusters',
    );
    return parsePlannedLessonClusters(
      _decode(response, what),
      lessonCluster: cluster,
    );
  }

  /// Moves [planned], a lesson cluster planned in the authenticated user's
  /// own planner ([planLessonCluster]), to the planner's trash, as the
  /// planner's "delete" of a planned cluster does (#230). Afterwards the
  /// planner answers its detail with `404`, [getPlannedLessonClusters] no
  /// longer lists it, and its period shows the timetable slots again
  /// (tried live, 2026-11-01). The cluster in the Lesfiches library stays
  /// as it is. The planner keeps what is in its trash for 30 days; the
  /// service does not read or restore the trash.
  ///
  /// Before it sends anything, it reads the planned cluster again (its
  /// detail) and refuses with a [SmartschoolPlannerWriteRefusedError] one
  /// that is not organised by the authenticated user
  /// ([PlannerWriteRefusalReason.notOwn]) or that the planner does not let
  /// the user trash (`canUserTrash`, [PlannerWriteRefusalReason.notAllowed]).
  /// One that is gone (also one trashed already) throws a
  /// [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-lesson-clusters/{platformId}/{id}/trash` without a
  /// body (answered `200` with `[]`; the planner's `DELETE` of a planned
  /// cluster answered `404`, and the service never sends it), **once**:
  /// never again after logging in again. It then reads the detail again and
  /// returns when the planner answers it with `404`; else, or when the
  /// answer is not a list, this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: read it again ([getDetail])
  /// before trying again.
  ///
  /// Throws an [ArgumentError], without sending anything, when [planned] is
  /// not a [PlannedElementType.lessonCluster] (a moment of a planned
  /// cluster, [PlannedElementType.lessonClusterMoment], is not one).
  Future<void> trashPlannedLessonCluster(PlannedElement planned) async {
    const operation = 'trashPlannedLessonCluster';
    if (planned.type != PlannedElementType.lessonCluster) {
      throw ArgumentError.value(
        planned,
        'planned',
        'is a ${planned.typeName}, not a planned lesson cluster '
            '(planned-lesson-clusters)',
      );
    }
    final me = await _ownUserId();
    final current = await _detail(
      planned.typeName,
      planned.platformId,
      planned.id,
    );
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const ['canUserTrash']);
    await _trash(operation, current, kind: 'planned lesson cluster');
  }

  // ---------------------------------------------------------------------------
  // Writes: an appointment in the own planner
  // ---------------------------------------------------------------------------

  /// The icon [planMeeting] gives an appointment when the caller names none
  /// (`businesspeople2`): the icon the planner's web client gives a new
  /// appointment, which the create was tried with.
  static const defaultMeetingIcon = 'businesspeople2';

  /// Adds an own appointment ("Afspraak" in the planner's `+` menu, #266)
  /// to the authenticated user's own calendar: anything that is not a
  /// lesson and has no lesson hour, such as an exam supervision, a waiting
  /// hour in the study room or a staff meeting. Returns the appointment: a
  /// new element of type [PlannedElementType.meeting], organised by the
  /// authenticated user, in the user's own calendar only, without extra
  /// participants.
  ///
  /// - [name] goes out without the white space around it;
  /// - [from] and [to] are its start and end, which go out as
  ///   [formatDateTime] writes them; [to] must be after [from];
  /// - with [wholeDay], only the dates of [from] and [to] count (in the
  ///   local time of this machine): the appointment takes the whole days
  ///   from the one to the other, and goes out from `00:00:00` of the first
  ///   to `23:59:59` of the last. The planner keeps a whole day at its own
  ///   hours (`08:00` to `08:30` in the tries live), so the
  ///   [PlannedElement.period] of the answer has those, with
  ///   [PlannerPeriod.wholeDay] set;
  /// - [publicInfo] is its info (HTML, `""` for none, sent as given): an
  ///   appointment has no pupils, and the planner sets its
  ///   [PlannedElementDetail.info] to the same value;
  /// - [private] makes it private (`privacy` `private`, the form's "Privé"):
  ///   it hides the appointment from those who may see the user's calendar;
  ///   by default it is `standard`, which they see, as any element of the
  ///   user's planner. [PlannedElement.isPrivate] reads it back;
  /// - [icon] is its icon ([defaultMeetingIcon] by default);
  /// - [locations] are its locations (none by default, #268): rooms of the
  ///   school, such as the [PlannedElement.locations] of a timetable slot,
  ///   and text locations ([PlannerLocation.text], a free text such as
  ///   `Sporthal`), each sent once, as [changeMeetingLocations] takes them.
  ///   A room puts the appointment in the room's calendar
  ///   ([getPlannedElements] of [PlannerLocation.calendar] lists it, seen
  ///   live), which those who look at the room's planner see; the
  ///   appointment gets no other calendar or participant for it. The
  ///   planner books nothing for a room (its `reservations` stay empty).
  ///   Whether it refuses a room that is in use was not tried (its web
  ///   client warns about one, and lets it be).
  ///
  /// Sends `POST planned-meetings/` with the body the planner's web client
  /// builds for a new appointment (tried live, 2026-12-08, in the
  /// developer's own planner: the planner answered `201` with the
  /// appointment, and the own calendar listed it at once; with a room,
  /// 2026-12-10): no organisers (the planner makes the authenticated user
  /// the organiser), no participants, courses, repeat options, weblinks or
  /// reservations, the locations (a room as
  /// `{"id", "platformId", "platformlName", "type": "mini-db-item"}`, a text
  /// location as `{"text", "type": "text"}`), the user's own calendar as its
  /// only calendar (`{"type": "user", "userId"}`), no extra participants
  /// (`{"users": []}`), the period, the name, the public info, the icon and
  /// the privacy. The web client's `create-participants-for-user`, which it
  /// reads first to fill in the extra participants (none for the own
  /// calendar), is not needed. The create is sent **once**, never again
  /// after logging in again: a second one would add a second appointment.
  /// When the planner's answer is not an appointment of the authenticated
  /// user with [name], in the period asked for, of that privacy, in the
  /// locations asked for (in any order) (or no usable answer comes in),
  /// this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: look for the appointment in
  /// the own calendar ([getPlannedElements] of [ownCalendar] with
  /// [PlannedElementType.meeting]) before trying again; **calling this
  /// again adds another appointment** when the first one was made.
  ///
  /// The appointment is renamed with [renameElement], its info changed with
  /// [changePublicInfo] (it has no private info), rescheduled with
  /// [rescheduleMeeting], given other locations with
  /// [changeMeetingLocations] and moved to the planner's trash with
  /// [trashMeeting]. Not covered: extra participants (the planner sends
  /// them an invite), extra organisers, other calendars, reservations (the
  /// bookings of the school's reservation module), repeating it, changing
  /// its privacy, online sessions, reminders, attachments and weblinks.
  ///
  /// Throws an [ArgumentError], without sending anything, when [name] or
  /// [icon] is empty, [to] is not after [from], or, with [wholeDay], the
  /// day of [to] is before that of [from], or for [locations] that
  /// [changeMeetingLocations] refuses.
  Future<PlannedElementDetail> planMeeting({
    required String name,
    required DateTime from,
    required DateTime to,
    bool wholeDay = false,
    String publicInfo = '',
    bool private = false,
    String icon = defaultMeetingIcon,
    Iterable<PlannerLocation> locations = const [],
  }) async {
    const operation = 'planMeeting';
    final title = name.trim();
    if (title.isEmpty) {
      throw ArgumentError.value(name, 'name', 'is empty');
    }
    if (icon.trim().isEmpty) {
      throw ArgumentError.value(icon, 'icon', 'is empty');
    }
    final period = _OwnPeriod.checked(from, to, wholeDay: wholeDay);
    final rooms = _checkedLocations(locations);
    final me = await _ownUserId();
    final privacy = private ? _privatePrivacy : _standardPrivacy;
    final what =
        '$privacy appointment "$title" ${period.describe()}'
        '${rooms.isEmpty ? '' : ' in ${_describeLocations(rooms)}'}';
    return _write(
      operation,
      path: '$_apiPath/${PlannedElementType.meeting.wireName}/',
      ok: const {200, 201},
      body: {
        'organisers': const <String, Object>{},
        'participants': {
          'groups': const <Object>[],
          'users': const <Object>[],
          'userRoles': const <Object>[],
        },
        'courses': const <Object>[],
        'period': period.toWire(),
        'repeatOptions': const <String, Object>{},
        'name': title,
        'publicInfo': publicInfo,
        'icon': icon,
        'weblinks': const <Object>[],
        'locations': [for (final location in rooms) _locationBody(location)],
        'reservations': const <Object>[],
        'calendars': [
          {'type': PlannerCalendarType.user.wireName, 'userId': me},
        ],
        'extraParticipants': {'users': const <Object>[]},
        'privacy': privacy,
      },
      change: 'the creation of $what',
      retryAfterLogin: false,
      unconfirmed:
          'It may or may not have been made: look for it in the own calendar '
          '(getPlannedElements of ownCalendar with PlannedElementType.meeting) '
          'before trying again; trying again adds another appointment if it '
          'was made.',
      problemOf: (answer) {
        if (answer.type != PlannedElementType.meeting) {
          return 'a ${answer.typeName} instead of an appointment';
        }
        if ((answer.name ?? '').trim() != title) {
          return 'an appointment named "${answer.name ?? ''}" instead of '
              '"$title"';
        }
        final periodProblem = period.problemOf(answer);
        if (periodProblem != null) return 'an appointment $periodProblem';
        if (answer.isPrivate != private) {
          return 'an appointment of privacy '
              '"${answer.raw['privacy'] ?? 'none'}" instead of "$privacy"';
        }
        if (!_sameLocations(answer.locations, rooms)) {
          return 'an appointment in ${_describeLocations(answer.locations)}';
        }
        if (!_organisedBy(answer, me)) {
          return 'an appointment that is not organised by $me';
        }
        return null;
      },
    );
  }

  /// Moves [meeting], an own appointment ([planMeeting]), to the period from
  /// [from] to [to], or to whole days with [wholeDay], as [planMeeting]
  /// takes them, and returns it as the planner holds it after the change.
  /// When it is in that period already, it sends nothing and returns it as
  /// read.
  ///
  /// Before it sends anything, it reads the appointment again (its detail)
  /// and refuses with a [SmartschoolPlannerWriteRefusedError]:
  /// - one that is not organised by the authenticated user
  ///   ([PlannerWriteRefusalReason.notOwn]);
  /// - one whose capabilities do not allow it (`canUserEdit` and
  ///   `canUserReschedule`, [PlannerWriteRefusalReason.notAllowed]);
  /// - one that reaches others than the authenticated user: extra
  ///   participants or invite statuses, extra organisers besides the user,
  ///   or another calendar than the user's own
  ///   ([PlannerWriteRefusalReason.sharedMeeting]): the change may reach
  ///   them (an invite, a notice), and was not tried;
  /// - one that repeats ([PlannerWriteRefusalReason.recurring]): the web
  ///   client asks whether a change is for one occurrence, the following
  ///   ones or all of them, which was not tried.
  ///
  /// An appointment that is gone (also one in the trash) throws a
  /// [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-meetings/{platformId}/{id}/reschedule` with
  /// `{"period": {"dateTimeFrom", "dateTimeTo", "wholeDay"}}` (tried live,
  /// 2026-12-08: to other hours, to a whole day and to two whole days; the
  /// planner answered `200` with the appointment). The change sets a value,
  /// so it is retried once after logging in again, as a read is. When the
  /// answer is not the appointment in the period asked for (or no usable
  /// answer comes in), this throws a [SmartschoolPlannerSaveUnconfirmedError]:
  /// read the appointment again ([getDetail]) before trying again.
  ///
  /// Throws an [ArgumentError], without sending anything, when [meeting] is
  /// not a [PlannedElementType.meeting], or for a period [planMeeting]
  /// refuses.
  Future<PlannedElementDetail> rescheduleMeeting(
    PlannedElement meeting, {
    required DateTime from,
    required DateTime to,
    bool wholeDay = false,
  }) async {
    const operation = 'rescheduleMeeting';
    _checkMeeting(meeting);
    final period = _OwnPeriod.checked(from, to, wholeDay: wholeDay);
    final me = await _ownUserId();
    final current = await _detail(
      meeting.typeName,
      meeting.platformId,
      meeting.id,
    );
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const [
      'canUserEdit',
      'canUserReschedule',
    ]);
    _refuseUnlessOwnMeeting(operation, current, me);
    if (period.problemOf(current) == null) return current;
    final what = _describe(current);
    return _write(
      operation,
      path:
          '$_apiPath/${Uri.encodeComponent(current.typeName)}/'
          '${current.platformId}/${Uri.encodeComponent(current.id)}/'
          'reschedule',
      body: {'period': period.toWire()},
      change: 'the reschedule of $what ${period.describe()}',
      retryAfterLogin: true,
      unconfirmed:
          'It may or may not have been rescheduled: read the appointment '
          'again (getDetail) before trying again.',
      problemOf: (answer) {
        if (answer.id.toLowerCase() != current.id.toLowerCase()) {
          return 'element ${answer.id}';
        }
        final problem = period.problemOf(answer);
        return problem == null ? null : 'an appointment $problem';
      },
    );
  }

  /// Gives [meeting], an own appointment ([planMeeting]), the [locations]
  /// (#268): rooms of the school, such as the [PlannedElement.locations] of
  /// a timetable slot, and text locations ([PlannerLocation.text]), in place
  /// of those it has; none removes them. Returns it as the planner holds it
  /// after the change. When it has those locations already (in any order),
  /// it sends nothing and returns it as read.
  ///
  /// A room puts the appointment in the room's calendar, which those who
  /// look at the room's planner see, and a room it no longer has no longer
  /// lists it (seen live, 2026-12-10); see [planMeeting].
  ///
  /// Before it sends anything, it reads the appointment again (its detail)
  /// and refuses it as [rescheduleMeeting] does, but with `canUserEdit` and
  /// `canUserChangeLocations` as the capabilities it needs: one that is not
  /// the user's own, that the planner does not let the user change, that
  /// reaches others or that repeats. One that is gone (also one in the
  /// trash) throws a [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-meetings/{platformId}/{id}/change-locations` with
  /// `{"locations": [...]}`, each location as [planMeeting] sends it (tried
  /// live, 2026-12-10: to no location, to a text location and to a room and
  /// a text location; the planner answered `200` with the appointment). The
  /// change sets a value, so it is retried once after logging in again, as
  /// a read is. When the answer is not the appointment with those locations
  /// (in any order), or no usable answer comes in, this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: read the appointment again
  /// ([getDetail]) before trying again.
  ///
  /// Throws an [ArgumentError], without sending anything, when [meeting] is
  /// not a [PlannedElementType.meeting], or [locations] holds a room without
  /// an ID or a text location whose text is empty or longer than 255
  /// characters (the web client's limit).
  Future<PlannedElementDetail> changeMeetingLocations(
    PlannedElement meeting,
    Iterable<PlannerLocation> locations,
  ) async {
    const operation = 'changeMeetingLocations';
    _checkMeeting(meeting);
    final rooms = _checkedLocations(locations);
    final me = await _ownUserId();
    final current = await _detail(
      meeting.typeName,
      meeting.platformId,
      meeting.id,
    );
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const [
      'canUserEdit',
      'canUserChangeLocations',
    ]);
    _refuseUnlessOwnMeeting(operation, current, me);
    if (_sameLocations(current.locations, rooms)) return current;
    final what = _describe(current);
    return _write(
      operation,
      path:
          '$_apiPath/${Uri.encodeComponent(current.typeName)}/'
          '${current.platformId}/${Uri.encodeComponent(current.id)}/'
          'change-locations',
      body: {
        'locations': [for (final location in rooms) _locationBody(location)],
      },
      change:
          'the change of the locations of $what to '
          '${_describeLocations(rooms)}',
      retryAfterLogin: true,
      unconfirmed:
          'It may or may not have been changed: read the appointment again '
          '(getDetail) before trying again.',
      problemOf: (answer) {
        if (answer.id.toLowerCase() != current.id.toLowerCase()) {
          return 'element ${answer.id}';
        }
        return _sameLocations(answer.locations, rooms)
            ? null
            : 'an appointment in ${_describeLocations(answer.locations)}';
      },
    );
  }

  /// Moves [meeting], an own appointment ([planMeeting]), to the planner's
  /// trash, as the planner's "delete" of one appointment does. Afterwards
  /// the planner answers its detail with `404` and the own calendar no
  /// longer lists it (tried live, 2026-12-08), nor does the calendar of a
  /// room it had (tried live, 2026-12-10, #268). The planner keeps what is in
  /// its trash for 30 days; the service does not read, restore or empty the
  /// trash.
  ///
  /// Before it sends anything, it reads the appointment again (its detail)
  /// and refuses it as [rescheduleMeeting] does, but with `canUserTrash` as
  /// the capability it needs: one that is not the user's own, that the
  /// planner does not let the user trash, that reaches others (whom the
  /// trash may notify) or that repeats. One that is gone (also one trashed
  /// already) throws a [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-meetings/{platformId}/{id}/trash` without a body
  /// (answered `200` with `[]`), **once**: never again after logging in
  /// again. It then reads the detail again and returns when the planner
  /// answers it with `404`; else, or when the answer is not a list, this
  /// throws a [SmartschoolPlannerSaveUnconfirmedError]: read it again
  /// ([getDetail]) before trying again. The planner's `DELETE` (which
  /// deletes for good) is never sent.
  ///
  /// Throws an [ArgumentError], without sending anything, when [meeting] is
  /// not a [PlannedElementType.meeting].
  Future<void> trashMeeting(PlannedElement meeting) async {
    const operation = 'trashMeeting';
    _checkMeeting(meeting);
    final me = await _ownUserId();
    final current = await _detail(
      meeting.typeName,
      meeting.platformId,
      meeting.id,
    );
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const ['canUserTrash']);
    _refuseUnlessOwnMeeting(operation, current, me);
    await _trash(operation, current, kind: 'appointment');
  }

  /// The privacy of an appointment that those who may see the user's
  /// calendar see (the planner's default).
  static const _standardPrivacy = 'standard';

  /// The privacy of an appointment that those who may see the user's
  /// calendar do not see (the form's "Privé").
  static const _privatePrivacy = 'private';

  /// Throws an [ArgumentError] unless [meeting] is an appointment.
  static void _checkMeeting(PlannedElement meeting) {
    if (meeting.type == PlannedElementType.meeting) return;
    throw ArgumentError.value(
      meeting,
      'meeting',
      'is a ${meeting.typeName}, not an appointment (planned-meetings)',
    );
  }

  /// The longest text of a text location: the web client's limit (it cuts
  /// a longer one off).
  static const _maxLocationText = 255;

  /// [locations] as a write sends them (#268): each once (a room by its
  /// platform and ID, a text location by its text, without the white space
  /// around it), in their order.
  ///
  /// Throws an [ArgumentError] for a room without an ID, or a text location
  /// whose text is empty or longer than [_maxLocationText] characters.
  static List<PlannerLocation> _checkedLocations(
    Iterable<PlannerLocation> locations,
  ) {
    final seen = <String>{};
    final checked = <PlannerLocation>[];
    for (final location in locations) {
      final PlannerLocation sent;
      if (location.isText) {
        final text = location.title.trim();
        if (text.isEmpty) {
          throw ArgumentError.value(
            location,
            'locations',
            'holds a text location without a text',
          );
        }
        if (text.length > _maxLocationText) {
          throw ArgumentError.value(
            location,
            'locations',
            'holds a text location longer than $_maxLocationText characters',
          );
        }
        sent = text == location.title
            ? location
            : PlannerLocation.text(text, platformId: location.platformId);
      } else {
        if (location.id.trim().isEmpty) {
          throw ArgumentError.value(
            location,
            'locations',
            'holds a room without an ID',
          );
        }
        sent = location;
      }
      if (seen.add(_locationKey(sent))) checked.add(sent);
    }
    return checked;
  }

  /// What tells [location] apart from other locations, as the planner's web
  /// client compares them: a room by its platform and ID, a text location
  /// by its text.
  static String _locationKey(PlannerLocation location) => location.isText
      ? 'text ${location.title.trim()}'
      : 'room ${location.platformId}_${location.id.trim().toLowerCase()}';

  /// Whether [a] and [b] are the same locations, in any order.
  static bool _sameLocations(
    Iterable<PlannerLocation> a,
    Iterable<PlannerLocation> b,
  ) {
    final keysOfA = {for (final location in a) _locationKey(location)};
    final keysOfB = {for (final location in b) _locationKey(location)};
    return keysOfA.length == keysOfB.length && keysOfA.containsAll(keysOfB);
  }

  /// [locations] for a message: their titles, or `no location`.
  static String _describeLocations(Iterable<PlannerLocation> locations) {
    if (locations.isEmpty) return 'no location';
    return [
      for (final location in locations)
        location.isText
            ? 'text "${location.title}"'
            : 'room ${location.title.isEmpty ? location.id : location.title}',
    ].join(', ');
  }

  /// Refuses [meeting], an appointment of the authenticated user [me] read
  /// again, when it reaches others than [me] or repeats (#266): the change
  /// of such an appointment was not tried.
  static void _refuseUnlessOwnMeeting(
    String operation,
    PlannedElementDetail meeting,
    String me,
  ) {
    final raw = meeting.raw;
    final calendars = raw['calendars'];
    final shared = [
      if (_namesOthers(raw['extraParticipants'], me)) 'extra participants',
      if (_namesOthers(raw['inviteStatuses'], me)) 'invite statuses',
      if (_namesOthers(raw['extraOrganisers'], me)) 'other organisers',
      if (calendars != null &&
          (calendars is! List ||
              calendars.any(
                (calendar) =>
                    calendar is! Map ||
                    calendar['type'] != PlannerCalendarType.user.wireName ||
                    calendar['userId'] != me,
              )))
        'other calendars than your own',
    ];
    if (shared.isNotEmpty) {
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: ${_describe(meeting)} reaches others than you '
        '(${shared.join(', ')}): a change of it may reach them, and was not '
        'tried. Nothing was sent.',
        reason: PlannerWriteRefusalReason.sharedMeeting,
        element: meeting,
      );
    }
    final repeats = [raw['repeatOptions'], raw['recurrence']].any(
      (part) => switch (part) {
        null => false,
        Map() => part.values.any((value) => value != null),
        List() => part.isNotEmpty,
        _ => true,
      },
    );
    if (repeats) {
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: ${_describe(meeting)} repeats: a change of a repeated '
        'appointment was not tried. Nothing was sent.',
        reason: PlannerWriteRefusalReason.recurring,
        element: meeting,
      );
    }
  }

  /// Whether [part] of an appointment, a list of users or a map of such
  /// lists (`{"users": [...], "groups": [...]}`), names anyone but [me]: a
  /// user with another ID, a group, or anything in a shape the service
  /// does not know.
  static bool _namesOthers(Object? part, String me) => switch (part) {
    null => false,
    List() => part.any((item) => (item is Map ? item['id'] : item) != me),
    Map() => part.values.any((value) => _namesOthers(value, me)),
    _ => true,
  };

  // ---------------------------------------------------------------------------
  // Own to-do's
  // ---------------------------------------------------------------------------

  /// The icon [addToDo] gives a to-do when the caller names none
  /// (`icon_fill_flag`): the icon the planner's web client gives a new to-do,
  /// which the create was tried with.
  static const defaultToDoIcon = 'icon_fill_flag';

  /// The colour [addToDo] gives a to-do when the caller names none
  /// (`tangerine-500`): the web client's default colour of a to-do
  /// (`tangerine`) at the tint it sends a new one with, which the create was
  /// tried with.
  static const defaultToDoColor = 'tangerine-500';

  /// How long a to-do of [addToDo] lasts when it is given no end: 30
  /// minutes, the web client's default length of a to-do
  /// (`defaultToDoDurationInMinutes`).
  static const defaultToDoDuration = Duration(minutes: 30);

  /// The authenticated user's own to-do's ("Eigen to-do", #267) whose date
  /// falls in the period from [from] to [to], in the planner's order, done
  /// ones too: [PlannedElement.isResolved] tells whether one is done.
  ///
  /// The same as [getPlannedElements] of [ownCalendar] with
  /// [PlannedElementType.toDo]: `GET planned-elements/user/{id}?from=&to=`
  /// with `types=planned-to-dos`, the request with which the planner's web
  /// client fills its to-do column (it asks for the user's assignments and
  /// lesson cluster assignments in the same request, which this leaves out).
  /// A new to-do is in the list at once, and a done one stays in it (tried
  /// live, 2026-12-08); [getPlannedElements] without [PlannedElementType]s
  /// lists the to-do's of the period too, among the other elements. [from]
  /// and [to] go out as for [getPlannedElements].
  ///
  /// The list does not hold a to-do's info: read it with [getDetail]
  /// ([PlannedElementDetail.publicInfo]). A to-do that is pinned to the top
  /// of the web client's column ([PlannedElement.pinned]) is only in the
  /// list of its own period: the column reads the pinned ones with a request
  /// of their own (`planned-elements/pinned`), which the service does not
  /// send.
  ///
  /// Throws an [ArgumentError], without sending anything, when [to] is
  /// before [from].
  Future<List<PlannedElement>> getToDos({
    required DateTime from,
    required DateTime to,
  }) async {
    _checkPeriod(from, to);
    return getPlannedElements(
      await ownCalendar(),
      from: from,
      to: to,
      types: const {PlannedElementType.toDo},
    );
  }

  /// Adds an own to-do ("Eigen to-do" in the planner's `+` menu,
  /// `planned-to-dos`, #267) to the authenticated user's own planner: a
  /// task for the user, such as handing in grades, shown in the planner's
  /// to-do column on its date. Returns the to-do: a new element of type
  /// [PlannedElementType.toDo], organised by the authenticated user, not
  /// done ([PlannedElement.isResolved] `false`).
  ///
  /// - [name] goes out without the white space around it;
  /// - [from] is its date and time, which a to-do always has in the
  ///   planner (its web client sends no to-do without one); [to] its end,
  ///   [defaultToDoDuration] after [from] when it is `null`, as in the web
  ///   client. Both go out as [formatDateTime] writes them; [to] must be
  ///   after [from];
  /// - with [wholeDay], only the dates of [from] and [to] count (in the
  ///   local time of this machine; [to] `null` is the day of [from]): the
  ///   to-do takes the whole days from the one to the other, from
  ///   `00:00:00` of the first to `23:59:59` of the last, which the planner
  ///   keeps (tried live);
  /// - [publicInfo] is its info (HTML, `""` for none, sent as given): a
  ///   to-do has no other info ([PlannedElementDetail.info] and
  ///   [PlannedElementDetail.privateInfo] stay `""`);
  /// - [icon] is its icon ([defaultToDoIcon] by default), and [color] its
  ///   colour, a colour of the planner and a tint ([defaultToDoColor] by
  ///   default).
  ///
  /// **No one else is in a to-do.** The create names no organisers,
  /// participants, courses or calendars; the planner makes the
  /// authenticated user its only organiser, and its answer has no
  /// participants, calendars, extra participants or privacy, unlike an
  /// appointment ([planMeeting]) (seen live, 2026-12-08). Whether another
  /// account can see the to-do in the user's planner was not tried.
  ///
  /// Sends `POST planned-to-dos/` with the body the planner's web client
  /// builds for a new to-do: no organisers, participants or courses, the
  /// period (without a deadline), the name, the public info, the icon, the
  /// colour, and no weblinks or reservations (tried live, 2026-12-08, in the
  /// developer's own planner, timed and for a whole day: the planner
  /// answered `201` with the to-do, and the own planner listed it at once).
  /// A to-do linked to a lesson or assignment (the web client's to-do of an
  /// element, `linkedPlannedElement`) is not made. The create is sent
  /// **once**, never again after logging in again: a second one would add a
  /// second to-do. When the planner's answer is not a to-do of the
  /// authenticated user with [name], in the period asked for (or no usable
  /// answer comes in), this throws a [SmartschoolPlannerSaveUnconfirmedError]:
  /// look for the to-do with [getToDos] before trying again; **calling this
  /// again adds another to-do** when the first one was made.
  ///
  /// The to-do is marked done with [resolveToDo] and not done again with
  /// [unresolveToDo], renamed with [renameElement], its info changed with
  /// [changePublicInfo], and moved to the planner's trash with [trashToDo].
  /// Not covered: rescheduling it, its icon and colour once made, pinning
  /// it, reminders, attachments, weblinks and reservations, a to-do linked
  /// to another element, and the user's colour of all to-do's (the web
  /// client's `planned-to-dos/change-user-color` and
  /// `user-settings/save/todo`, which change the user's settings).
  ///
  /// Throws an [ArgumentError], without sending anything, when [name] or
  /// [icon] is empty, [color] is not a colour and a tint (`tangerine-500`),
  /// [to] is not after [from], or, with [wholeDay], the day of [to] is
  /// before that of [from].
  Future<PlannedElementDetail> addToDo({
    required String name,
    required DateTime from,
    DateTime? to,
    bool wholeDay = false,
    String publicInfo = '',
    String icon = defaultToDoIcon,
    String color = defaultToDoColor,
  }) async {
    const operation = 'addToDo';
    final title = name.trim();
    if (title.isEmpty) {
      throw ArgumentError.value(name, 'name', 'is empty');
    }
    if (icon.trim().isEmpty) {
      throw ArgumentError.value(icon, 'icon', 'is empty');
    }
    if (!_colorTint.hasMatch(color)) {
      throw ArgumentError.value(
        color,
        'color',
        'is not a colour of the planner and a tint, such as tangerine-500',
      );
    }
    final period = _OwnPeriod.checked(
      from,
      to ?? (wholeDay ? from : from.add(defaultToDoDuration)),
      wholeDay: wholeDay,
    );
    final me = await _ownUserId();
    final what = 'to-do "$title" ${period.describe()}';
    return _write(
      operation,
      path: '$_apiPath/${PlannedElementType.toDo.wireName}/',
      ok: const {200, 201},
      body: {
        'organisers': const <String, Object>{},
        'participants': {
          'groups': const <Object>[],
          'users': const <Object>[],
          'userRoles': const <Object>[],
        },
        'courses': const <Object>[],
        'period': period.toWire(),
        'name': title,
        'publicInfo': publicInfo,
        'icon': icon,
        'color': color,
        'weblinks': const <Object>[],
        'reservations': const <Object>[],
      },
      change: 'the creation of $what',
      retryAfterLogin: false,
      unconfirmed:
          'It may or may not have been made: look for it among the own '
          "to-do's (getToDos) before trying again; trying again adds another "
          'to-do if it was made.',
      problemOf: (answer) {
        if (answer.type != PlannedElementType.toDo) {
          return 'a ${answer.typeName} instead of a to-do';
        }
        if ((answer.name ?? '').trim() != title) {
          return 'a to-do named "${answer.name ?? ''}" instead of "$title"';
        }
        final periodProblem = period.problemOf(answer);
        if (periodProblem != null) return 'a to-do $periodProblem';
        if (!_organisedBy(answer, me)) {
          return 'a to-do that is not organised by $me';
        }
        return null;
      },
    );
  }

  /// Marks [toDo], an own to-do ([addToDo], [getToDos]), as done, as the
  /// check mark of the planner's to-do column does, and returns it as the
  /// planner holds it after the change ([PlannedElement.isResolved] `true`).
  /// When it is done already, it sends nothing and returns it as read.
  ///
  /// Before it sends anything, it reads the to-do again (its detail) and
  /// refuses with a [SmartschoolPlannerWriteRefusedError] one that is not
  /// organised by the authenticated user
  /// ([PlannerWriteRefusalReason.notOwn]) or that the planner does not let
  /// the user mark (`canUserResolve`, [PlannerWriteRefusalReason.notAllowed]),
  /// as the web client requires. A to-do that is gone (also one in the
  /// trash) throws a [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-to-dos/{platformId}/{id}/resolve` without a body
  /// (tried live, 2026-12-08: the planner answered `200` with the to-do,
  /// `resolvedStatus` `resolved`). It sets a state (the planner answered a
  /// second `unresolve` with `200` too), so it is retried once after
  /// logging in again, as a read is. When the answer is not the to-do done
  /// (or no usable answer comes in), this throws a
  /// [SmartschoolPlannerSaveUnconfirmedError]: read the to-do again
  /// ([getDetail]) before trying again.
  ///
  /// Throws an [ArgumentError], without sending anything, when [toDo] is not
  /// a [PlannedElementType.toDo] (an assignment is marked done in the web
  /// client too; that was not tried).
  Future<PlannedElementDetail> resolveToDo(PlannedElement toDo) =>
      _resolveToDo('resolveToDo', toDo, done: true);

  /// Marks [toDo], an own to-do that is done, as not done again, and
  /// returns it as the planner holds it after the change
  /// ([PlannedElement.isResolved] `false`). When it is not done, it sends
  /// nothing and returns it as read.
  ///
  /// Sends `POST planned-to-dos/{platformId}/{id}/unresolve` without a body
  /// (tried live, 2026-12-08: answered `200` with the to-do, `resolvedStatus`
  /// `unresolved`), after the checks of [resolveToDo]; it throws what
  /// [resolveToDo] throws.
  Future<PlannedElementDetail> unresolveToDo(PlannedElement toDo) =>
      _resolveToDo('unresolveToDo', toDo, done: false);

  /// Moves [toDo], an own to-do ([addToDo]), done or not, to the planner's
  /// trash, as the planner's "delete" of a to-do does. Afterwards the
  /// planner answers its detail with `404` and [getToDos] no longer lists it
  /// (tried live, 2026-12-08, also on a done to-do). The planner keeps what
  /// is in its trash for 30 days; the service does not read, restore or
  /// empty the trash.
  ///
  /// Before it sends anything, it reads the to-do again (its detail) and
  /// refuses one that is not the user's own
  /// ([PlannerWriteRefusalReason.notOwn]) or that the planner does not let
  /// the user trash (`canUserTrash`, [PlannerWriteRefusalReason.notAllowed]).
  /// One that is gone (also one trashed already) throws a
  /// [SmartschoolPlannedElementNotFoundError].
  ///
  /// Sends `POST planned-to-dos/{platformId}/{id}/trash` without a body
  /// (answered `200` with `[]`), **once**: never again after logging in
  /// again. It then reads the detail again and returns when the planner
  /// answers it with `404`; else, or when the answer is not a list, this
  /// throws a [SmartschoolPlannerSaveUnconfirmedError]: read it again
  /// ([getDetail]) before trying again. The planner's `DELETE` (which
  /// deletes for good) is never sent.
  ///
  /// Throws an [ArgumentError], without sending anything, when [toDo] is not
  /// a [PlannedElementType.toDo].
  Future<void> trashToDo(PlannedElement toDo) async {
    const operation = 'trashToDo';
    _checkToDo(toDo);
    final me = await _ownUserId();
    final current = await _detail(toDo.typeName, toDo.platformId, toDo.id);
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const ['canUserTrash']);
    await _trash(operation, current, kind: 'to-do');
  }

  /// A colour of the planner and a tint, as an element's `color` holds it
  /// (`tangerine-500`, `aqua-200`).
  static final _colorTint = RegExp(r'^[A-Za-z]+-\d+$');

  /// The `resolvedStatus` of a to-do that is done.
  static const _resolved = 'resolved';

  /// The `resolvedStatus` of a to-do that is not done.
  static const _unresolved = 'unresolved';

  /// Throws an [ArgumentError] unless [toDo] is a to-do.
  static void _checkToDo(PlannedElement toDo) {
    if (toDo.type == PlannedElementType.toDo) return;
    throw ArgumentError.value(
      toDo,
      'toDo',
      'is a ${toDo.typeName}, not a to-do (planned-to-dos)',
    );
  }

  /// Marks [toDo] as done ([done]) or not done, for [resolveToDo] and
  /// [unresolveToDo]: reads it again, checks it, and sends `resolve` or
  /// `unresolve` unless it is in that state already.
  Future<PlannedElementDetail> _resolveToDo(
    String operation,
    PlannedElement toDo, {
    required bool done,
  }) async {
    _checkToDo(toDo);
    final me = await _ownUserId();
    final current = await _detail(toDo.typeName, toDo.platformId, toDo.id);
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const ['canUserResolve']);
    if (current.isResolved == done) return current;
    final status = done ? _resolved : _unresolved;
    return _write(
      operation,
      path:
          '$_apiPath/${Uri.encodeComponent(current.typeName)}/'
          '${current.platformId}/${Uri.encodeComponent(current.id)}/'
          '${done ? 'resolve' : 'unresolve'}',
      body: null,
      change: 'the mark of ${_describe(current)} as ${done ? '' : 'not '}done',
      retryAfterLogin: true,
      unconfirmed:
          'It may or may not have been marked: read the to-do again '
          '(getDetail) before trying again.',
      problemOf: (answer) {
        if (answer.id.toLowerCase() != current.id.toLowerCase()) {
          return 'element ${answer.id}';
        }
        if (answer.isResolved != done) {
          return 'a to-do whose resolvedStatus is '
              '"${answer.resolvedStatus ?? 'none'}" instead of "$status"';
        }
        return null;
      },
    );
  }

  /// Moves [current], an element read again and checked, to the planner's
  /// trash with `POST {plannedElementType}/{platformId}/{id}/trash`, sent
  /// once, and returns once its detail is gone (`404`). [kind] names the
  /// element in the messages.
  Future<void> _trash(
    String operation,
    PlannedElementDetail current, {
    required String kind,
  }) async {
    final what = _describe(current);
    final change = 'the move of $what to the trash';
    final unconfirmed =
        'It may or may not be in the trash: read the $kind again '
        '(getDetail; the planner answers 404 once it was trashed) before '
        'trying again.';
    final response = await _send(
      operation,
      path:
          '$_apiPath/${Uri.encodeComponent(current.typeName)}/'
          '${current.platformId}/${Uri.encodeComponent(current.id)}/trash',
      body: null,
      change: change,
      retryAfterLogin: false,
      unconfirmed: unconfirmed,
    );
    final Object? answer;
    try {
      answer = _decode(response, change);
    } on SmartschoolPlannerError catch (e, stackTrace) {
      Error.throwWithStackTrace(
        SmartschoolPlannerSaveUnconfirmedError(
          '$operation: $change was sent, but the planner\'s answer cannot be '
          'used (${e.message}). $unconfirmed',
          statusCode: response.statusCode,
          cause: e,
        ),
        stackTrace,
      );
    }
    if (answer is! List) {
      throw SmartschoolPlannerSaveUnconfirmedError(
        '$operation: $change was sent, but the planner answered with '
        '${answer.runtimeType} instead of a list. $unconfirmed',
        statusCode: response.statusCode,
      );
    }

    // The trash answers with a list (empty in the tries live); the detail
    // tells whether the element is gone.
    try {
      await _detail(current.typeName, current.platformId, current.id);
    } on SmartschoolPlannedElementNotFoundError {
      return;
    } on Exception catch (e, stackTrace) {
      Error.throwWithStackTrace(
        SmartschoolPlannerSaveUnconfirmedError(
          '$operation: $change was sent and answered, but reading the '
          '$kind again failed ($e). $unconfirmed',
          statusCode: response.statusCode,
          cause: e,
        ),
        stackTrace,
      );
    }
    throw SmartschoolPlannerSaveUnconfirmedError(
      '$operation: $change was sent and answered, but the planner still has '
      'the $kind. $unconfirmed',
      statusCode: response.statusCode,
    );
  }

  /// Fills slot [placeholder] through
  /// `planned-placeholders/{platformId}/{id}/replace/[route]` with the slot's
  /// organisers, participants, courses, period and locations (read again)
  /// and [content]; returns the new element once the answer confirms it: of
  /// type `planned-lessons`, named [name] when it is given, in the slot's
  /// period. Sent once, never retried.
  ///
  /// [route] and [content] are what the kind of fill adds: a blank lesson
  /// (`planned-lessons/blanco`, with the name, info and icon, [planLesson]),
  /// or a lesfiche (`planned-lessons`, with its `sourceId` and icon,
  /// [planLessonContent]; the planner names the lesson after the lesfiche).
  Future<PlannedElementDetail> _fillSlot(
    String operation,
    PlannedElement placeholder, {
    required String route,
    required Map<String, Object?> content,
    String? name,
  }) async {
    _checkSlot(placeholder);
    final me = await _ownUserId();
    final slot = await _readTarget(operation, placeholder, me);
    final what = _describe(slot);
    return _write(
      operation,
      path:
          '$_apiPath/planned-placeholders/${slot.platformId}/'
          '${Uri.encodeComponent(slot.id)}/replace/$route',
      body: {..._slotBody(slot), ...content},
      change: 'the fill of $what',
      retryAfterLogin: false,
      unconfirmed:
          'It may or may not have been filled: read the slot again '
          '(getDetail; the planner answers 404 once it was filled) before '
          'trying again.',
      problemOf: (answer) => _lessonProblem(answer, name, slot.period),
    );
  }

  /// What is wrong with [answer] as the lesson a write made in [period],
  /// named [name] when it is given; `null` when nothing is.
  static String? _lessonProblem(
    PlannedElementDetail answer,
    String? name,
    PlannerPeriod period,
  ) {
    if (answer.type != PlannedElementType.lesson) {
      return 'a ${answer.typeName} instead of a lesson';
    }
    if (name != null && (answer.name ?? '').trim() != name) {
      return 'a lesson named "${answer.name ?? ''}" instead of "$name"';
    }
    if (!_samePeriod(answer.period, period)) {
      return 'a lesson in another period (${answer.period.from} - '
          '${answer.period.to})';
    }
    return null;
  }

  /// Reads [given], an empty lesson hour or a lesson to fill or replace,
  /// again (its detail) and refuses it unless it is still of its type and
  /// in its period, organised by the authenticated user [me], with
  /// `canUserReplace`, and without participant roles or group filters.
  /// Returns it as read again.
  Future<PlannedElementDetail> _readTarget(
    String operation,
    PlannedElement given,
    String me,
  ) async {
    final current = await _detail(given.typeName, given.platformId, given.id);
    final what = _describe(current);
    if (current.type != given.type) {
      final kind = given.type == PlannedElementType.placeholder
          ? 'a timetable slot'
          : 'a ${given.typeName}';
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: ${current.id} is a ${current.typeName} now, not $kind. '
        'Nothing was sent.',
        reason: PlannerWriteRefusalReason.noLongerASlot,
        element: current,
      );
    }
    if (!_samePeriod(current.period, given.period)) {
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: $what is no longer in the period it was read with '
        '(${given.period.from} - ${given.period.to}): read the calendar '
        'again. Nothing was sent.',
        reason: PlannerWriteRefusalReason.periodChanged,
        element: current,
      );
    }
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, const ['canUserReplace']);
    final participants = current.raw['participants'];
    final roles = participants is Map ? participants['userRoles'] : null;
    final filters = participants is Map ? participants['groupFilters'] : null;
    if (_isFilled(roles) ||
        filters is Map &&
            (_isFilled(filters['filters']) ||
                _isFilled(filters['additionalUsers']))) {
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: $what has participant roles or group filters, which '
        'the service does not know how to send on. Nothing was sent.',
        reason: PlannerWriteRefusalReason.participantRoles,
        element: current,
      );
    }
    return current;
  }

  /// The lesson lesfiche [lessonContentId] among the user's lesfiches, read
  /// again (`LessonContentService.getItems`, without the course names: one
  /// request, #101). Refuses an ID that is not among them, or a lesfiche
  /// that is not a lesson one; throws an [ArgumentError] for an empty ID.
  Future<LessonContentItem> _lessonFiche(
    String operation,
    String lessonContentId,
  ) async {
    final sourceId = lessonContentId.trim();
    if (sourceId.isEmpty) {
      throw ArgumentError.value(lessonContentId, 'lessonContentId', 'is empty');
    }
    final fiches = await LessonContentService(
      _client,
    ).getItems(withCourseNames: false);
    final fiche = fiches
        .where((item) => item.id.toLowerCase() == sourceId.toLowerCase())
        .firstOrNull;
    if (fiche == null) {
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: there is no lesfiche $sourceId among your '
        '${fiches.length} lesfiches (LessonContentService.getItems). Nothing '
        'was sent.',
        reason: PlannerWriteRefusalReason.unknownLessonContent,
      );
    }
    if (fiche.type != LessonContentType.lesson) {
      final kind = fiche.type == LessonContentType.assignment
          ? 'an assignment'
          : 'a "${fiche.typeName}"';
      throw SmartschoolPlannerWriteRefusedError(
        '$operation: lesfiche ${fiche.id} "${fiche.name}" is $kind lesfiche '
        '(${fiche.typeName}), not a lesson one (lessons): planning it would '
        'not make a lesson. Nothing was sent.',
        reason: PlannerWriteRefusalReason.notALessonLessonContent,
        lessonContent: fiche,
      );
    }
    return fiche;
  }

  /// What a write that plans [fiche] adds to the body of an hour: the
  /// lesfiche's ID as `sourceId`, and its icon ([defaultLessonIcon] when it
  /// has none). The planner gives the lesson the lesfiche's icon anyway
  /// (seen live, #224).
  static Map<String, Object?> _ficheContent(LessonContentItem fiche) {
    final icon = fiche.icon?.trim() ?? '';
    return {
      'sourceId': fiche.id,
      'icon': icon.isEmpty ? defaultLessonIcon : icon,
    };
  }

  /// The planner's name of a lesson's type.
  static const _lessonType = 'planned-lessons';

  /// [element] as the planner keys it in the `exceptions` of a bulk answer
  /// (`{platformId}_{id}`), in lower case.
  static String _targetKey(PlannedElement element) =>
      '${element.platformId}_${element.id}'.toLowerCase();

  /// Changes [field] of [element] to [value] through
  /// `{plannedElementType}/{platformId}/{id}/[action]` with [body], after
  /// reading the element again and checking that it is the authenticated
  /// user's own and that its capabilities hold `canUserEdit` and
  /// [capability]. Sends nothing when [valueOf] the element read is [value]
  /// already, and confirms the change by [valueOf] the answer, both as
  /// [same] compares them (`==` by default; [sameInfo] for an info). Retried
  /// once after logging in again: the change sets a value. An appointment
  /// must also reach no one else and not repeat ([_refuseUnlessOwnMeeting]).
  Future<PlannedElementDetail> _edit(
    String operation,
    PlannedElement element, {
    required String action,
    required String capability,
    required String field,
    required Map<String, Object?> body,
    required String Function(PlannedElementDetail detail) valueOf,
    required String value,
    bool Function(String held, String wanted) same = _sameText,
  }) async {
    final me = await _ownUserId();
    final current = await _detail(
      element.typeName,
      element.platformId,
      element.id,
    );
    _refuseUnlessOwn(operation, current, me);
    _refuseUnlessCapable(operation, current, ['canUserEdit', capability]);
    if (current.type == PlannedElementType.meeting) {
      _refuseUnlessOwnMeeting(operation, current, me);
    }
    if (same(valueOf(current), value)) return current;
    final what = _describe(current);
    return _write(
      operation,
      path:
          '$_apiPath/${Uri.encodeComponent(current.typeName)}/'
          '${current.platformId}/${Uri.encodeComponent(current.id)}/$action',
      body: body,
      change: 'the change of the $field of $what',
      retryAfterLogin: true,
      unconfirmed:
          'It may or may not have been changed: read the element again '
          '(getDetail) before trying again.',
      problemOf: (answer) {
        if (answer.id.toLowerCase() != current.id.toLowerCase()) {
          return 'element ${answer.id}';
        }
        if (!same(valueOf(answer), value)) {
          return 'the $field "${_preview(valueOf(answer), max: 80)}"';
        }
        return null;
      },
    );
  }

  /// Sends the write [body] (none when `null`) to [path] (with [query]) and
  /// returns the element of the planner's answer, which must have one of the
  /// HTTP statuses [ok], once [problemOf] finds nothing wrong with it.
  ///
  /// A session that Smartschool refuses (an
  /// [SmartschoolAuthenticationError]) is thrown as it is: the write was not
  /// carried out. Any other failure, an unusable answer or a [problemOf] is
  /// a [SmartschoolPlannerSaveUnconfirmedError] that ends in [unconfirmed].
  Future<PlannedElementDetail> _write(
    String operation, {
    required String path,
    required Map<String, Object?>? body,
    required String change,
    required bool retryAfterLogin,
    required String unconfirmed,
    required String? Function(PlannedElementDetail answer) problemOf,
    Map<String, String>? query,
    Set<int> ok = const {200},
  }) async {
    final response = await _send(
      operation,
      path: path,
      body: body,
      query: query,
      change: change,
      retryAfterLogin: retryAfterLogin,
      unconfirmed: unconfirmed,
    );
    final PlannedElementDetail answer;
    try {
      answer = parsePlannedElementDetail(_decode(response, change, ok: ok));
    } on SmartschoolPlannerError catch (e, stackTrace) {
      Error.throwWithStackTrace(
        SmartschoolPlannerSaveUnconfirmedError(
          '$operation: $change was sent, but the planner\'s answer cannot be '
          'used (${e.message}). $unconfirmed',
          statusCode: response.statusCode,
          cause: e,
        ),
        stackTrace,
      );
    }
    final problem = problemOf(answer);
    if (problem != null) {
      throw SmartschoolPlannerSaveUnconfirmedError(
        '$operation: $change was sent, but the planner answered with '
        '$problem. $unconfirmed',
        statusCode: response.statusCode,
      );
    }
    return answer;
  }

  /// Sends the write [body] (none when `null`) to [path] (with [query]) and
  /// returns the planner's answer, whatever its status.
  ///
  /// A session that Smartschool refuses (an
  /// [SmartschoolAuthenticationError]) is thrown as it is: the write was not
  /// carried out. Any other failure is a
  /// [SmartschoolPlannerSaveUnconfirmedError] that ends in [unconfirmed]:
  /// the write may have reached the planner.
  Future<Response<String>> _send(
    String operation, {
    required String path,
    required Map<String, Object?>? body,
    required String change,
    required bool retryAfterLogin,
    required String unconfirmed,
    Map<String, String>? query,
  }) async {
    try {
      return await _client.postJsonResponse(
        path,
        data: body,
        query: query,
        retryAfterLogin: retryAfterLogin,
      );
    } on SmartschoolAuthenticationError {
      // Refused before the planner handled it (and, for a write that is not
      // retried, not sent again): the planner was not changed.
      rethrow;
    } on Exception catch (e, stackTrace) {
      Error.throwWithStackTrace(
        SmartschoolPlannerSaveUnconfirmedError(
          '$operation: $change was sent, but no answer came in ($e). '
          '$unconfirmed',
          cause: e,
        ),
        stackTrace,
      );
    }
  }

  /// Throws an [ArgumentError] unless [placeholder] is a timetable slot.
  static void _checkSlot(PlannedElement placeholder) {
    if (placeholder.type == PlannedElementType.placeholder) return;
    throw ArgumentError.value(
      placeholder,
      'placeholder',
      'is a ${placeholder.typeName}, not a timetable slot '
          '(planned-placeholders)',
    );
  }

  /// The whole user ID of the authenticated user (`4069_146_0`).
  Future<String> _ownUserId() async => (await ownCalendar()).id;

  /// Refuses [element] unless the authenticated user [me] is one of its
  /// organising users.
  static void _refuseUnlessOwn(
    String operation,
    PlannedElement element,
    String me,
  ) {
    if (_organisedBy(element, me)) return;
    final organisers = [
      for (final user in element.organiserUsers) '${user.name} (${user.id})',
    ];
    throw SmartschoolPlannerWriteRefusedError(
      '$operation: ${_describe(element)} is not in your own planner: it is '
      'organised by ${organisers.isEmpty ? 'no user' : organisers.join(', ')}'
      ', not by $me. Nothing was sent.',
      reason: PlannerWriteRefusalReason.notOwn,
      element: element,
    );
  }

  /// Refuses [element] unless its capabilities hold every flag of [flags].
  static void _refuseUnlessCapable(
    String operation,
    PlannedElement element,
    List<String> flags,
  ) {
    final missing = [
      for (final flag in flags)
        if (!element.capabilities.can(flag)) flag,
    ];
    if (missing.isEmpty) return;
    throw SmartschoolPlannerWriteRefusedError(
      '$operation: the planner does not let you change '
      '${_describe(element)} (${missing.join(', ')} not set). Nothing was '
      'sent.',
      reason: PlannerWriteRefusalReason.notAllowed,
      element: element,
      capabilityFlags: List.unmodifiable(missing),
    );
  }

  static bool _organisedBy(PlannedElement element, String userId) =>
      element.organiserUsers.any((user) => user.id == userId);

  static bool _samePeriod(PlannerPeriod a, PlannerPeriod b) =>
      a.from.isAtSameMomentAs(b.from) &&
      a.to.isAtSameMomentAs(b.to) &&
      a.wholeDay == b.wholeDay;

  /// Whether [a] and [b] are the same text, character for character.
  static bool _sameText(String a, String b) => a == b;

  /// Whether [a] and [b] are the same info of a planned element, as
  /// [changePublicInfo] and [changePrivateInfo] compare one (#155, #250):
  /// the same text, or the same once each is parsed as an HTML fragment and
  /// written out again.
  ///
  /// The edits use it twice: when the element read before the write holds
  /// an info that is the same as the one asked for, they send nothing and
  /// return the element as read; and the planner's answer confirms the
  /// change when its info is the same. The return value is the element in
  /// both cases, so a caller that wants to tell "already had that info" from
  /// "changed" compares by this rule, not by `==` (`<br>` and `<br />` are
  /// the same info, which the edit does not send):
  ///
  /// ```dart
  /// final detail = await planner.getDetail(element);
  /// final changes = !PlannerService.sameInfo(detail.publicInfo, newInfo);
  /// await planner.changePublicInfo(element, newInfo); // sends only if so
  /// ```
  ///
  /// The edit reads the element again itself: an info that changed in
  /// between is compared as it is then.
  ///
  /// The planner keeps an info in its own form: it answers `&quot;`, `&#39;`
  /// and `&eacute;` as `"`, `'` and `é`, and keeps `&amp;`, `&lt;` and
  /// `&gt;` (seen live, 2026-10-27). Written out again, a character
  /// reference that text does not need is its character (`&quot;`, `&#39;`,
  /// `&eacute;`, `&#233;`), `&`, `<` and `>` in text are `&amp;`, `&lt;` and
  /// `&gt;`, and tags and attributes are written one way (`<BR/>` and
  /// `<br />` are `<br>`), on both sides alike. Other text, or other markup,
  /// is not the same: `&lt;b&gt;` is text, `<b>` a tag. A name
  /// ([renameElement]) is compared as it is, not by this rule.
  static bool sameInfo(String a, String b) =>
      a == b ||
      html_parser.parseFragment(a).outerHtml ==
          html_parser.parseFragment(b).outerHtml;

  /// Whether [value] is a list or a map with something in it.
  static bool _isFilled(Object? value) =>
      value is List && value.isNotEmpty || value is Map && value.isNotEmpty;

  /// [element] for a message: its type, ID, name and period.
  static String _describe(PlannedElement element) =>
      '${element.typeName} ${element.id}'
      '${element.name == null ? '' : ' "${element.name}"'} '
      '(${element.period.from} - ${element.period.to})';

  /// The part of the fill of a timetable slot that comes from [slot]: its
  /// organisers, participants, courses, period and locations, as the
  /// planner's web client sends them (IDs as strings, a course and a
  /// location as an object; `platformlName` is the web client's own
  /// spelling). The period goes out as the planner gave it.
  static Map<String, Object?> _slotBody(PlannedElementDetail slot) {
    final period = slot.raw['period'];
    String time(String key, DateTime parsed) {
      final value = period is Map ? period[key] : null;
      return value is String ? value : formatDateTime(parsed);
    }

    return {
      'organisers': {
        'users': [for (final user in slot.organiserUsers) user.id],
        'groups': [for (final group in slot.organiserGroups) group.id],
      },
      'participants': {
        'groups': [for (final group in slot.participantGroups) group.id],
        'users': [for (final user in slot.participantUsers) user.id],
        'userRoles': const <Object>[],
        'groupFilters': {
          'filters': const <Object>[],
          'additionalUsers': const <Object>[],
        },
      },
      'courses': [
        for (final course in slot.courses)
          {'platformId': course.platformId, 'id': course.id},
      ],
      'period': {
        'dateTimeFrom': time('dateTimeFrom', slot.period.from),
        'dateTimeTo': time('dateTimeTo', slot.period.to),
        'wholeDay': slot.period.wholeDay,
      },
      'locations': [
        for (final location in slot.locations) _locationBody(location),
      ],
    };
  }

  /// [location] as the planner's web client sends it in a write
  /// (`platformlName` is the web client's own spelling): a room with its
  /// ID, platform and type (`mini-db-item` when it has none, as the web
  /// client sends it), a text location as its text (#268).
  static Map<String, Object?> _locationBody(PlannerLocation location) =>
      location.isText
      ? {'text': location.title, 'type': PlannerLocation.textType}
      : {
          'id': location.id,
          'platformId': location.platformId,
          'platformlName': location.platformName,
          'type': location.type.isEmpty
              ? PlannerLocation.roomType
              : location.type,
        };

  Future<PlannedElementDetail> _detail(
    String typeName,
    int platformId,
    String id,
  ) async {
    if (id.trim().isEmpty) {
      throw ArgumentError.value(id, 'id', 'is empty');
    }
    final what = 'the detail of $typeName $id';
    final response = await _client.getResponse(
      '$_apiPath/${Uri.encodeComponent(typeName)}/$platformId/'
      '${Uri.encodeComponent(id)}',
    );
    if (response.statusCode == 404) {
      throw SmartschoolPlannedElementNotFoundError(
        'The planner has no $typeName with ID $id on platform $platformId '
        '(HTTP 404: ${_preview(response.data ?? '')}).',
        elementType: typeName,
        platformId: platformId,
        elementId: id,
      );
    }
    final detail = parsePlannedElementDetail(_decode(response, what));
    if (detail.id.toLowerCase() != id.toLowerCase()) {
      throw SmartschoolPlannerError(
        'The planner answered $what with element ${detail.id}.',
      );
    }
    return detail;
  }

  /// The name the planner gives the authenticated user in the answer to
  /// [getCalendar] (`origin.name`, `origin.nameReverse` and the `title`):
  /// a key of the web client's texts, which it shows as `Mezelf` (seen
  /// live, 2026-10-05). The search names the user by name.
  static const _ownUserPlaceholder = '%quicksearch.me%';

  /// [hit], or, when the planner named the authenticated user with
  /// [_ownUserPlaceholder], [hit] with the user's name from
  /// `authenticatedUser.name` (first name first, and last name first as the
  /// title). Reads the authenticated user only then.
  Future<PlannerSearchResult> _namedAfterOwnUser(
    PlannerSearchResult hit,
  ) async {
    if (hit.kind != PlannerSearchResultKind.user ||
        (hit.name != _ownUserPlaceholder && hit.title != _ownUserPlaceholder)) {
      return hit;
    }
    final user = await _client.authenticatedUser;
    final names = user['name'];
    String nameOf(String key) {
      final value = names is Map ? names[key] : null;
      return value is String ? value.trim() : '';
    }

    final name = nameOf('startingWithFirstName');
    if (user['id'] != hit.id || name.isEmpty) return hit;
    final title = nameOf('startingWithLastName');
    return PlannerSearchResult(
      id: hit.id,
      typeName: hit.typeName,
      kind: hit.kind,
      calendar: hit.calendar,
      name: name,
      title: title.isEmpty ? name : title,
      description: hit.description,
      pictureUrl: hit.pictureUrl,
      icon: hit.icon,
      isDeleted: hit.isDeleted,
      raw: hit.raw,
    );
  }

  // ---------------------------------------------------------------------------
  // Pure helpers (exposed for testing)
  // ---------------------------------------------------------------------------

  /// [time] as the planner's API takes a date and time: ISO 8601 to the
  /// second, with the offset from UTC (`2026-11-20T11:10:00+01:00`), as the
  /// planner writes its own dates.
  ///
  /// A local [DateTime] is written in the local time of this machine, with
  /// its offset at that moment (in Belgium `+01:00` in winter, `+02:00` in
  /// summer); a UTC one in UTC (`+00:00`). Both name the same moment as
  /// [time]. With [timeZoneOffset], [time] is written in that offset
  /// instead. Milliseconds are left out.
  static String formatDateTime(DateTime time, {Duration? timeZoneOffset}) {
    final offset =
        timeZoneOffset ?? (time.isUtc ? Duration.zero : time.timeZoneOffset);
    final wall = time.toUtc().add(offset);
    String pad(int n, [int width = 2]) => '$n'.padLeft(width, '0');
    final minutes = offset.inMinutes.abs();
    return '${pad(wall.year, 4)}-${pad(wall.month)}-${pad(wall.day)}'
        'T${pad(wall.hour)}:${pad(wall.minute)}:${pad(wall.second)}'
        '${offset.isNegative ? '-' : '+'}${pad(minutes ~/ 60)}:'
        '${pad(minutes % 60)}';
  }

  /// The day of [day] as the planner takes a whole-day period
  /// (`yyyy-MM-dd`, #230): its date as [day] holds it, in its own time zone
  /// (the local time of this machine for a local [DateTime]).
  static String formatDate(DateTime day) {
    String pad(int n, [int width = 2]) => '$n'.padLeft(width, '0');
    return '${pad(day.year, 4)}-${pad(day.month)}-${pad(day.day)}';
  }

  /// Parses a list of planned lesson clusters (#230): a JSON array of
  /// planned clusters, as `planned-lesson-clusters/list` and the Lesfiches
  /// module's `.../planned-lesson-clusters` give them.
  /// [lessonCluster] is the cluster of those in the short form (which names
  /// none), when the caller knows it.
  static List<PlannedLessonCluster> parsePlannedLessonClusters(
    dynamic json, {
    LessonClusterRef? lessonCluster,
  }) {
    if (json is! List) {
      throw SmartschoolPlannerError(
        'The planner gave the planned lesson clusters as ${json.runtimeType} '
        'instead of a list.',
      );
    }
    return List.unmodifiable([
      for (final (index, item) in json.indexed)
        if (item is Map<String, dynamic>)
          PlannedLessonCluster.fromJson(item, lessonCluster: lessonCluster)
        else
          throw SmartschoolPlannerError(
            'The planner gave planned lesson cluster $index as '
            '${item.runtimeType} instead of an object.',
          ),
    ]);
  }

  /// Parses the planner's answer to the plan of a lesfiche into several
  /// hours (`planned-elements/replace-with-lesson-content`, #224):
  /// `{"plannedElements": [...], "exceptions": [] | {...}}`. Returns the
  /// planned elements (short ones: the planner leaves their info, goals,
  /// attachments and weblinks `null`) and the exceptions by the key the
  /// planner gives them (`{platformId}_{id}` of a target). The planner
  /// writes no exceptions as an empty list, and some as an object; a missing
  /// or `null` `exceptions` is none.
  static ({List<Map<String, dynamic>> planned, Map<String, Object?> failed})
  parseBulkAnswer(dynamic json) {
    if (json is! Map<String, dynamic>) {
      throw SmartschoolPlannerError(
        'The planner gave the answer to a bulk plan as ${json.runtimeType} '
        'instead of an object.',
      );
    }
    final elements = json['plannedElements'];
    if (elements is! List) {
      throw SmartschoolPlannerError(
        'The planner gave the planned elements of a bulk plan as '
        '${elements.runtimeType} instead of a list.',
      );
    }
    final planned = [
      for (final (index, item) in elements.indexed)
        if (item is Map<String, dynamic>)
          item
        else
          throw SmartschoolPlannerError(
            'The planner gave planned element $index of a bulk plan as '
            '${item.runtimeType} instead of an object.',
          ),
    ];
    final exceptions = json['exceptions'];
    final failed = switch (exceptions) {
      null => const <String, Object?>{},
      List() when exceptions.isEmpty => const <String, Object?>{},
      Map() => {
        for (final MapEntry(:key, :value) in exceptions.entries) '$key': value,
      },
      _ => throw SmartschoolPlannerError(
        'The planner gave the exceptions of a bulk plan as '
        '${exceptions.runtimeType} instead of an object or an empty list.',
      ),
    };
    return (
      planned: List.unmodifiable(planned),
      failed: Map.unmodifiable(failed),
    );
  }

  /// Parses the planner's list of elements (a JSON array of elements).
  static List<PlannedElement> parsePlannedElements(dynamic json) {
    if (json is! List) {
      throw SmartschoolPlannerError(
        'The planner gave the elements of a calendar as ${json.runtimeType} '
        'instead of a list.',
      );
    }
    return [
      for (final (index, item) in json.indexed)
        if (item is Map<String, dynamic>)
          PlannedElement.fromJson(item)
        else
          throw SmartschoolPlannerError(
            'The planner gave element $index of a calendar as '
            '${item.runtimeType} instead of an object.',
          ),
    ];
  }

  /// Parses the planner's detail of one element (a JSON object).
  static PlannedElementDetail parsePlannedElementDetail(dynamic json) {
    if (json is! Map<String, dynamic>) {
      throw SmartschoolPlannerError(
        'The planner gave the detail of an element as ${json.runtimeType} '
        'instead of an object.',
      );
    }
    return PlannedElementDetail.fromJson(json);
  }

  /// Parses the hits of the planner's search (a JSON array of hits).
  static List<PlannerSearchResult> parseSearchResults(dynamic json) {
    if (json is! List) {
      throw SmartschoolPlannerError(
        'The planner gave the hits of a search as ${json.runtimeType} '
        'instead of a list.',
      );
    }
    return [
      for (final (index, item) in json.indexed)
        if (item is Map<String, dynamic>)
          PlannerSearchResult.fromJson(item)
        else
          throw SmartschoolPlannerError(
            'The planner gave hit $index of a search as ${item.runtimeType} '
            'instead of an object.',
          ),
    ];
  }

  /// Parses the calendars the planner names in its answer to the lookup of
  /// [getCalendar] (`quick-search/planner/start`): the hits of its
  /// `selection`, in the form of the search's hits. An empty `selection` is
  /// an empty list; the rest of the answer (the search's suggestions, the
  /// user's favourites, its options) is left out.
  static List<PlannerSearchResult> parseCalendarLookup(dynamic json) {
    if (json is! Map<String, dynamic>) {
      throw SmartschoolPlannerError(
        'The planner gave the lookup of a calendar as ${json.runtimeType} '
        'instead of an object.',
      );
    }
    final selection = json['selection'];
    if (selection is! List) {
      throw SmartschoolPlannerError(
        'The planner gave the calendars of a lookup (selection) as '
        '${selection.runtimeType} instead of a list.',
      );
    }
    return [
      for (final (index, item) in selection.indexed)
        if (item is Map<String, dynamic>)
          PlannerSearchResult.fromJson(item)
        else
          throw SmartschoolPlannerError(
            'The planner gave calendar $index of a lookup as '
            '${item.runtimeType} instead of an object.',
          ),
    ];
  }

  /// Parses the school's assignment types (a JSON array of types).
  static List<PlannerAssignmentType> parseAssignmentTypes(dynamic json) {
    if (json is! List) {
      throw SmartschoolPlannerError(
        'The planner gave the assignment types as ${json.runtimeType} '
        'instead of a list.',
      );
    }
    return [
      for (final (index, item) in json.indexed)
        if (item is Map<String, dynamic>)
          PlannerAssignmentType.fromJson(item)
        else
          throw SmartschoolPlannerError(
            'The planner gave assignment type $index as ${item.runtimeType} '
            'instead of an object.',
          ),
    ];
  }

  /// Parses the planner's workload per day (`{"schedule": {"2026-10-05":
  /// [...], ...}}`): the days as local [DateTime]s at midnight, in date
  /// order, each with the workload of every group. An empty schedule (`{}`,
  /// or `[]` as the planner may write an empty map) is an empty map.
  static Map<DateTime, List<PlannerGroupWorkload>> parseWorkloadSchedule(
    dynamic json,
  ) {
    if (json is! Map<String, dynamic>) {
      throw SmartschoolPlannerError(
        'The planner gave the workload schedule as ${json.runtimeType} '
        'instead of an object.',
      );
    }
    final schedule = json['schedule'];
    if (schedule is List && schedule.isEmpty) return const {};
    if (schedule is! Map<String, dynamic>) {
      throw SmartschoolPlannerError(
        'The planner gave the days of the workload schedule as '
        '${schedule.runtimeType} instead of an object.',
      );
    }
    final days = <DateTime, List<PlannerGroupWorkload>>{};
    for (final MapEntry(:key, :value) in schedule.entries) {
      final day = _parseDay(key);
      if (day == null) {
        throw SmartschoolPlannerError(
          'The planner gave a day of the workload schedule as "$key", which '
          'is not a date.',
        );
      }
      days[day] = parseGroupWorkloads(value, day: key);
    }
    final sorted = days.keys.toList()..sort();
    return Map.unmodifiable({for (final day in sorted) day: days[day]!});
  }

  /// Parses the planner's workload of groups (a JSON array, one per group),
  /// as the planner gives it for one moment, or for [day] of a schedule.
  static List<PlannerGroupWorkload> parseGroupWorkloads(
    dynamic json, {
    String? day,
  }) {
    final what = day == null ? 'the workload' : 'the workload of $day';
    if (json is! List) {
      throw SmartschoolPlannerError(
        'The planner gave $what as ${json.runtimeType} instead of a list.',
      );
    }
    return List.unmodifiable([
      for (final (index, item) in json.indexed)
        if (item is Map<String, dynamic>)
          PlannerGroupWorkload.fromJson(item)
        else
          throw SmartschoolPlannerError(
            'The planner gave group $index of $what as ${item.runtimeType} '
            'instead of an object.',
          ),
    ]);
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  /// The base path of the lesson-content JSON API, which holds the school's
  /// assignment types ([getAssignmentTypes]).
  static const _lessonContentPath = '/lesson-content/api/v1';

  static final _userId = RegExp(r'^\d+_\d+_\d+$');

  /// The form of the planner's names of element types (`planned-lessons`,
  /// `planned-lesson-cluster-moments`): every name of [PlannedElementType]
  /// has it. A name of another form never goes into a request path.
  static final _typeName = RegExp(r'^planned(?:-[a-z0-9]+)+$');

  static final _day = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  /// The local date at midnight that [text] (`2026-10-05`) names, or `null`
  /// when it names none.
  static DateTime? _parseDay(String text) {
    final match = _day.firstMatch(text);
    if (match == null) return null;
    final [year, month, day] = [
      for (var i = 1; i <= 3; i++) int.parse(match[i]!),
    ];
    final date = DateTime(year, month, day);
    return date.month == month && date.day == day ? date : null;
  }

  /// The distinct IDs of [groupIds], in order, each checked to be a group
  /// calendar ID `{platformId}_{groupId}`.
  static List<String> _checkedGroupIds(Iterable<String> groupIds) {
    final groups = <String>[];
    for (final id in groupIds) {
      try {
        PlannerCalendar.group(id);
      } on ArgumentError {
        throw ArgumentError.value(
          groupIds,
          'groupIds',
          'holds "$id", which is not a planner group ID {platformId}_{groupId} '
              '(such as 4069_2001)',
        );
      }
      if (!groups.contains(id)) groups.add(id);
    }
    if (groups.isEmpty) {
      throw ArgumentError.value(groupIds, 'groupIds', 'is empty');
    }
    return groups;
  }

  /// The year in which the school year of [day] starts: a school year runs
  /// from 1 September to 31 August.
  static int _schoolYear(DateTime day) =>
      day.month >= DateTime.september ? day.year : day.year - 1;

  /// The day of the start (`dateTimeFrom`) or end (`dateTimeTo`) of the
  /// period of [element], as the planner wrote it: the date in the
  /// planner's own offset (`2027-01-11T00:00:00+01:00` is `2027-01-11`),
  /// whatever the time zone of this machine (#230). An answer without a
  /// written date gives the date of the parsed period in local time.
  static String _periodDay(PlannedElement element, String key) {
    final period = element.raw['period'];
    final text = period is Map ? period[key] : null;
    final match = text is String ? _leadingDay.firstMatch(text.trim()) : null;
    if (match != null) return match.group(1)!;
    return formatDate(
      key == 'dateTimeFrom' ? element.period.from : element.period.to,
    );
  }

  static final _leadingDay = RegExp(r'^(\d{4}-\d{2}-\d{2})');

  static void _checkPeriod(DateTime from, DateTime to) {
    if (to.isBefore(from)) {
      throw ArgumentError.value(to, 'to', 'is before from ($from)');
    }
  }

  /// The decoded JSON of [response], the planner's answer to [what], which
  /// must have one of the HTTP statuses [ok] (`200` by default; the create
  /// of an assignment is answered with `201`).
  static dynamic _decode(
    Response<String> response,
    String what, {
    Set<int> ok = const {200},
  }) {
    final status = response.statusCode;
    final body = (response.data ?? '').trimLeft();
    if (status == 403 && !ok.contains(status)) {
      throw SmartschoolPlannerAccessDeniedError(
        'The planner refused $what to the account (HTTP 403).',
      );
    }
    if (!ok.contains(status)) {
      throw SmartschoolPlannerError(
        'The planner answered $what with HTTP $status: ${_preview(body)}',
        statusCode: status,
      );
    }
    if (body.isEmpty) {
      throw SmartschoolPlannerError(
        'The planner answered $what with an empty body.',
      );
    }
    if (body.startsWith('<')) {
      throw SmartschoolPlannerError(
        'The planner answered $what with an HTML page instead of JSON: '
        '${_preview(body)}',
      );
    }
    try {
      return jsonDecode(body);
    } on FormatException catch (e) {
      throw SmartschoolPlannerError(
        'The planner answered $what with invalid JSON (${e.message}): '
        '${_preview(body)}',
      );
    }
  }

  static String _preview(String body, {int max = 160}) {
    final flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length <= max ? flat : '${flat.substring(0, max)}…';
  }
}

/// The period of an own element as the caller asks for it (an appointment,
/// [PlannerService.planMeeting] and [PlannerService.rescheduleMeeting],
/// #266; a to-do, [PlannerService.addToDo], #267): from [from] to [to], or
/// whole days with [wholeDay].
class _OwnPeriod {
  const _OwnPeriod._(this.from, this.to, this.wholeDay);

  /// The period from [from] to [to], checked: [to] after [from]; with
  /// [wholeDay], the days of [from] and [to] (in local time), from `00:00:00`
  /// of the first to `23:59:59` of the last, the last not before the first.
  /// Throws an [ArgumentError] for another one.
  factory _OwnPeriod.checked(
    DateTime from,
    DateTime to, {
    required bool wholeDay,
  }) {
    if (!wholeDay) {
      if (!to.isAfter(from)) {
        throw ArgumentError.value(to, 'to', 'is not after from ($from)');
      }
      return _OwnPeriod._(from, to, false);
    }
    final first = DateTime(from.year, from.month, from.day);
    final last = DateTime(to.year, to.month, to.day);
    if (last.isBefore(first)) {
      throw ArgumentError.value(to, 'to', 'is a day before from ($from)');
    }
    return _OwnPeriod._(
      first,
      DateTime(last.year, last.month, last.day, 23, 59, 59),
      true,
    );
  }

  final DateTime from;
  final DateTime to;
  final bool wholeDay;

  /// The first day, as the planner writes a day (`2027-05-12`).
  String get firstDay => PlannerService.formatDate(from);

  /// The last day, as the planner writes a day.
  String get lastDay => PlannerService.formatDate(to);

  /// The period as a write sends it: `{"dateTimeFrom", "dateTimeTo",
  /// "wholeDay"}`, as [PlannerService.formatDateTime] writes the times.
  Map<String, Object?> toWire() => {
    'dateTimeFrom': PlannerService.formatDateTime(from),
    'dateTimeTo': PlannerService.formatDateTime(to),
    'wholeDay': wholeDay,
  };

  /// The period for a message.
  String describe() => wholeDay
      ? firstDay == lastDay
            ? 'on $firstDay (whole day)'
            : 'from $firstDay to $lastDay (whole days)'
      : 'from ${PlannerService.formatDateTime(from)} to '
            '${PlannerService.formatDateTime(to)}';

  /// What is wrong with the period of [element] for this one, or `null`
  /// when it is this one: the same moments, or, for whole days, whole days
  /// from the same first to the same last day as the planner writes them
  /// (it keeps an appointment's whole day at its own hours, `08:00` to
  /// `08:30` live, and a to-do's at `00:00:00` to `23:59:59`).
  String? problemOf(PlannedElement element) {
    final period = element.period;
    if (wholeDay) {
      if (!period.wholeDay) {
        return 'from ${period.from} to ${period.to}, not whole days';
      }
      final answerFrom = PlannerService._periodDay(element, 'dateTimeFrom');
      final answerTo = PlannerService._periodDay(element, 'dateTimeTo');
      if (answerFrom != firstDay || answerTo != lastDay) {
        return 'over the whole days from $answerFrom to $answerTo';
      }
      return null;
    }
    if (period.wholeDay) {
      return 'over whole days (${period.from} - ${period.to})';
    }
    if (!period.from.isAtSameMomentAs(from) ||
        !period.to.isAtSameMomentAs(to)) {
      return 'from ${period.from} to ${period.to}';
    }
    return null;
  }
}
