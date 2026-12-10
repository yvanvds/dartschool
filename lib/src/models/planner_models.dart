/// Models for Smartschool's **planner** (Planner): the calendars it shows (of
/// a user, a class or a location), the elements planned in them (lessons,
/// assignments, timetable slots, ...), the full detail of one element, the
/// school's assignment types and the workload of a class.
///
/// The planner's IDs are strings, and come in two forms:
/// - a calendar ID, the platform ID and the ID joined by `_`: a user
///   `{platformId}_{userId}_{coaccount}` (`4069_146_0`, the whole
///   `authenticatedUser.id` of the session, not the `SmartschoolUser.id`,
///   which is only its middle part), a class `{platformId}_{groupId}`
///   (`4069_2001`), a location `{platformId}_{itemId}`;
/// - the ID of a planned element, a course or a location: a UUID, with the
///   platform ID in a field of its own (`platformId`).
///
/// [PlannerUser.calendar], [PlannerGroup.calendar] and
/// [PlannerLocation.calendar] give the calendar of a user, class or location
/// that an element names; [PlannerSearchResult.calendar] that of a user,
/// class or location found by name. `PlannerService.getCalendar` names a
/// calendar by its ID, as a [PlannerSearchResult], or tells that the planner
/// does not know it (#127).
library;

import '../exceptions.dart';
import 'goal_models.dart';
import 'teaching_assignment_models.dart';

// ---------------------------------------------------------------------------
// Calendars
// ---------------------------------------------------------------------------

/// The kind of calendar the planner shows: the `{calendarType}` of
/// `/planner/api/v1/planned-elements/{calendarType}/{calendarId}`.
enum PlannerCalendarType {
  /// The planner of a user (a teacher, or the account itself).
  user('user'),

  /// The planner of a class: the elements of all its teachers.
  group('group'),

  /// The planner of a location (a room).
  location('location');

  const PlannerCalendarType(this.wireName);

  /// The name in the planner's URL (`user`, `group`, `location`).
  final String wireName;
}

/// A calendar of the planner: the planner of a user, a class or a location,
/// as `/planner/main/user/...`, `/planner/main/group/...` and
/// `/planner/main/location/...` show it.
///
/// ```dart
/// final me = await planner.ownCalendar();      // PlannerCalendar.user('4069_146_0')
/// final klas = PlannerCalendar.group('4069_2001');
/// final room = element.locations.first.calendar; // PlannerCalendar.location('4069_<uuid>')
/// ```
///
/// The constructors check the form of the ID (see the library comment) and
/// throw an [ArgumentError] for another one, before anything is sent:
/// Smartschool answers a location's bare UUID with `400`, and a bare user ID
/// (the `SmartschoolUser.id`) is not a planner ID.
class PlannerCalendar {
  const PlannerCalendar._(this.type, this.id);

  /// The calendar of [type] with ID [id]; see [PlannerCalendar.user],
  /// [PlannerCalendar.group] and [PlannerCalendar.location].
  factory PlannerCalendar(PlannerCalendarType type, String id) =>
      switch (type) {
        PlannerCalendarType.user => PlannerCalendar.user(id),
        PlannerCalendarType.group => PlannerCalendar.group(id),
        PlannerCalendarType.location => PlannerCalendar.location(id),
      };

  /// The planner of user [id], the whole user ID
  /// `{platformId}_{userId}_{coaccount}` (`4069_146_0`; a co-account ends in
  /// its own number, such as `_1`).
  factory PlannerCalendar.user(String id) {
    if (!_userId.hasMatch(id)) {
      throw ArgumentError.value(
        id,
        'id',
        'not a planner user ID {platformId}_{userId}_{coaccount} (such as '
            '4069_146_0)',
      );
    }
    return PlannerCalendar._(PlannerCalendarType.user, id);
  }

  /// The planner of class [id], `{platformId}_{groupId}` (`4069_2001`). It
  /// holds the elements of all teachers of the class.
  factory PlannerCalendar.group(String id) =>
      PlannerCalendar._(PlannerCalendarType.group, _checkedId(id, 'group'));

  /// The planner of location [id], `{platformId}_{itemId}` (see
  /// [PlannerLocation.calendar]); the bare item ID is refused.
  factory PlannerCalendar.location(String id) => PlannerCalendar._(
    PlannerCalendarType.location,
    _checkedId(id, 'location'),
  );

  /// The kind of calendar.
  final PlannerCalendarType type;

  /// The calendar ID, as the planner's URL holds it.
  final String id;

  static final _userId = RegExp(r'^\d+_\d+_\d+$');
  static final _platformPrefixedId = RegExp(r'^\d+_[^\s/?#]+$');

  static String _checkedId(String id, String kind) {
    if (!_platformPrefixedId.hasMatch(id)) {
      throw ArgumentError.value(
        id,
        'id',
        'not a planner $kind ID {platformId}_{id} (the platform ID, an '
            'underscore and the ID)',
      );
    }
    return id;
  }

  @override
  bool operator ==(Object other) =>
      other is PlannerCalendar && other.type == type && other.id == id;

  @override
  int get hashCode => Object.hash(type, id);

  @override
  String toString() => 'PlannerCalendar(${type.wireName}: $id)';
}

// ---------------------------------------------------------------------------
// Search
// ---------------------------------------------------------------------------

/// What a [PlannerSearchResult] found: a user, a class (group), a location,
/// or something else.
enum PlannerSearchResultKind {
  /// A user (`identifier.type` `user`): a teacher, a pupil or a co-account;
  /// the answer does not tell them apart.
  user,

  /// A group (`identifier.type` `group`), such as a class.
  group,

  /// A location (a room): an item of the location module (`location` in
  /// `origin.modules`; `identifier.type` `mini-db-2` on the live site).
  location,

  /// Something this library cannot map to a calendar.
  /// [PlannerSearchResult.typeName] holds the planner's type.
  other,
}

/// A hit of the planner's search ("Zoek een planner"): a user, a class or a
/// location whose name holds the text, with its calendar.
///
/// Returned by `PlannerService.searchCalendars`. Read the calendar with
/// `PlannerService.getPlannedElements(result.calendar!, ...)`.
///
/// `PlannerService.getCalendar` returns one too: the calendar it was given,
/// named by its ID, in the same form (#127).
///
/// Users are not told apart: teachers, pupils and co-accounts come in the
/// same form. A co-account has an ID of its own (ending in its number, such
/// as `_1`) and a [description] such as `Interimaris van ...`. To keep
/// teachers only, compare the user ID (the middle part of the calendar ID)
/// with a list of teachers, such as `SkoreService.getTeachers()`.
class PlannerSearchResult {
  /// The planner's ID of what was found (`identifier.id`): the calendar ID
  /// for a user, a class or a location.
  final String id;

  /// The planner's type of what was found (`identifier.type`: `user`,
  /// `group`, `mini-db-2`, ...), also for a type this library does not know.
  final String typeName;

  /// What was found; [PlannerSearchResultKind.other] for a hit this library
  /// cannot map to a calendar.
  final PlannerSearchResultKind kind;

  /// The calendar of what was found, with [id]; `null` when [kind] is
  /// [PlannerSearchResultKind.other].
  final PlannerCalendar? calendar;

  /// The name (`origin.name`): a user first name first (`Jan Janssens`), a
  /// class (`6A1`), a room (`101`). The [title] when the planner gave no
  /// name.
  final String name;

  /// The hit as the planner's search list shows it (the `title` parts
  /// joined): a user last name first (`Janssens Jan`). For a pupil, the list
  /// seen live adds the class (`Janssens Lotte • 6A1`).
  final String title;

  /// More about the hit, `""` when there is none: the `origin.description`
  /// (a class's full name, `Interimaris van ...` for a co-account), or else
  /// the description the search list shows (`Locatie` for a room).
  final String description;

  /// The URL of a user's picture, or `null`.
  final String? pictureUrl;

  /// The icon the search list shows (`briefcase` for a class), or `null`.
  final String? icon;

  /// Whether the planner counts what was found as deleted
  /// (`state.deleted.isDeleted`): a user who left the school.
  ///
  /// The search leaves deleted users out (the service does not send the
  /// planner's `include-deleted` option), so its hits are not deleted;
  /// `PlannerService.getCalendar` names a deleted user too, with this set
  /// (seen live, 2026-10-05, #127).
  final bool isDeleted;

  /// The hit as the planner gave it (decoded JSON, read-only), for the
  /// fields this model does not cover.
  final Map<String, dynamic> raw;

  const PlannerSearchResult({
    required this.id,
    required this.typeName,
    required this.kind,
    required this.name,
    this.calendar,
    this.title = '',
    this.description = '',
    this.pictureUrl,
    this.icon,
    this.isDeleted = false,
    this.raw = const {},
  });

  /// Parses a hit as the planner's search gives it. Throws a
  /// [SmartschoolPlannerError] when it lacks its `identifier` (`id` and
  /// `type`), holds a part in an unknown shape, or has a user, class or
  /// location ID that is not a calendar ID.
  factory PlannerSearchResult.fromJson(Map<String, dynamic> json) {
    final identifier = _map(json['identifier'], 'the identifier of a hit');
    final id = _requiredString(identifier, 'id', 'a hit');
    final what = 'hit $id';
    final typeName = _requiredString(identifier, 'type', what);
    final origin =
        _optionalMap(json['origin'], 'the origin of $what') ??
        const <String, dynamic>{};
    final graphic =
        _optionalMap(json['graphic'], 'the graphic of $what') ??
        const <String, dynamic>{};
    final graphicValue = _optionalString(graphic['value']);
    final modules = _list(origin['modules'], 'the modules of $what');

    final kind = switch (typeName) {
      'user' => PlannerSearchResultKind.user,
      'group' => PlannerSearchResultKind.group,
      _ when modules.contains('location') => PlannerSearchResultKind.location,
      _ => PlannerSearchResultKind.other,
    };
    final PlannerCalendar? calendar;
    try {
      calendar = switch (kind) {
        PlannerSearchResultKind.user => PlannerCalendar.user(id),
        PlannerSearchResultKind.group => PlannerCalendar.group(id),
        PlannerSearchResultKind.location => PlannerCalendar.location(id),
        PlannerSearchResultKind.other => null,
      };
    } on ArgumentError {
      throw SmartschoolPlannerError(
        'The planner gave $what of type $typeName, whose ID is not a planner '
        '${kind.name} calendar ID.',
      );
    }

    final title = _parts(json['title'], 'the title of $what');
    final name = (_optionalString(origin['name']) ?? '').trim();
    final description = (_optionalString(origin['description']) ?? '').trim();
    final picture = _optionalString(origin['userPictureUrl']) ?? '';
    final state =
        _optionalMap(json['state'], 'the state of $what') ??
        const <String, dynamic>{};
    final deleted =
        _optionalMap(state['deleted'], 'the deleted state of $what') ??
        const <String, dynamic>{};
    return PlannerSearchResult(
      id: id,
      typeName: typeName,
      kind: kind,
      calendar: calendar,
      name: name.isEmpty ? title : name,
      title: title,
      description: description.isEmpty
          ? _parts(json['description'], 'the description of $what')
          : description,
      pictureUrl: picture.isNotEmpty
          ? picture
          : (graphic['type'] == 'image' ? graphicValue : null),
      icon: graphic['type'] == 'icon' ? graphicValue : null,
      isDeleted: _bool(deleted['isDeleted']),
      raw: Map.unmodifiable(json),
    );
  }

  @override
  String toString() =>
      'PlannerSearchResult($typeName $id, $name'
      '${description.isEmpty ? '' : ' ($description)'}'
      '${isDeleted ? ', deleted' : ''})';
}

/// The text of a list of highlighted parts (`[{"part": "6A", "isHighlighted":
/// true}, ...]`), joined and trimmed.
String _parts(Object? value, String what) => [
  for (final part in _list(value, what))
    _optionalString(_map(part, 'a part of $what')['part']) ?? '',
].join().trim();

// ---------------------------------------------------------------------------
// Element types
// ---------------------------------------------------------------------------

/// The type of a planned element (`plannedElementType`), as the planner's
/// web client names them.
///
/// Only [lesson], [assignment], [placeholder], [lessonCluster],
/// [lessonClusterMoment] (#230), [meeting] (#266) and [toDo] (#267) were
/// seen on the live site; the others are the web client's constants. A type
/// this library does not know is [other]; [PlannedElement.typeName] keeps
/// its name.
enum PlannedElementType {
  /// A lesson (`planned-lessons`): a "lesfiche" in a lesson hour.
  lesson('planned-lessons'),

  /// An assignment (`planned-assignments`): a test, a task, something to
  /// bring along; with a [PlannedElement.assignmentType].
  assignment('planned-assignments'),

  /// A timetable slot (`planned-placeholders`): one per teacher per lesson
  /// hour, with the classes, the course and the room, but no name.
  placeholder('planned-placeholders'),

  /// An own to-do (`planned-to-dos`, "Eigen to-do" in the planner's `+`
  /// menu, #267): a task of the user, on a date, which the planner's to-do
  /// column shows; done or not ([PlannedElement.isResolved]). Only its
  /// organiser, the user, is in it (`PlannerService.addToDo`,
  /// `PlannerService.getToDos`).
  toDo('planned-to-dos'),

  /// `planned-school-activities`.
  schoolActivity('planned-school-activities'),

  /// An own appointment (`planned-meetings`, "Afspraak" in the planner's
  /// `+` menu, #266): not a lesson and not tied to a lesson hour, such as an
  /// exam supervision or a staff meeting, in the calendars it names (the
  /// user's own, for one of `PlannerService.planMeeting`). Its
  /// [PlannedElement.isPrivate] says whether it is private.
  meeting('planned-meetings'),

  /// `planned-lesson-free-days`.
  lessonFreeDay('planned-lesson-free-days'),

  /// `planned-generics`.
  generic('planned-generics'),

  /// `planned-activities`.
  activity('planned-activities'),

  /// `planned-routines`.
  routine('planned-routines'),

  /// `planned-partner-elements`.
  partnerElement('planned-partner-elements'),

  /// A lesson cluster of a teaching assignment planned for classes over a
  /// period (`planned-lesson-clusters`, #230): a [PlannedLessonCluster].
  lessonCluster('planned-lesson-clusters'),

  /// A lesson hour in the period of a planned lesson cluster
  /// (`planned-lesson-cluster-moments`, #230), which the calendar lists
  /// instead of the timetable slot; its
  /// [PlannedElement.plannedLessonClusters] names the planned clusters.
  lessonClusterMoment('planned-lesson-cluster-moments'),

  /// A lesfiche of a planned lesson cluster
  /// (`planned-lesson-cluster-lessons`, in its
  /// [PlannedLessonCluster.plannedContent]).
  lessonClusterLesson('planned-lesson-cluster-lessons'),

  /// `planned-lesson-cluster-assignments`.
  lessonClusterAssignment('planned-lesson-cluster-assignments'),

  /// `planned-merged-teaching-moments`.
  mergedTeachingMoment('planned-merged-teaching-moments'),

  /// A type this library does not know. [PlannedElement.typeName] holds the
  /// planner's name for it.
  other(null);

  const PlannedElementType(this.wireName);

  /// The planner's name of the type (`planned-lessons`), or `null` for
  /// [other].
  final String? wireName;

  /// The type the planner calls [wireName], or [other] when this library
  /// does not know it.
  static PlannedElementType fromWire(String wireName) {
    for (final type in values) {
      if (type.wireName == wireName) return type;
    }
    return other;
  }
}

// ---------------------------------------------------------------------------
// Parts of an element
// ---------------------------------------------------------------------------

/// When a planned element takes place (`period`).
class PlannerPeriod {
  /// The start, in the local time of this machine. The planner gives it with
  /// the school's offset from UTC (`2026-10-05T08:30:00+02:00`).
  final DateTime from;

  /// The end, in the local time of this machine.
  final DateTime to;

  /// Whether the element takes the whole day.
  final bool wholeDay;

  /// Whether the element is a deadline (`true` for an assignment: due at
  /// [from]).
  final bool deadline;

  const PlannerPeriod({
    required this.from,
    required this.to,
    this.wholeDay = false,
    this.deadline = false,
  });

  factory PlannerPeriod.fromJson(Map<String, dynamic> json) => PlannerPeriod(
    from: _dateTime(json['dateTimeFrom'], 'the start of a period'),
    to: _dateTime(json['dateTimeTo'], 'the end of a period'),
    wholeDay: _bool(json['wholeDay']),
    deadline: _bool(json['deadline']),
  );

  @override
  String toString() =>
      'PlannerPeriod($from - $to${wholeDay ? ', whole day' : ''}'
      '${deadline ? ', deadline' : ''})';
}

/// A user an element names: an organiser (the teacher) or a participant.
class PlannerUser {
  /// The planner's user ID, `{platformId}_{userId}_{coaccount}`
  /// (`4069_1002_0`).
  final String id;

  /// The name, first name first (`name.startingWithFirstName`).
  final String name;

  /// The name, last name first (`name.startingWithLastName`).
  final String nameLastFirst;

  /// The URL of the user's picture, or `null` when the planner gave none.
  final String? pictureUrl;

  /// Whether the user was deleted.
  final bool isDeleted;

  const PlannerUser({
    required this.id,
    required this.name,
    this.nameLastFirst = '',
    this.pictureUrl,
    this.isDeleted = false,
  });

  factory PlannerUser.fromJson(Map<String, dynamic> json) {
    final names = _optionalMap(json['name'], 'the name of a user') ?? const {};
    return PlannerUser(
      id: _requiredString(json, 'id', 'a user'),
      name: (_optionalString(names['startingWithFirstName']) ?? '').trim(),
      nameLastFirst: (_optionalString(names['startingWithLastName']) ?? '')
          .trim(),
      pictureUrl: _optionalString(json['pictureUrl']),
      isDeleted: _bool(json['deleted']),
    );
  }

  /// The planner of this user.
  PlannerCalendar get calendar => PlannerCalendar.user(id);

  @override
  String toString() => 'PlannerUser($id, $name)';
}

/// A group an element names: typically a class whose pupils take part.
class PlannerGroup {
  /// The planner's group ID, `{platformId}_{groupId}` (`4069_2001`).
  final String id;

  /// The platform (school) the group belongs to.
  final int platformId;

  /// The group's name (`6A1`).
  final String name;

  /// The kind of group as the planner gives it (`K` for a class).
  final String type;

  /// The icon the planner shows for the group (`briefcase`), or `null`.
  final String? icon;

  const PlannerGroup({
    required this.id,
    required this.platformId,
    required this.name,
    this.type = '',
    this.icon,
  });

  factory PlannerGroup.fromJson(Map<String, dynamic> json) => PlannerGroup(
    id: _requiredString(json, 'id', 'a group'),
    platformId: _requiredInt(json, 'platformId', 'a group'),
    name: (_optionalString(json['name']) ?? '').trim(),
    type: _optionalString(json['type']) ?? '',
    icon: _optionalString(json['icon']),
  );

  /// The planner of this group (for a class: the elements of all its
  /// teachers).
  PlannerCalendar get calendar => PlannerCalendar.group(id);

  @override
  String toString() => 'PlannerGroup($id, $name)';
}

/// A course an element is about.
class PlannerCourse {
  /// The course ID (a UUID).
  final String id;

  /// The platform (school) the course belongs to.
  final int platformId;

  /// The course name (`wiskunde`).
  final String name;

  /// The timetable codes of the course (`WISKU`, `WISKU1`).
  final List<String> scheduleCodes;

  /// The icon the planner shows for the course, or `null`.
  final String? icon;

  /// The ID of the course's cluster (`courseCluster.id`), or `null`.
  final int? clusterId;

  /// The name of the course's cluster (`Wiskunde`), or `null`.
  final String? clusterName;

  /// Whether the course is visible.
  final bool isVisible;

  const PlannerCourse({
    required this.id,
    required this.platformId,
    required this.name,
    this.scheduleCodes = const [],
    this.icon,
    this.clusterId,
    this.clusterName,
    this.isVisible = true,
  });

  factory PlannerCourse.fromJson(Map<String, dynamic> json) {
    final cluster = _optionalMap(json['courseCluster'], 'a course cluster');
    return PlannerCourse(
      id: _requiredString(json, 'id', 'a course'),
      platformId: _requiredInt(json, 'platformId', 'a course'),
      name: (_optionalString(json['name']) ?? '').trim(),
      scheduleCodes: [
        for (final code in _list(json['scheduleCodes'], 'schedule codes'))
          if (_optionalString(code) case final String text) text,
      ],
      icon: _optionalString(json['icon']),
      clusterId: cluster == null ? null : _optionalInt(cluster['id']),
      clusterName: cluster == null ? null : _optionalString(cluster['name']),
      isVisible: json['isVisible'] == null || _bool(json['isVisible']),
    );
  }

  @override
  String toString() => 'PlannerCourse($id, $name)';
}

/// A location an element takes place in: a room of the school's list of
/// locations (`mini-db-item`), which has a calendar of its own, or a text
/// location ([isText], #268), a free text such as `Sporthal` that the
/// planner's location picker also takes.
class PlannerLocation {
  /// The [type] of a text location (`text`, #268).
  static const textType = 'text';

  /// The [type] of a room of the school's list of locations
  /// (`mini-db-item`).
  static const roomType = 'mini-db-item';

  /// The location's item ID (a UUID). Its calendar ID is
  /// `{platformId}_{id}`: see [calendar]. `""` for a text location, which
  /// has no ID.
  final String id;

  /// The platform (school) the location belongs to (`0` for a text location
  /// made with [PlannerLocation.text]).
  final int platformId;

  /// The name of that platform (the school's name).
  final String platformName;

  /// The location's number, `""` when it has none.
  final String number;

  /// The location's title (the room, such as `101`); for a text location,
  /// its text (the planner's `text`).
  final String title;

  /// The icon the planner shows for the location, or `null`.
  final String? icon;

  /// The kind of location as the planner gives it: [roomType]
  /// (`mini-db-item`) for a room, [textType] (`text`) for a text location.
  /// A write sends a location of another or no type as a room.
  final String type;

  /// Whether the location can be chosen for an element.
  final bool selectable;

  const PlannerLocation({
    required this.id,
    required this.platformId,
    required this.title,
    this.platformName = '',
    this.number = '',
    this.icon,
    this.type = '',
    this.selectable = false,
  });

  /// A text location (#268): [text], not a room of the school's list, as
  /// the planner's location picker takes one (`{"text", "type": "text"}`).
  /// It shows with the element, but has no calendar of its own: no one sees
  /// the element in a room's calendar for it.
  const PlannerLocation.text(String text, {this.platformId = 0})
    : id = '',
      title = text,
      platformName = '',
      number = '',
      icon = null,
      type = textType,
      selectable = false;

  factory PlannerLocation.fromJson(Map<String, dynamic> json) {
    final type = _optionalString(json['type']) ?? '';
    if (type == textType) {
      // A text location has no ID and no title, only its text (seen live,
      // 2026-12-10, #268).
      return PlannerLocation(
        id: _optionalString(json['id']) ?? '',
        platformId: _optionalInt(json['platformId']) ?? 0,
        platformName: _optionalString(json['platformName']) ?? '',
        title: (_optionalString(json['text']) ?? '').trim(),
        type: type,
      );
    }
    return PlannerLocation(
      id: _requiredString(json, 'id', 'a location'),
      platformId: _requiredInt(json, 'platformId', 'a location'),
      platformName: _optionalString(json['platformName']) ?? '',
      number: _optionalString(json['number']) ?? '',
      title: (_optionalString(json['title']) ?? '').trim(),
      icon: _optionalString(json['icon']),
      type: type,
      selectable: _bool(json['selectable']),
    );
  }

  /// Whether this is a text location ([textType], #268): a free text, not a
  /// room of the school's list, without an [id] or a [calendar].
  bool get isText => type == textType;

  /// The planner of this location: calendar ID `{platformId}_{id}`.
  ///
  /// Throws a [StateError] for a text location ([isText]), which has no
  /// calendar.
  PlannerCalendar get calendar {
    if (isText) {
      throw StateError(
        'The text location "$title" is not a room of the school: it has no '
        'calendar.',
      );
    }
    return PlannerCalendar.location('${platformId}_$id');
  }

  @override
  String toString() =>
      isText ? 'PlannerLocation(text: $title)' : 'PlannerLocation($id, $title)';
}

/// The type of an assignment (`assignmentType`): a school's kind of test or
/// task, such as `Kleine Overhoring` (`KO`).
///
/// The school's types are listed by `PlannerService.getAssignmentTypes`; a
/// planned assignment names its own ([PlannedElement.assignmentType]), and a
/// workload setting the types it allows
/// ([PlannerWorkloadSetting.allowedAssignmentTypes]).
class PlannerAssignmentType {
  /// The type ID (a UUID).
  final String id;

  /// The platform (school) of the type, or `null` when the planner left it
  /// out (it does inside a planned element).
  final int? platformId;

  /// The type's name (`Kleine Overhoring`).
  final String name;

  /// The type's abbreviation (`KO`).
  final String abbreviation;

  /// Whether the type is visible.
  final bool isVisible;

  /// When an assignment of this type is due by default (`deadline`).
  final String defaultTiming;

  /// The type's weight in the planner's workload, as the school set it (`0`
  /// when it set none).
  final num weight;

  const PlannerAssignmentType({
    required this.id,
    required this.name,
    this.platformId,
    this.abbreviation = '',
    this.isVisible = true,
    this.defaultTiming = '',
    this.weight = 0,
  });

  factory PlannerAssignmentType.fromJson(Map<String, dynamic> json) {
    final weight = json['weight'];
    return PlannerAssignmentType(
      id: _requiredString(json, 'id', 'an assignment type'),
      platformId: _optionalInt(json['platformId']),
      name: (_optionalString(json['name']) ?? '').trim(),
      abbreviation: (_optionalString(json['abbreviation']) ?? '').trim(),
      isVisible: json['isVisible'] == null || _bool(json['isVisible']),
      defaultTiming: _optionalString(json['defaultTiming']) ?? '',
      weight: weight is num ? weight : num.tryParse('${weight ?? ''}') ?? 0,
    );
  }

  @override
  String toString() =>
      'PlannerAssignmentType($id, $name${abbreviation.isEmpty ? '' : ' '
                '($abbreviation)'})';
}

/// What the authenticated user may do with a planned element
/// (`capabilities`), as the planner tells it.
///
/// [flags] holds every `canUser...` flag by its name; the getters give the
/// common ones. A flag the planner left out reads as `false`.
class PlannedElementCapabilities {
  /// Every `canUser...` flag of the element, by its name (`canUserEdit`).
  final Map<String, bool> flags;

  /// The properties of the element the user may see (the names that
  /// `canUserSeeProperties` sets to `true`, such as `privateInfo`).
  final Set<String> visibleProperties;

  const PlannedElementCapabilities({
    this.flags = const {},
    this.visibleProperties = const {},
  });

  factory PlannedElementCapabilities.fromJson(Map<String, dynamic> json) {
    final flags = <String, bool>{};
    for (final MapEntry(:key, :value) in json.entries) {
      if (value is bool) flags[key] = value;
    }
    final seen = _optionalMap(
      json['canUserSeeProperties'],
      'the visible properties of an element',
    );
    return PlannedElementCapabilities(
      flags: Map.unmodifiable(flags),
      visibleProperties: Set.unmodifiable({
        for (final MapEntry(:key, :value) in (seen ?? const {}).entries)
          if (value == true) key,
      }),
    );
  }

  /// Flag [name] (such as `canUserChangeLabels`); `false` when the planner
  /// left it out.
  bool can(String name) => flags[name] ?? false;

  /// `canUserEdit`.
  bool get canEdit => can('canUserEdit');

  /// `canUserRename`.
  bool get canRename => can('canUserRename');

  /// `canUserReplace`: for a timetable slot, whether it can be filled.
  bool get canReplace => can('canUserReplace');

  /// `canUserReschedule`.
  bool get canReschedule => can('canUserReschedule');

  /// `canUserChangePublicInfo`.
  bool get canChangePublicInfo => can('canUserChangePublicInfo');

  /// `canUserChangePrivateInfo`.
  bool get canChangePrivateInfo => can('canUserChangePrivateInfo');

  /// `canUserTrash`.
  bool get canTrash => can('canUserTrash');

  /// `canUserDelete`.
  bool get canDelete => can('canUserDelete');

  /// `canUserResolve`: for a to-do, whether it can be marked done and not
  /// done (#267).
  bool get canResolve => can('canUserResolve');

  @override
  String toString() =>
      'PlannedElementCapabilities('
      '${[for (final MapEntry(:key, :value) in flags.entries)
        if (value) key].join(', ')})';
}

// ---------------------------------------------------------------------------
// Labels, attachments and weblinks
// ---------------------------------------------------------------------------

/// A label of a planned element: a school label (such as `JAAR 6` or
/// `TRIMESTER 1`) or one of the teacher's own.
///
/// In [PlannedElementDetail.labels]. The planner gives the same label object
/// as the Lesfiches module (`LessonContentLabel`): a lesson planned from a
/// lesfiche gets the lesfiche's labels.
class PlannerLabel {
  /// The label ID (`id`): the platform ID and a UUID for a school label
  /// (`4069_<uuid>`), the owner's whole user ID and a UUID for an own label
  /// (`4069_146_0_<uuid>`).
  final String id;

  /// The text of the label (`JAAR 6`).
  final String text;

  /// The colour the planner shows the label in (`aqua`, `yellow`, `steel`),
  /// or `null` when it gave none.
  final String? color;

  /// The kind of label (`type`): `platform` for a label of the school, `user`
  /// for one of the teacher's own; `""` when the planner gave none.
  final String type;

  /// Whether the label is visible.
  final bool isVisible;

  const PlannerLabel({
    required this.id,
    required this.text,
    this.color,
    this.type = '',
    this.isVisible = true,
  });

  /// Parses a label as the planner gives it. Throws a
  /// [SmartschoolPlannerError] when it lacks its `id`.
  factory PlannerLabel.fromJson(Map<String, dynamic> json) => PlannerLabel(
    id: _requiredString(json, 'id', 'a label'),
    text: (_optionalString(json['text']) ?? '').trim(),
    color: _optionalString(json['color']),
    type: _optionalString(json['type']) ?? '',
    isVisible: json['isVisible'] == null || _bool(json['isVisible']),
  );

  /// Whether this is a label of the school (`type` `platform`).
  bool get isSchoolLabel => type == 'platform';

  @override
  String toString() => 'PlannerLabel($text)';
}

/// From when pupils see an attachment or a weblink of a planned element: the
/// option the teacher chose for it ("Vanaf wanneer zien leerlingen dit?").
///
/// Only [always] was seen on the live site; the others are the web client's
/// options. An option this library does not know is [other];
/// [PlannerVisibility.optionName] keeps its name.
enum PlannerVisibilityOption {
  /// Pupils always see it (`always`).
  always('always'),

  /// Pupils never see it (`never`).
  never('never'),

  /// Pupils see it from the start of the lesson or assignment (`at-start`).
  atStart('at-start'),

  /// Pupils see it from the end of the lesson or assignment (`at-end`).
  atEnd('at-end'),

  /// Pupils see it a number of days after the end of the lesson or
  /// assignment (`days-after-end`; the number is
  /// [PlannerVisibility.daysAfterEnd]).
  daysAfterEnd('days-after-end'),

  /// An option this library does not know. [PlannerVisibility.optionName]
  /// holds the planner's name for it.
  other(null);

  const PlannerVisibilityOption(this.wireName);

  /// The planner's name of the option (`days-after-end`), or `null` for
  /// [other].
  final String? wireName;

  /// The option the planner calls [wireName], or [other] when this library
  /// does not know it.
  static PlannerVisibilityOption fromWire(String wireName) {
    for (final option in values) {
      if (option.wireName == wireName) return option;
    }
    return other;
  }
}

/// From when pupils see an attachment or a weblink of a planned element
/// (`visibility`: `{"option": "always", "daysAfterEnd": null}`).
class PlannerVisibility {
  /// The option; [PlannerVisibilityOption.other] for one this library does
  /// not know (see [optionName]).
  final PlannerVisibilityOption option;

  /// The planner's name of the option (`always`), also for one this library
  /// does not know; `""` when the planner gave none.
  final String optionName;

  /// For [PlannerVisibilityOption.daysAfterEnd]: after how many days pupils
  /// see it; `null` when the planner gave no number (it gives `null` for the
  /// other options).
  final int? daysAfterEnd;

  const PlannerVisibility({
    required this.option,
    required this.optionName,
    this.daysAfterEnd,
  });

  /// Parses a visibility as the planner gives it. A missing or unknown
  /// `option` is [PlannerVisibilityOption.other].
  factory PlannerVisibility.fromJson(Map<String, dynamic> json) {
    final optionName = (_optionalString(json['option']) ?? '').trim();
    return PlannerVisibility(
      option: PlannerVisibilityOption.fromWire(optionName),
      optionName: optionName,
      daysAfterEnd: _optionalInt(json['daysAfterEnd']),
    );
  }

  @override
  String toString() =>
      'PlannerVisibility($optionName'
      '${daysAfterEnd == null ? '' : ', $daysAfterEnd days'})';
}

/// A file attached to a planned element (a "bijlage"), in
/// [PlannedElementDetail.attachments].
///
/// The planner gives it as `{id, fileName, fileSize, mimeType, visibility}`
/// (seen live, 2026-10-03). The library does not download it.
class PlannerAttachment {
  /// The attachment ID (a UUID).
  final String id;

  /// The file name (`fileName`, such as `rubriek.docx`), as the planner gave
  /// it; `""` when it gave none.
  final String name;

  /// The size of the file in bytes (`fileSize`), or `null` when the planner
  /// gave none.
  final int? size;

  /// The MIME type of the file (`mimeType`), or `null` when the planner gave
  /// none.
  final String? mimeType;

  /// From when pupils see the file, or `null` when the planner gave no
  /// visibility.
  final PlannerVisibility? visibility;

  const PlannerAttachment({
    required this.id,
    required this.name,
    this.size,
    this.mimeType,
    this.visibility,
  });

  /// Parses an attachment as the planner gives it. Throws a
  /// [SmartschoolPlannerError] when it lacks its `id` or holds a part in an
  /// unknown shape.
  factory PlannerAttachment.fromJson(Map<String, dynamic> json) {
    final id = _requiredString(json, 'id', 'an attachment');
    final visibility = _optionalMap(
      json['visibility'],
      'the visibility of attachment $id',
    );
    return PlannerAttachment(
      id: id,
      name: _optionalString(json['fileName']) ?? '',
      size: _optionalInt(json['fileSize']),
      mimeType: _optionalString(json['mimeType']),
      visibility: visibility == null
          ? null
          : PlannerVisibility.fromJson(visibility),
    );
  }

  @override
  String toString() =>
      'PlannerAttachment($id, $name${size == null ? '' : ', $size bytes'})';
}

/// A weblink of a planned element, in [PlannedElementDetail.weblinks]: a
/// named link to a web page.
///
/// The planner gives it as `{id, name, url, icon, visibility}`, as the
/// Lesfiches module does. A partner's weblink (`partnerWeblinks`, such as
/// BookWidgets) is not a [PlannerWeblink].
class PlannerWeblink {
  /// The weblink ID (a UUID).
  final String id;

  /// The name of the weblink (`Opdracht`); `""` when the planner gave none.
  final String name;

  /// The address of the web page it opens, as the planner gave it; `""`
  /// when it gave none.
  final String url;

  /// The icon the planner shows for the weblink (`earth`), or `null`.
  final String? icon;

  /// From when pupils see the weblink, or `null` when the planner gave no
  /// visibility.
  final PlannerVisibility? visibility;

  const PlannerWeblink({
    required this.id,
    required this.name,
    required this.url,
    this.icon,
    this.visibility,
  });

  /// Parses a weblink as the planner gives it. Throws a
  /// [SmartschoolPlannerError] when it lacks its `id` or holds a part in an
  /// unknown shape.
  factory PlannerWeblink.fromJson(Map<String, dynamic> json) {
    final id = _requiredString(json, 'id', 'a weblink');
    final visibility = _optionalMap(
      json['visibility'],
      'the visibility of weblink $id',
    );
    return PlannerWeblink(
      id: id,
      name: (_optionalString(json['name']) ?? '').trim(),
      url: _optionalString(json['url']) ?? '',
      icon: _optionalString(json['icon']),
      visibility: visibility == null
          ? null
          : PlannerVisibility.fromJson(visibility),
    );
  }

  @override
  String toString() => 'PlannerWeblink($name, $url)';
}

// ---------------------------------------------------------------------------
// Elements
// ---------------------------------------------------------------------------

/// An element of a planner calendar, as the calendar lists it: a lesson, an
/// assignment, a timetable slot (placeholder), ...
///
/// Returned by `PlannerService.getPlannedElements`. The full detail of an
/// element (with its info texts) is a [PlannedElementDetail], from
/// `PlannerService.getDetail`.
///
/// Do not keep the ID of a timetable slot ([PlannedElementType.placeholder])
/// for later: a slot that was filled and cleared again comes back with a new
/// ID. Find a slot again by its period, course and groups.
class PlannedElement {
  /// The element ID (a UUID).
  final String id;

  /// The platform (school) of the element.
  final int platformId;

  /// The element type; [PlannedElementType.other] for a type this library
  /// does not know (see [typeName]).
  final PlannedElementType type;

  /// The planner's name of the type (`planned-lessons`), also for a type this
  /// library does not know.
  final String typeName;

  /// The element's name (title), or `null` when it has none: a timetable
  /// slot (placeholder) has no name.
  final String? name;

  /// When the element takes place.
  final PlannerPeriod period;

  /// The users who organise the element: its teacher (`organisers.users`).
  final List<PlannerUser> organiserUsers;

  /// The groups that organise the element (`organisers.groups`).
  final List<PlannerGroup> organiserGroups;

  /// The users who take part (`participants.users`).
  final List<PlannerUser> participantUsers;

  /// The groups that take part: the classes (`participants.groups`).
  final List<PlannerGroup> participantGroups;

  /// Whether the authenticated user takes part in the element.
  final bool isParticipant;

  /// What the authenticated user may do with the element.
  final PlannedElementCapabilities capabilities;

  /// The icon of the element (`document_observation`), or `null`.
  final String? icon;

  /// The courses the element is about.
  final List<PlannerCourse> courses;

  /// The locations of the element: rooms, and text locations
  /// ([PlannerLocation.isText], #268), in the planner's order, which need
  /// not be the order they were sent in.
  final List<PlannerLocation> locations;

  /// The type of an assignment; `null` for other elements.
  final PlannerAssignmentType? assignmentType;

  /// The status of an assignment or a to-do (`unresolved`, or `resolved` once
  /// it is done); `null` for other elements. [isResolved] reads it.
  final String? resolvedStatus;

  /// Whether the element is pinned.
  final bool pinned;

  /// Whether the element is unconfirmed.
  final bool unconfirmed;

  /// The colour the planner shows the element in (`aqua-200`), or `null`.
  final String? color;

  /// For an appointment ([PlannedElementType.meeting], #266): whether it is
  /// private (`privacy` `private`, the "Privé" of the planner's form), which
  /// hides it from those who may see the user's calendar; `false` for any
  /// other privacy (`standard`, the default). `null` when the planner gives
  /// the element no privacy, as for a lesson or an assignment.
  final bool? isPrivate;

  /// For a moment of a planned lesson cluster
  /// ([PlannedElementType.lessonClusterMoment], #230): the clusters planned
  /// in it (`plannedLessonClusters`), in the short form (without
  /// [PlannedLessonCluster.lessonCluster]); `null` for other elements.
  final List<PlannedLessonCluster>? plannedLessonClusters;

  /// The element as the planner gave it (decoded JSON, read-only), for the
  /// fields these models do not cover.
  final Map<String, dynamic> raw;

  const PlannedElement({
    required this.id,
    required this.platformId,
    required this.type,
    required this.typeName,
    required this.period,
    this.name,
    this.organiserUsers = const [],
    this.organiserGroups = const [],
    this.participantUsers = const [],
    this.participantGroups = const [],
    this.isParticipant = false,
    this.capabilities = const PlannedElementCapabilities(),
    this.icon,
    this.courses = const [],
    this.locations = const [],
    this.assignmentType,
    this.resolvedStatus,
    this.pinned = false,
    this.unconfirmed = false,
    this.color,
    this.isPrivate,
    this.plannedLessonClusters,
    this.raw = const {},
  });

  /// A copy of [element], for [PlannedElementDetail].
  PlannedElement._copy(PlannedElement element)
    : id = element.id,
      platformId = element.platformId,
      type = element.type,
      typeName = element.typeName,
      name = element.name,
      period = element.period,
      organiserUsers = element.organiserUsers,
      organiserGroups = element.organiserGroups,
      participantUsers = element.participantUsers,
      participantGroups = element.participantGroups,
      isParticipant = element.isParticipant,
      capabilities = element.capabilities,
      icon = element.icon,
      courses = element.courses,
      locations = element.locations,
      assignmentType = element.assignmentType,
      resolvedStatus = element.resolvedStatus,
      pinned = element.pinned,
      unconfirmed = element.unconfirmed,
      color = element.color,
      isPrivate = element.isPrivate,
      plannedLessonClusters = element.plannedLessonClusters,
      raw = element.raw;

  /// Parses an element as the planner gives it. Throws a
  /// [SmartschoolPlannerError] when it lacks its `id`, `platformId`,
  /// `plannedElementType` or `period`, or holds a part in an unknown shape.
  factory PlannedElement.fromJson(Map<String, dynamic> json) {
    final id = _requiredString(json, 'id', 'a planned element');
    final what = 'planned element $id';
    final typeName = _requiredString(json, 'plannedElementType', what);
    final organisers =
        _optionalMap(json['organisers'], 'the organisers of $what') ??
        const <String, dynamic>{};
    final participants =
        _optionalMap(json['participants'], 'the participants of $what') ??
        const <String, dynamic>{};
    final assignmentType = _optionalMap(
      json['assignmentType'],
      'the assignment type of $what',
    );
    final name = _optionalString(json['name']);
    return PlannedElement(
      id: id,
      platformId: _requiredInt(json, 'platformId', what),
      type: PlannedElementType.fromWire(typeName),
      typeName: typeName,
      name: name,
      period: PlannerPeriod.fromJson(
        _map(json['period'], 'the period of $what'),
      ),
      organiserUsers: _objects(
        organisers['users'],
        'the organising users of $what',
        PlannerUser.fromJson,
      ),
      organiserGroups: _objects(
        organisers['groups'],
        'the organising groups of $what',
        PlannerGroup.fromJson,
      ),
      participantUsers: _objects(
        participants['users'],
        'the participating users of $what',
        PlannerUser.fromJson,
      ),
      participantGroups: _objects(
        participants['groups'],
        'the participating groups of $what',
        PlannerGroup.fromJson,
      ),
      isParticipant: _bool(json['isParticipant']),
      capabilities: PlannedElementCapabilities.fromJson(
        _optionalMap(json['capabilities'], 'the capabilities of $what') ??
            const {},
      ),
      icon: _optionalString(json['icon']),
      courses: _objects(
        json['courses'],
        'the courses of $what',
        PlannerCourse.fromJson,
      ),
      locations: _objects(
        json['locations'],
        'the locations of $what',
        PlannerLocation.fromJson,
      ),
      assignmentType: assignmentType == null
          ? null
          : PlannerAssignmentType.fromJson(assignmentType),
      resolvedStatus: _optionalString(json['resolvedStatus']),
      pinned: _bool(json['pinned']),
      unconfirmed: _bool(json['unconfirmed']),
      color: _optionalString(json['color']),
      isPrivate: json['privacy'] == null
          ? null
          : _optionalString(json['privacy']) == 'private',
      plannedLessonClusters: _optionalObjects(
        json['plannedLessonClusters'],
        'the planned lesson clusters of $what',
        PlannedLessonCluster.fromJson,
      ),
      raw: Map.unmodifiable(json),
    );
  }

  /// For a to-do ([PlannedElementType.toDo], #267) or an assignment: whether
  /// it is done (`resolvedStatus` `resolved`, the check mark of the planner's
  /// to-do column); `false` for another status (`unresolved`). `null` when
  /// the planner gives the element no status, as for a lesson.
  bool? get isResolved =>
      resolvedStatus == null ? null : resolvedStatus == 'resolved';

  @override
  String toString() =>
      'PlannedElement($typeName $id${name == null ? '' : ' "$name"'}, '
      '${period.from} - ${period.to})';
}

/// The full detail of one planned element: the [PlannedElement] fields, and
/// the info texts, labels, attachments, weblinks and other fields only the
/// detail holds.
///
/// Returned by `PlannerService.getPlannedElement` and `getDetail`. The detail
/// is up to date at once after a change in the planner; the calendar list
/// may still show the old state for a few seconds.
///
/// The partner weblinks and deeplinks of the element are only in [raw]
/// (`partnerWeblinks`, `deeplinks`); its learning goals are in [goals]
/// (#226).
class PlannedElementDetail extends PlannedElement {
  /// The old name of [privateInfo]: it held the same text in every answer
  /// seen. HTML; `""` when empty.
  final String info;

  /// The info that pupils do not see (HTML; `""` when empty). Not private to
  /// the organiser: other teachers who can read the element (for instance in
  /// the calendar of a class) see it too.
  final String privateInfo;

  /// The info that pupils see (HTML; `""` when empty).
  final String publicInfo;

  /// For an assignment: whether it was announced ("aankondigen"); `null` for
  /// other elements.
  final bool? isAnnounced;

  /// For an assignment: from when pupils see it (`visibility.afterDate`), in
  /// local time; `null` when the planner gave no such date.
  final DateTime? visibleFrom;

  /// For an assignment: whether a Skore evaluation is linked to it; `null`
  /// for other elements.
  final bool? hasLinkedEvaluation;

  /// For an assignment: when it was created, in local time; `null` when the
  /// planner gave no such date.
  final DateTime? dateCreated;

  /// The labels of the element (`labels`), school labels and own labels, in
  /// the planner's order: `[]` when it has none, `null` when the planner gave
  /// no labels for the element.
  final List<PlannerLabel>? labels;

  /// The files attached to the element (`attachments`), in the planner's
  /// order: `[]` when it has none, `null` when the planner gave no
  /// attachments for the element (it gives none for a timetable slot).
  final List<PlannerAttachment>? attachments;

  /// The weblinks of the element (`weblinks`), in the planner's order: `[]`
  /// when it has none, `null` when the planner gave no weblinks for the
  /// element (it gives none for a timetable slot).
  final List<PlannerWeblink>? weblinks;

  /// The learning goals of the element (`goals`, #226), in the planner's
  /// order: references to name with `GoalService.resolve`. `[]` when it has
  /// none, `null` when the planner gave no goals for the element. A lesson
  /// planned from a lesfiche gets the lesfiche's goals; an own lesson's are
  /// set with `PlannerService.changeGoals`.
  final List<LearningGoalRef>? goals;

  PlannedElementDetail._(
    super.element, {
    required this.info,
    required this.privateInfo,
    required this.publicInfo,
    this.isAnnounced,
    this.visibleFrom,
    this.hasLinkedEvaluation,
    this.dateCreated,
    this.labels,
    this.attachments,
    this.weblinks,
    this.goals,
  }) : super._copy();

  /// Parses the detail of an element as the planner gives it; see
  /// [PlannedElement.fromJson]. A planned lesson cluster
  /// (`planned-lesson-clusters`) is a [PlannedLessonCluster] (#230).
  factory PlannedElementDetail.fromJson(Map<String, dynamic> json) =>
      json['plannedElementType'] == PlannedElementType.lessonCluster.wireName
      ? PlannedLessonCluster.fromJson(json)
      : _parse(json);

  /// The detail of [json] as a plain [PlannedElementDetail], whatever its
  /// type.
  static PlannedElementDetail _parse(Map<String, dynamic> json) {
    final element = PlannedElement.fromJson(json);
    final what = 'planned element ${element.id}';
    final visibility = _optionalMap(
      json['visibility'],
      'the visibility of $what',
    );
    final visibleFrom = visibility?['afterDate'];
    final created = json['dateCreated'];
    return PlannedElementDetail._(
      element,
      info: _optionalString(json['info']) ?? '',
      privateInfo: _optionalString(json['privateInfo']) ?? '',
      publicInfo: _optionalString(json['publicInfo']) ?? '',
      isAnnounced: json['isAnnounced'] == null
          ? null
          : _bool(json['isAnnounced']),
      visibleFrom: visibleFrom == null
          ? null
          : _dateTime(visibleFrom, 'the visibility date of $what'),
      hasLinkedEvaluation: json['hasLinkedEvaluation'] == null
          ? null
          : _bool(json['hasLinkedEvaluation']),
      dateCreated: created == null
          ? null
          : _dateTime(created, 'the creation date of $what'),
      labels: _optionalObjects(
        json['labels'],
        'the labels of $what',
        PlannerLabel.fromJson,
      ),
      attachments: _optionalObjects(
        json['attachments'],
        'the attachments of $what',
        PlannerAttachment.fromJson,
      ),
      weblinks: _optionalObjects(
        json['weblinks'],
        'the weblinks of $what',
        PlannerWeblink.fromJson,
      ),
      goals: _optionalObjects(json['goals'], 'the goals of $what', (goal) {
        try {
          return LearningGoalRef.fromJson(goal);
        } on FormatException catch (e) {
          throw SmartschoolPlannerError(
            'The planner gave one of the goals of $what in an unknown shape: '
            '${e.message}',
          );
        }
      }),
    );
  }

  @override
  String toString() =>
      'PlannedElementDetail($typeName $id${name == null ? '' : ' "$name"'}, '
      '${period.from} - ${period.to})';
}

// ---------------------------------------------------------------------------
// A lesson cluster planned for a class over a period
// ---------------------------------------------------------------------------

/// A lesson cluster of a teaching assignment planned for classes over a
/// period (`planned-lesson-clusters`, #230), as the planner's "plan lesson
/// cluster" makes it: an element of type [PlannedElementType.lessonCluster]
/// with the [PlannedElementDetail] fields, and the link to the cluster it
/// was planned from ([lessonCluster]).
///
/// Unlike a lesson planned from a lesfiche (a copy, without a link), a
/// planned cluster **keeps its link** to the cluster of the Lesfiches
/// library: `TeachingAssignmentService` reads the cluster with
/// [lessonCluster], and `PlannerService.getPlannedLessonClustersOf` lists
/// where a cluster was planned.
///
/// Its [period] is whole days (`wholeDay`), from the start of the first day
/// to the end of the last (`23:59:59`). In that period the planner turns the
/// lesson hours of its classes and courses into
/// [PlannedElementType.lessonClusterMoment] elements, which
/// `PlannerService.getPlannedElements` lists instead of the timetable slots
/// ([PlannedElement.plannedLessonClusters] names the planned clusters of a
/// moment).
///
/// Returned by `PlannerService.planLessonCluster`,
/// `getPlannedLessonClusters` and `getPlannedLessonClustersOf`; `getDetail`
/// of a planned cluster returns one too.
class PlannedLessonCluster extends PlannedElementDetail {
  /// The cluster it was planned from (`lessonClusterId`,
  /// `lessonClusterPlatformId`, and its teaching assignment,
  /// `teachingAssignmentId`, `teachingAssignmentPlatformId`); `null` in the
  /// short form, which names no cluster (seen live, 2026-11-01): that of
  /// `PlannerService.getPlannedLessonClusters` and of a moment's
  /// [PlannedElement.plannedLessonClusters]. The detail (`getDetail`) and
  /// the answer to `planLessonCluster` have it, and
  /// `getPlannedLessonClustersOf` gives the short form with the cluster it
  /// was asked for.
  final LessonClusterRef? lessonCluster;

  /// Whether it is planned across courses (`isCrossCurricular`); the
  /// library only plans clusters that are not.
  final bool isCrossCurricular;

  /// What the planner planned of the cluster's content
  /// (`plannedLessonClusterContent`), as it gave it (read-only): an object
  /// per lesfiche of the cluster (`planned-lesson-cluster-lessons`, with
  /// its `position`, `name` and the IDs of the planned cluster, seen live),
  /// `[]` in the short form. How they are spread over the moments was not
  /// studied yet.
  final List<Object?> plannedContent;

  PlannedLessonCluster._(
    PlannedElementDetail super.element, {
    required this.lessonCluster,
    required this.isCrossCurricular,
    required this.plannedContent,
  }) : super._(
         info: element.info,
         privateInfo: element.privateInfo,
         publicInfo: element.publicInfo,
         isAnnounced: element.isAnnounced,
         visibleFrom: element.visibleFrom,
         hasLinkedEvaluation: element.hasLinkedEvaluation,
         dateCreated: element.dateCreated,
         labels: element.labels,
         attachments: element.attachments,
         weblinks: element.weblinks,
         goals: element.goals,
       );

  /// Parses a planned lesson cluster as the planner gives it, in full or in
  /// the short form. Throws a [SmartschoolPlannerError] for what
  /// [PlannedElementDetail.fromJson] refuses, for another element type than
  /// `planned-lesson-clusters`, and when it names its cluster
  /// (`lessonClusterId`) without the platform of the cluster or the IDs of
  /// its teaching assignment. [lessonCluster] is the cluster of one in the
  /// short form, when the caller knows it.
  factory PlannedLessonCluster.fromJson(
    Map<String, dynamic> json, {
    LessonClusterRef? lessonCluster,
  }) {
    final detail = PlannedElementDetail._parse(json);
    final what = 'planned lesson cluster ${detail.id}';
    if (detail.type != PlannedElementType.lessonCluster) {
      throw SmartschoolPlannerError(
        'The planner gave a ${detail.typeName} where it gives a planned '
        'lesson cluster (planned-lesson-clusters).',
      );
    }
    return PlannedLessonCluster._(
      detail,
      lessonCluster: json['lessonClusterId'] == null
          ? lessonCluster
          : LessonClusterRef(
              id: _requiredString(json, 'lessonClusterId', what),
              platformId: _requiredInt(json, 'lessonClusterPlatformId', what),
              teachingAssignment: TeachingAssignmentRef(
                id: _requiredString(json, 'teachingAssignmentId', what),
                platformId: _requiredInt(
                  json,
                  'teachingAssignmentPlatformId',
                  what,
                ),
              ),
            ),
      isCrossCurricular: _bool(json['isCrossCurricular']),
      plannedContent: List.unmodifiable(
        _list(json['plannedLessonClusterContent'], 'the content of $what'),
      ),
    );
  }

  @override
  String toString() =>
      'PlannedLessonCluster($id${name == null ? '' : ' "$name"'}'
      '${lessonCluster == null ? '' : ' of cluster ${lessonCluster!.id}'}, '
      '${period.from} - ${period.to})';
}

// ---------------------------------------------------------------------------
// A lesfiche planned into several hours at once
// ---------------------------------------------------------------------------

/// What `PlannerService.planLessonContentInto` did with one of its targets
/// (#224): planned the lesfiche into it ([lesson]), or not ([exception]).
class PlannerBulkOutcome {
  /// The target (an empty lesson hour or a lesson) as the call read it again
  /// before it sent the plan. A target that was planned is gone under this
  /// ID: the planner made a new lesson in its place.
  final PlannedElementDetail target;

  /// The new lesson in the target's hour, as the planner holds it after the
  /// plan (its detail, read after the plan); `null` when the planner did not
  /// plan the target ([exception]).
  final PlannedElementDetail? lesson;

  /// What the planner answered for the target when it did not plan it (its
  /// entry in the answer's `exceptions`, as the planner gave it); `null`
  /// when the target was planned.
  final Object? exception;

  const PlannerBulkOutcome({required this.target, this.lesson, this.exception});

  /// Whether the lesfiche was planned into the target ([lesson] is set).
  bool get isPlanned => lesson != null;

  @override
  String toString() => isPlanned
      ? 'PlannerBulkOutcome(${target.typeName} ${target.id} -> '
            '${lesson!.typeName} ${lesson!.id})'
      : 'PlannerBulkOutcome(${target.typeName} ${target.id} not planned)';
}

/// The answer to `PlannerService.planLessonContentInto` (#224): one
/// [PlannerBulkOutcome] per target, in the order of the targets. A target
/// with a planner exception is reported in [failed], not retried.
class PlannerBulkResult {
  /// One outcome per target, in the order the targets were given.
  final List<PlannerBulkOutcome> outcomes;

  /// The planner's answer to the plan (decoded JSON, read-only).
  final Map<String, dynamic> raw;

  const PlannerBulkResult({required this.outcomes, this.raw = const {}});

  /// The new lessons, in the order of their targets.
  List<PlannedElementDetail> get lessons => [
    for (final outcome in outcomes)
      if (outcome.lesson != null) outcome.lesson!,
  ];

  /// The outcomes of the targets the planner did not plan.
  List<PlannerBulkOutcome> get failed => [
    for (final outcome in outcomes)
      if (!outcome.isPlanned) outcome,
  ];

  /// Whether every target was planned.
  bool get allPlanned => outcomes.every((outcome) => outcome.isPlanned);

  @override
  String toString() =>
      'PlannerBulkResult(${outcomes.length - failed.length} of '
      '${outcomes.length} planned)';
}

// ---------------------------------------------------------------------------
// Workload
// ---------------------------------------------------------------------------

/// The limit of a workload setting (`limit`): how much workload the school
/// allows a group in a period, as the planner gives it.
///
/// The library does not interpret it. The one setting seen live, `Geen
/// limiet` ("no limit"), had [value] `-1`, [period] `day` and [type] `soft`.
class PlannerWorkloadLimit {
  /// The limit (`value`); `-1` in the setting `Geen limiet`.
  final num value;

  /// The period the limit counts over (`period`, such as `day`).
  final String period;

  /// The kind of limit (`type`, such as `soft`).
  final String type;

  const PlannerWorkloadLimit({
    required this.value,
    this.period = '',
    this.type = '',
  });

  /// Parses a limit as the planner gives it. Throws a
  /// [SmartschoolPlannerError] when it lacks a numeric `value`.
  factory PlannerWorkloadLimit.fromJson(Map<String, dynamic> json) =>
      PlannerWorkloadLimit(
        value: _requiredNum(json, 'value', 'a workload limit'),
        period: _optionalString(json['period']) ?? '',
        type: _optionalString(json['type']) ?? '',
      );

  @override
  String toString() => 'PlannerWorkloadLimit($value per $period, $type)';
}

/// The workload setting of a group (`workloadSetting`): the limit the school
/// set for it, and the assignment types the setting allows.
class PlannerWorkloadSetting {
  /// The setting ID (a UUID).
  final String id;

  /// The platform (school) of the setting, or `null` when the planner left
  /// it out.
  final int? platformId;

  /// The setting's name (`Geen limiet`).
  final String name;

  /// The colour the planner shows the setting in (`aqua-500`), or `null`.
  final String? color;

  /// The limit, or `null` when the planner gave none.
  final PlannerWorkloadLimit? limit;

  /// The assignment types the setting allows (`allowedAssignmentTypes`).
  final List<PlannerAssignmentType> allowedAssignmentTypes;

  const PlannerWorkloadSetting({
    required this.id,
    required this.name,
    this.platformId,
    this.color,
    this.limit,
    this.allowedAssignmentTypes = const [],
  });

  /// Parses a setting as the planner gives it. Throws a
  /// [SmartschoolPlannerError] when it lacks its `id` or holds a part in an
  /// unknown shape.
  factory PlannerWorkloadSetting.fromJson(Map<String, dynamic> json) {
    final id = _requiredString(json, 'id', 'a workload setting');
    final what = 'workload setting $id';
    final limit = _optionalMap(json['limit'], 'the limit of $what');
    return PlannerWorkloadSetting(
      id: id,
      platformId: _optionalInt(json['platformId']),
      name: (_optionalString(json['name']) ?? '').trim(),
      color: _optionalString(json['color']),
      limit: limit == null ? null : PlannerWorkloadLimit.fromJson(limit),
      allowedAssignmentTypes: _objects(
        json['allowedAssignmentTypes'],
        'the allowed assignment types of $what',
        PlannerAssignmentType.fromJson,
      ),
    );
  }

  @override
  String toString() => 'PlannerWorkloadSetting($id, $name)';
}

/// The workload of one group as the planner computes it: on one day (in
/// `PlannerService.getWorkloadSchedule`) or for one moment (in
/// `PlannerService.calculateWorkload`), with the group's workload setting.
///
/// These are the planner's own figures, returned as they are: the library
/// does not interpret them. What [weight] and [concurrentWeight] add up was
/// not checked: at the school seen live every assignment type had weight
/// `0` and the setting was `Geen limiet`, so both stayed `0`, also on days
/// with tests. To know which assignments fall on a day, read them with
/// `PlannerService.getAssignmentsOfGroups`.
class PlannerGroupWorkload {
  /// The group (class) the figures are about.
  final PlannerGroup group;

  /// The planner's workload of the group (`weight`).
  final num weight;

  /// The planner's concurrent workload of the group (`concurrentWeight`).
  final num concurrentWeight;

  /// The group's workload setting (`workloadSetting`), or `null` when the
  /// planner gave none.
  final PlannerWorkloadSetting? setting;

  /// The figures as the planner gave them (decoded JSON, read-only), for the
  /// fields this model does not cover.
  final Map<String, dynamic> raw;

  const PlannerGroupWorkload({
    required this.group,
    required this.weight,
    required this.concurrentWeight,
    this.setting,
    this.raw = const {},
  });

  /// Parses the workload of a group as the planner gives it. Throws a
  /// [SmartschoolPlannerError] when it lacks its `group`, a numeric `weight`
  /// or `concurrentWeight`, or holds a part in an unknown shape.
  factory PlannerGroupWorkload.fromJson(Map<String, dynamic> json) {
    final group = PlannerGroup.fromJson(
      _map(json['group'], 'the group of a workload'),
    );
    final what = 'the workload of group ${group.id}';
    final setting = _optionalMap(
      json['workloadSetting'],
      'the workload setting of $what',
    );
    return PlannerGroupWorkload(
      group: group,
      weight: _requiredNum(json, 'weight', what),
      concurrentWeight: _requiredNum(json, 'concurrentWeight', what),
      setting: setting == null
          ? null
          : PlannerWorkloadSetting.fromJson(setting),
      raw: Map.unmodifiable(json),
    );
  }

  @override
  String toString() =>
      'PlannerGroupWorkload(${group.name}, weight $weight, concurrent '
      '$concurrentWeight${setting == null ? '' : ', ${setting!.name}'})';
}

// ---------------------------------------------------------------------------
// Writes
// ---------------------------------------------------------------------------

/// Why a check of `PlannerService` refused a write before it was sent: the
/// [SmartschoolPlannerWriteRefusedError.reason] (#100). Nothing was sent.
///
/// The error's [SmartschoolPlannerWriteRefusedError.element] is the element
/// as the write read it again (its detail), for every reason that is about
/// an element; [SmartschoolPlannerWriteRefusedError.capabilityFlags] and
/// [SmartschoolPlannerWriteRefusedError.lessonContent] hold what some
/// reasons add.
enum PlannerWriteRefusalReason {
  /// The element is not in the authenticated user's own planner: it is not
  /// organised by the authenticated user (`organisers.users`), such as a
  /// colleague's slot, lesson or assignment in a class calendar. The service
  /// never changes those, even when the planner would let the user. The
  /// error's `element` has the organisers ([PlannedElement.organiserUsers]).
  ///
  /// From every write that changes an element: `planLesson`,
  /// `planLessonContent`, `replaceWithLessonContent`,
  /// `planLessonContentInto`, `renameElement`, `changePublicInfo`,
  /// `changePrivateInfo`, `clearLesson`, `trashAssignment`,
  /// `trashPlannedLessonCluster`, `rescheduleMeeting`,
  /// `changeMeetingLocations`, `trashMeeting`, `resolveToDo`,
  /// `unresolveToDo` and `trashToDo`.
  notOwn,

  /// The planner's capabilities of the element do not allow the change. The
  /// error's `capabilityFlags` are the flags the write needs that are not
  /// set: `canUserReplace` to fill a slot or replace a lesson (`planLesson`,
  /// `planLessonContent`, `replaceWithLessonContent`,
  /// `planLessonContentInto`); `canUserEdit` and `canUserRename`,
  /// `canUserChangePublicInfo` or `canUserChangePrivateInfo` to edit (an
  /// appointment and a to-do have no `canUserChangePrivateInfo`);
  /// `canUserEdit` to clear a lesson; `canUserEdit` and `canUserReschedule`
  /// to reschedule an appointment; `canUserEdit` and
  /// `canUserChangeLocations` to change its locations (#268);
  /// `canUserResolve` to mark a to-do as done
  /// or not done; `canUserTrash` to move an assignment, a planned lesson
  /// cluster, an appointment or a to-do to the trash.
  notAllowed,

  /// The slot to fill (`planLesson`, `planLessonContent`) is no longer a
  /// timetable slot: the planner answered its detail with an element of
  /// another type (the error's `element`). So for the lesson to replace
  /// (`replaceWithLessonContent`) and the targets of
  /// `planLessonContentInto`: the element is no longer of the type it was
  /// read as.
  noLongerASlot,

  /// The slot to fill (`planLesson`, `planLessonContent`) or the lesson to
  /// replace (`replaceWithLessonContent`, `planLessonContentInto`) is no
  /// longer in the period it was read with: the error's `element` has the period it
  /// has now. Read the calendar again.
  periodChanged,

  /// The slot to fill or the lesson to replace (`planLesson`,
  /// `planLessonContent`, `replaceWithLessonContent`,
  /// `planLessonContentInto`) has participant roles or group filters, which the timetable slots seen live never had
  /// and which the service does not know how to send on.
  participantRoles,

  /// The lesson to clear (`clearLesson`) is one the planner lets the user
  /// trash or delete: the error's `capabilityFlags` are those of
  /// `canUserTrash` and `canUserDelete` that are set. The lessons in a
  /// timetable hour seen live allowed neither, clearing being the planner's
  /// way to remove them; the clear of another lesson was not tried.
  trashable,

  /// The lesfiche to plan (`planLessonContent`, `replaceWithLessonContent`,
  /// `planLessonContentInto`) is not among the user's lesfiches
  /// (`LessonContentService.getItems`, read again first). Refused before
  /// the slot or lesson was read: the error has no `element`.
  unknownLessonContent,

  /// The lesfiche to plan (`planLessonContent`, `replaceWithLessonContent`,
  /// `planLessonContentInto`) is not a lesson lesfiche: an assignment
  /// lesfiche, or one of a kind the library does not know. The error's
  /// `lessonContent` is the lesfiche as read again. Refused before the slot
  /// or lesson was read: the error has no `element`.
  notALessonLessonContent,

  /// The type of a new assignment (`planAssignment`) is not one of the
  /// school's assignment types (`getAssignmentTypes`, read again first). The
  /// error's `assignmentTypes` are the school's types as that read gave them
  /// (#119). A new assignment has no element yet: the error has no
  /// `element`.
  unknownAssignmentType,

  /// The assignment to move to the trash (`trashAssignment`) has a linked
  /// Skore evaluation ([PlannedElementDetail.hasLinkedEvaluation]): the
  /// trash of such an assignment was not tried.
  linkedEvaluation,

  /// The lesson cluster to plan (`planLessonCluster`, #230) is not one the
  /// Lesfiches module has: it answered the read of the cluster
  /// (`TeachingAssignmentService.getCluster`, read first) with `404`. A new
  /// planned cluster has no element yet: the error has no `element`.
  unknownLessonCluster,

  /// The appointment to change or move to the trash (`renameElement`,
  /// `changePublicInfo`, `rescheduleMeeting`, `changeMeetingLocations`
  /// (#268), `trashMeeting`, #266) reaches
  /// others than the authenticated user: it has extra participants or
  /// invite statuses (the planner sends extra participants an invite),
  /// extra organisers besides the user, or a calendar other than the user's
  /// own (`calendars`). A change of such an appointment may reach them, and
  /// was not tried. The error's `element` is the appointment, its `raw`
  /// holding those parts. Its locations do not count: a room puts the
  /// appointment in the room's calendar without adding a calendar or a
  /// participant to it (seen live, #268).
  sharedMeeting,

  /// The appointment to change or move to the trash (`renameElement`,
  /// `changePublicInfo`, `rescheduleMeeting`, `changeMeetingLocations`
  /// (#268), `trashMeeting`, #266) repeats
  /// (`repeatOptions`, `recurrence`): the planner's web client asks whether
  /// a change is for one occurrence, the following ones or all of them, and
  /// the change of a repeated appointment was not tried.
  recurring,
}

// ---------------------------------------------------------------------------
// Parsing helpers
// ---------------------------------------------------------------------------

String _kind(Object? value) => switch (value) {
  null => 'null',
  String() => 'a string',
  num() => 'a number',
  bool() => 'a boolean',
  List() => 'a list',
  Map() => 'an object',
  _ => value.runtimeType.toString(),
};

Map<String, dynamic> _map(Object? value, String what) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return {for (final e in value.entries) '${e.key}': e.value};
  throw SmartschoolPlannerError(
    'The planner gave $what as ${_kind(value)} instead of an object.',
  );
}

Map<String, dynamic>? _optionalMap(Object? value, String what) =>
    value == null ? null : _map(value, what);

List<dynamic> _list(Object? value, String what) {
  if (value == null) return const [];
  if (value is List) return value;
  throw SmartschoolPlannerError(
    'The planner gave $what as ${_kind(value)} instead of a list.',
  );
}

/// The objects in list [value], each parsed with [parse].
List<T> _objects<T>(
  Object? value,
  String what,
  T Function(Map<String, dynamic>) parse,
) => List.unmodifiable([
  for (final item in _list(value, what)) parse(_map(item, 'one of $what')),
]);

/// The objects in list [value], each parsed with [parse]; `null` when the
/// planner gave no list (`value` missing or `null`).
List<T>? _optionalObjects<T>(
  Object? value,
  String what,
  T Function(Map<String, dynamic>) parse,
) => value == null ? null : _objects(value, what, parse);

String _requiredString(Map<String, dynamic> json, String key, String what) {
  final value = json[key];
  if (value is String && value.trim().isNotEmpty) return value;
  if (value is int) return '$value';
  throw SmartschoolPlannerError(
    'The planner gave $what without its $key (${_kind(value)}).',
  );
}

String? _optionalString(Object? value) => switch (value) {
  null => null,
  String() => value,
  num() || bool() => '$value',
  _ => throw SmartschoolPlannerError(
    'The planner gave ${_kind(value)} where it gives a text.',
  ),
};

int _requiredInt(Map<String, dynamic> json, String key, String what) {
  final value = _optionalInt(json[key]);
  if (value != null) return value;
  throw SmartschoolPlannerError(
    'The planner gave $what without a numeric $key (${_kind(json[key])}).',
  );
}

int? _optionalInt(Object? value) => switch (value) {
  int() => value,
  String() => int.tryParse(value.trim()),
  _ => null,
};

/// The number at [key]: a JSON number, or a text that holds one.
num _requiredNum(Map<String, dynamic> json, String key, String what) {
  final value = json[key];
  final number = switch (value) {
    num() => value,
    String() => num.tryParse(value.trim()),
    _ => null,
  };
  if (number != null) return number;
  throw SmartschoolPlannerError(
    'The planner gave $what without a numeric $key (${_kind(value)}).',
  );
}

bool _bool(Object? value) => value == true || value == 1 || value == 'true';

DateTime _dateTime(Object? value, String what) {
  final parsed = value is String ? DateTime.tryParse(value.trim()) : null;
  if (parsed == null) {
    throw SmartschoolPlannerError(
      'The planner gave $what as "$value", which is not a date and time.',
    );
  }
  return parsed.toLocal();
}
