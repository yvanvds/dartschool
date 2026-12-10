// Tests for issue #266: adding an own appointment ("Afspraak",
// `planned-meetings`) to the own planner, changing it and moving it to the
// planner's trash (`PlannerService.planMeeting`, `rescheduleMeeting`,
// `trashMeeting`, and the edits of #87, `renameElement`, `changePublicInfo`,
// on an appointment), and `PlannedElement.isPrivate`; and for issue #268,
// its locations: rooms and text locations in `planMeeting`, and
// `PlannerService.changeMeetingLocations`, and a text location as the
// planner gives one (`PlannerLocation.isText`).
//
// The answers below are written by hand in the shape of the live planner
// API, as the developer's own planner answered it on 2026-12-08 (two test
// appointments, far ahead, each moved to the trash again):
//   - POST /planner/api/v1/planned-meetings/ -> 201 with the appointment;
//       a whole day is answered at the planner's own hours (`08:00` to
//       `08:30`, `wholeDay` true), and `info` follows `publicInfo`
//   - POST .../planned-meetings/{platformId}/{id}/rename,
//       .../change-public-info and .../reschedule -> 200 with the
//       appointment (`info` follows the public info)
//   - POST .../planned-meetings/{platformId}/{id}/trash (no body) -> 200
//       `[]`; the detail is 404 afterwards
//   - GET  .../planned-elements/user/{id}?from=&to= lists it at once, with
//       its `privacy`
// and on 2026-12-10 (#268, one test appointment, far ahead, moved to the
// trash again):
//   - POST .../planned-meetings/ with `locations` (a room as
//       `{"id","platformId","platformlName","type":"mini-db-item"}`) -> 201
//       with the room in the element's shape (`title`, `number`, `icon`,
//       `selectable`), `reservations` empty, the own calendar only, and
//       `canUserChangeLocations`
//   - POST .../planned-meetings/{platformId}/{id}/change-locations with
//       `{"locations": [...]}` -> 200 with the appointment; a text location
//       (`{"text","type":"text"}`) comes back as
//       `{"type":"text","text","platformId","platformName"}`, without an ID,
//       and text locations come first
//   - GET  .../planned-elements/location/{platformId}_{id}?from=&to= (the
//       room's calendar) lists the appointment while it has the room, and
//       no longer once the room is taken away or the appointment is trashed
// with fakes for every name, picture, user and element ID and every text
// ("Jan Janssens" is the authenticated user `4069_1001_0`, "Wim Willems" a
// colleague). The capabilities are trimmed to the flags that matter. The
// answers the planner did not give live (an appointment with extra
// participants, of a colleague, repeated, unusable answers) are made up from
// those. The rooms (`A.101`, `A.102`) and the text location (`Sporthal`)
// are made up too.
//
// The fake Smartschool answers only the requests each test scripts (and the
// login chain), and fails the test on any other request: `DELETE`,
// `change-privacy`, `change-extra-participants`, the bulk endpoints, the
// period trash, `create-participants-for-user` and a second create or trash
// never get an answer.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_smartschool/flutter_smartschool.dart';
import 'package:test/test.dart';

import 'support/no_network.dart';
import 'support/temp_cache_dir.dart';

const _host = 'school.smartschool.be';

class _Credentials extends Credentials {
  @override
  String get username => 'user';
  @override
  String get password => 'pass';
  @override
  String get mainUrl => _host;
  @override
  String? get mfa => 'JBSWY3DPEHPK3PXP';
}

/// The authenticated user (Jan Janssens).
const _me = '4069_1001_0';

const _meetingId = 'e0000000-0000-4000-8000-000000000031';
const _otherId = 'e0000000-0000-4000-8000-000000000032';
const _assignmentId = 'e0000000-0000-4000-8000-000000000033';

/// Two rooms of the school (#268).
const _roomId = 'b0000000-0000-4000-8000-000000000041';
const _otherRoomId = 'b0000000-0000-4000-8000-000000000042';

const _api = '/planner/api/v1';
const _createPath = '$_api/planned-meetings/';
const _meetingPath = '$_api/planned-meetings/4069/$_meetingId';
const _otherPath = '$_api/planned-meetings/4069/$_otherId';
const _weekPath = '$_api/planned-elements/user/$_me';

/// The requests, as the fake logs them (method and path, without the
/// query).
const _create = 'POST $_createPath';
const _readMeeting = 'GET $_meetingPath';
const _rename = 'POST $_meetingPath/rename';
const _changePublic = 'POST $_meetingPath/change-public-info';
const _changePrivate = 'POST $_meetingPath/change-private-info';
const _reschedule = 'POST $_meetingPath/reschedule';
const _trash = 'POST $_meetingPath/trash';
const _changeLocations = 'POST $_meetingPath/change-locations';
const _readOther = 'GET $_otherPath';
const _readWeek = 'GET $_weekPath';
const _readRoom = 'GET $_api/planned-elements/location/4069_$_roomId';

/// The login chain that a refused request starts (see
/// session_login_chain_retry_test.dart).
const _login = [
  'GET /login',
  'POST /login',
  'GET /',
  'GET /2fa/api/v1/config',
  'POST /2fa/api/v1/google-authenticator',
  'GET /',
];

/// The authenticated user as the planner names a user.
const _jan =
    r'{"id":"4069_1001_0","pictureHash":"initials_JJ","pictureUrl":"https:\/\/userpicture20.smartschool.be\/User\/Userimage\/hashimage\/hash\/initials_JJ\/plain\/1\/res\/128","description":{"startingWithFirstName":"","startingWithLastName":""},"name":{"startingWithFirstName":"Jan Janssens","startingWithLastName":"Janssens Jan"},"sort":"janssens-jan","deleted":false}';

/// A colleague as the planner names a user.
const _wim =
    r'{"id":"4069_1003_0","pictureHash":"initials_WW","pictureUrl":"https:\/\/userpicture20.smartschool.be\/User\/Userimage\/hashimage\/hash\/initials_WW\/plain\/1\/res\/128","description":{"startingWithFirstName":"","startingWithLastName":""},"name":{"startingWithFirstName":"Wim Willems","startingWithLastName":"Willems Wim"},"sort":"willems-wim","deleted":false}';

/// The planner's answer to the create (`201`): the new appointment of the
/// authenticated user on Monday 18 January 2027 from 13:40 to 15:20 (winter
/// time, `+01:00`), in the own calendar only, without extra participants,
/// standard privacy, no info.
const _meeting =
    '{"id":"$_meetingId","platformId":4069,"name":"Toezicht examens",'
    '"icon":"businesspeople2","info":"","publicInfo":"",'
    '"period":{"dateTimeFrom":"2027-01-18T13:40:00+01:00",'
    '"dateTimeTo":"2027-01-18T15:20:00+01:00","wholeDay":false,'
    '"deadline":false},"repeatOptions":null,'
    '"calendars":[{"type":"user","userId":"4069_1001_0","color":"violet-200",'
    '"info":$_jan}],"organisers":{"users":[$_jan]},'
    '"extraOrganisers":{"users":[$_jan]},"extraParticipants":{"users":[]},'
    '"inviteStatuses":[],"locations":[],"reservations":[],"weblinks":[],'
    '"attachments":[],"capabilities":{"canUserTrash":true,'
    '"canUserDelete":true,"canUserEdit":true,"canUserChangePublicInfo":true,'
    '"canUserReplace":false,"canUserReschedule":true,'
    '"canUserChangeLocations":true,'
    '"canUserChangePrivacy":true,"canUserRename":true,'
    '"canUserChangeIcon":true,"canUserSeeProperties":{"id":true,'
    '"name":true,"info":true,"publicInfo":true,"period":true,'
    '"calendars":true,"organisers":true,"extraParticipants":true,'
    '"privacy":true}},"onlineSession":null,"privacy":"standard",'
    '"plannedElementType":"planned-meetings",'
    '"sort":"20270118134000_2__Toezicht examens","unconfirmed":false,'
    '"pinned":false,"color":"violet-200","reminders":[],'
    '"joinIds":{"from":"f0000000-0000-5000-8000-000000000031",'
    '"to":"f0000000-0000-5000-8000-000000000032"}}';

/// A colleague's appointment (Wim Willems), as its detail reads: the
/// planner lets the user change nothing of it.
final _other = _with(
  _meeting,
  changes: {
    'id': _otherId,
    'name': 'Overleg',
    'organisers': {
      'users': [jsonDecode(_wim)],
    },
    'extraOrganisers': {
      'users': [jsonDecode(_wim)],
    },
    'calendars': [
      {'type': 'user', 'userId': '4069_1003_0', 'color': 'violet-200'},
    ],
  },
  capabilities: {
    'canUserTrash': false,
    'canUserDelete': false,
    'canUserEdit': false,
    'canUserChangePublicInfo': false,
    'canUserReschedule': false,
    'canUserRename': false,
  },
);

/// An assignment of the authenticated user, which has no privacy.
const _assignment =
    '{"id":"$_assignmentId","platformId":4069,"name":"Test: lussen",'
    '"period":{"dateTimeFrom":"2027-01-18T11:10:00+01:00",'
    '"dateTimeTo":"2027-01-18T12:00:00+01:00","wholeDay":false,'
    '"deadline":true},"organisers":{"users":[$_jan],"groups":[]},'
    '"capabilities":{"canUserTrash":true,"canUserEdit":true},'
    '"plannedElementType":"planned-assignments"}';

/// The values the tests create the appointment with: those of [_meeting].
const _name = 'Toezicht examens';

/// The rooms [_roomId] and [_otherRoomId] as an element names them, such as
/// a timetable slot (#268).
const _room = PlannerLocation(
  id: _roomId,
  platformId: 4069,
  platformName: 'Springfield Academy',
  title: 'A.101',
  type: 'mini-db-item',
  selectable: true,
);
const _otherRoom = PlannerLocation(
  id: _otherRoomId,
  platformId: 4069,
  platformName: 'Springfield Academy',
  title: 'A.102',
  type: 'mini-db-item',
  selectable: true,
);

/// A text location (#268).
const _sporthal = PlannerLocation.text('Sporthal');

/// [location] as a write sends it (#268).
Map<String, Object?> _sent(PlannerLocation location) => location.isText
    ? {'text': location.title, 'type': 'text'}
    : {
        'id': location.id,
        'platformId': location.platformId,
        'platformlName': location.platformName,
        'type': 'mini-db-item',
      };

/// [location] as the planner answers it in an element (#268): a room in
/// full, a text location with its text and platform only.
Map<String, Object?> _answered(PlannerLocation location) => location.isText
    ? {
        'type': 'text',
        'text': location.title,
        'platformId': 4069,
        'platformName': 'Springfield Academy',
      }
    : {
        'id': location.id,
        'platformId': location.platformId,
        'platformName': location.platformName,
        'number': '',
        'title': location.title,
        'icon': '',
        'type': 'mini-db-item',
        'selectable': true,
      };

/// [json], an appointment, with [locations] as the planner answers them.
String _at(String json, List<PlannerLocation> locations) => _with(
  json,
  changes: {
    'locations': [for (final location in locations) _answered(location)],
  },
);

/// 13:40 and 15:20 on 18 January 2027 in Belgium (`+01:00`).
final _from = DateTime.utc(2027, 1, 18, 12, 40);
final _to = DateTime.utc(2027, 1, 18, 14, 20);

/// [json], an element, with [changes] to its fields and [capabilities] to its
/// capabilities.
String _with(
  String json, {
  Map<String, Object?> changes = const {},
  Map<String, bool> capabilities = const {},
}) {
  final element = jsonDecode(json) as Map<String, dynamic>;
  element.addAll(changes);
  (element['capabilities'] as Map<String, dynamic>).addAll(capabilities);
  return jsonEncode(element);
}

/// [json], an appointment, in [period] (as the planner writes one).
String _in(String json, Map<String, Object?> period) => _with(
  json,
  changes: {
    'period': {'deadline': false, ...period},
  },
);

/// [_meeting] as the planner answers it after a whole-day create or
/// reschedule from [first] to [last] (`2027-01-18`): at its own hours,
/// `08:00` on the first day to `08:30` on the last.
String _wholeDays(String first, [String? last]) => _in(_meeting, {
  'dateTimeFrom': '${first}T08:00:00+01:00',
  'dateTimeTo': '${last ?? first}T08:30:00+01:00',
  'wholeDay': true,
});

/// [json] as the calendar lists it (`getPlannedElements`).
PlannedElement _listed(String json) =>
    PlannerService.parsePlannedElements(jsonDecode('[$json]')).single;

/// The body the planner's web client sends to create an appointment (as
/// tried live), with [name], [period], [publicInfo], [privacy], [icon] and
/// [locations] (as a write sends them).
Map<String, Object?> _createBody({
  String name = _name,
  required Map<String, Object?> period,
  String publicInfo = '',
  String privacy = 'standard',
  String icon = 'businesspeople2',
  List<Map<String, Object?>> locations = const [],
}) => {
  'organisers': <String, Object?>{},
  'participants': {
    'groups': <Object>[],
    'users': <Object>[],
    'userRoles': <Object>[],
  },
  'courses': <Object>[],
  'period': period,
  'repeatOptions': <String, Object?>{},
  'name': name,
  'publicInfo': publicInfo,
  'icon': icon,
  'weblinks': <Object>[],
  'locations': locations,
  'reservations': <Object>[],
  'calendars': [
    {'type': 'user', 'userId': _me},
  ],
  'extraParticipants': {'users': <Object>[]},
  'privacy': privacy,
};

/// The period of [_from] to [_to] as a write sends it.
Map<String, Object?> get _timed => {
  'dateTimeFrom': PlannerService.formatDateTime(_from),
  'dateTimeTo': PlannerService.formatDateTime(_to),
  'wholeDay': false,
};

/// Whole days from [first] to [last] (local days) as a write sends them:
/// `00:00:00` of the first to `23:59:59` of the last.
Map<String, Object?> _wholeDaysWire(DateTime first, DateTime last) => {
  'dateTimeFrom': PlannerService.formatDateTime(first),
  'dateTimeTo': PlannerService.formatDateTime(
    DateTime(last.year, last.month, last.day, 23, 59, 59),
  ),
  'wholeDay': true,
};

/// The planner's answer to the detail of an element it does not have.
const _notFound = '{"status":404,"title":"Not Found","detail":"","type":""}';

/// A 400 of the planner.
const _badRequest =
    '{"status":400,"title":"Bad Request","detail":"","type":"",'
    '"languageCode":""}';

/// Smartschool's generic error page.
const _errorPage = '''
<!DOCTYPE html>
<html><head><title></title></head>
<body><div id="#smscMain"><h1>Oeps, er ging iets mis</h1></div></body>
</html>
''';

/// Smartschool's home page, trimmed to the script that holds the
/// authenticated user (`vars.authenticatedUser`).
const _homePage =
    '<!DOCTYPE html><html><head><title>Smartschool</title></head><body>\n'
    '<script>\n'
    'APP.extend(APP.vars || {}, JSON.parse(\'{"vars":{"authenticatedUser":'
    '{"id":"$_me","name":{"startingWithFirstName":"Jan Janssens",'
    '"startingWithLastName":"Janssens Jan"}}}}\'));\n'
    '</script>\n'
    '</body></html>';

const _loginPage = '''
<html><body>
<form class="form" name="login_form" method="post">
<input type="text" name="login_form[_username]" />
<input type="password" name="login_form[_password]" />
<input type="hidden" name="login_form[_token]" value="csrf" />
<button type="submit">Aanmelden</button>
</form>
</body></html>
''';

typedef _Answer = ({int status, String body, String? location});

_Answer _json(String body, {int status = 200}) =>
    (status: status, body: body, location: null);

/// Smartschool's answer to a JSON POST on a session it does not accept: a
/// `302` to `/login`, which the HTTP client leaves unfollowed (#22).
const _Answer _toLogin = (
  status: 302,
  body: '<html><body>Redirecting to /login</body></html>',
  location: '/login',
);

/// A request as it reached the fake Smartschool: its query and its body
/// decoded when it is JSON (`null` when it has none).
typedef _Request = ({String label, Map<String, String> query, Object? body});

/// A Smartschool whose session is accepted, that answers the requests of
/// [answers] (by label, `METHOD path`; a list is answered in turn, its last
/// answer for every later request), the reads the client makes for the
/// authenticated user, and the login chain; and fails the test on any other
/// request.
///
/// [failures] makes the requests of those labels fail on the way, after they
/// went out. [respond] answers a request before [answers] when it returns an
/// answer.
class _Smartschool implements HttpClientAdapter {
  _Smartschool(
    Map<String, List<_Answer>> answers, {
    this.failures = const {},
    this.respond,
  }) : _answers = {
         for (final MapEntry(:key, :value) in answers.entries) key: [...value],
       };

  final Map<String, List<_Answer>> _answers;
  final Map<String, Object Function(RequestOptions options)> failures;
  final _Answer? Function(_Request request)? respond;

  bool _passwordDone = false;

  /// Every request that reached it, in order.
  final List<_Request> requests = [];

  /// The labels of [requests], in order.
  List<String> get log => [for (final r in requests) r.label];

  /// The labels of the requests to the planner, in order.
  List<String> get plannerLog => [
    for (final label in log)
      if (label.contains('/planner/')) label,
  ];

  /// The labels of the POSTs to the planner, in order.
  List<String> get plannerPosts => [
    for (final label in log)
      if (label.startsWith('POST /planner/')) label,
  ];

  /// The one request [label].
  _Request one(String label) => requests.singleWhere((r) => r.label == label);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    final label = '${options.method} ${uri.path}';
    final text = await _read(requestStream);
    Object? body;
    try {
      body = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      body = text;
    }
    final request = (label: label, query: uri.queryParameters, body: body);
    requests.add(request);

    final failure = failures[label];
    if (failure != null) throw failure(options);

    switch (label) {
      case 'GET /course-list/api/v1/courses':
        return _respond(_json('[{"platformId":4069}]'));
      case 'GET /login':
        return _respond((status: 200, body: _loginPage, location: null));
      case 'POST /login':
        _passwordDone = true;
        return _respond((
          status: 302,
          body: '<html><body>Redirecting to /</body></html>',
          location: '/',
        ));
      case 'GET /':
        if (_passwordDone) {
          return _respond((
              status: 200,
              body: '<html>2fa</html>',
              location: null,
            ))
            ..redirects = [
              RedirectRecord(302, 'GET', Uri.parse('https://$_host/2fa')),
            ];
        }
        return _respond((status: 200, body: _homePage, location: null));
      case 'GET /2fa/api/v1/config':
        return _respond(
          _json('{"possibleAuthenticationMechanisms":["googleAuthenticator"]}'),
        );
      case 'POST /2fa/api/v1/google-authenticator':
        _passwordDone = false;
        return _respond(_json('{"success":true,"redirectTo":"/"}'));
    }

    final scripted = respond?.call(request);
    if (scripted != null) return _respond(scripted);
    final queue = _answers[label];
    if (queue == null || queue.isEmpty) {
      fail('Unexpected request: ${options.method} $uri');
    }
    return _respond(queue.length > 1 ? queue.removeAt(0) : queue.single);
  }

  static ResponseBody _respond(_Answer answer) => ResponseBody.fromString(
    answer.body,
    answer.status,
    headers: {
      Headers.contentTypeHeader: [
        answer.body.trimLeft().startsWith('<')
            ? 'text/html; charset=UTF-8'
            : 'application/json',
      ],
      if (answer.location != null) 'location': [answer.location!],
    },
  );

  @override
  void close({bool force = false}) {}
}

Future<String> _read(Stream<Uint8List>? body) async => body == null
    ? ''
    : utf8.decode(
        await body.fold<List<int>>(<int>[], (all, chunk) => all..addAll(chunk)),
        allowMalformed: true,
      );

/// A check before the write refused it: nothing was sent. The error gives
/// the check as [reason] (#100), with the ID of the [element] it read again
/// and the capability [flags] it refused on.
Matcher _refused(
  Object? message, {
  required PlannerWriteRefusalReason reason,
  Object? element = _meetingId,
  Object? flags = isEmpty,
}) => isA<SmartschoolPlannerWriteRefusedError>()
    .having((e) => e.message, 'message', message)
    .having((e) => e.message, 'message', contains('Nothing was sent'))
    .having((e) => e.reason, 'reason', reason)
    .having((e) => e.element?.id, 'element', element)
    .having((e) => e.capabilityFlags, 'capabilityFlags', flags);

/// The write went out without the planner confirming it.
Matcher _unconfirmed(
  Object? message, {
  Object? statusCode = anything,
  Object? cause = anything,
}) => allOf(
  isNot(isA<SmartschoolPlannerError>()),
  isA<SmartschoolPlannerSaveUnconfirmedError>()
      .having((e) => e.message, 'message', message)
      .having((e) => e.message, 'message', contains('may or may not'))
      .having((e) => e.statusCode, 'statusCode', statusCode)
      .having((e) => e.cause, 'cause', cause),
);

/// A session refused for a write that is not retried.
final _notRetried = isA<SmartschoolSessionExpiredError>().having(
  (e) => e.message,
  'message',
  contains('not retried after logging in again'),
);

/// The connection dropping after a request went out.
Object _dropped(RequestOptions options) => DioException.connectionError(
  requestOptions: options,
  reason: 'Connection closed before full header was received',
  error: const SocketException('Connection reset by peer'),
);

/// The parts of an appointment that make it reach others, each with the
/// error message part that names it: made up, as no such appointment was
/// tried live.
final _sharedParts = <String, (Map<String, Object?>, String)>{
  'an extra participant (who got an invite)': (
    {
      'extraParticipants': {
        'users': [jsonDecode(_wim)],
      },
    },
    'extra participants',
  ),
  'an extra participant given by its ID only': (
    {
      'extraParticipants': {
        'users': ['4069_1003_0'],
      },
    },
    'extra participants',
  ),
  'an extra participating group': (
    {
      'extraParticipants': {
        'users': <Object>[],
        'groups': ['4069_2001'],
      },
    },
    'extra participants',
  ),
  'an invite status': (
    {
      'inviteStatuses': [
        {'userId': '4069_1003_0', 'status': 'accepted'},
      ],
    },
    'invite statuses',
  ),
  'another organiser': (
    {
      'extraOrganisers': {
        'users': [jsonDecode(_jan), jsonDecode(_wim)],
      },
    },
    'other organisers',
  ),
  'a calendar of the school': (
    {
      'calendars': [
        {'type': 'user', 'userId': _me},
        {'type': 'platform', 'id': 'a0000000-0000-4000-8000-000000000099'},
      ],
    },
    'other calendars than your own',
  ),
  "a colleague's calendar": (
    {
      'calendars': [
        {'type': 'user', 'userId': '4069_1003_0'},
      ],
    },
    'other calendars than your own',
  ),
};

/// The parts of an appointment that make it repeat: made up, as no such
/// appointment was tried live.
final _repeatedParts = <String, Map<String, Object?>>{
  'repeat options': {
    'repeatOptions': {'frequency': 'weekly', 'interval': 1},
  },
  'an occurrence of a series': {
    'recurrence': {
      'originalPlannedElementId': _meetingId,
      'originalRecurrenceDate': '2027-01-18',
    },
  },
};

void main() {
  forbidRealNetwork();

  Future<(_Smartschool, PlannerService)> serve(
    Map<String, List<_Answer>> answers, {
    Map<String, Object Function(RequestOptions options)> failures = const {},
    _Answer? Function(_Request request)? respond,
  }) async {
    final client = await SmartschoolClient.create(
      _Credentials(),
      cacheDir: tempCacheDir(),
    );
    addTearDown(client.dispose);
    final server = _Smartschool(answers, failures: failures, respond: respond);
    client.dio.httpClientAdapter = server;
    return (server, PlannerService(client));
  }

  // ---------------------------------------------------------------------------
  // Reading an appointment
  // ---------------------------------------------------------------------------

  group('an appointment as the planner gives it', () {
    test('is a PlannedElementType.meeting, organised by the user, with its '
        'privacy as isPrivate', () {
      final listed = _listed(_meeting);
      expect(listed.type, PlannedElementType.meeting);
      expect(listed.typeName, 'planned-meetings');
      expect(listed.isPrivate, isFalse);
      expect(listed.organiserUsers.single.id, _me);
      expect(listed.participantGroups, isEmpty);
      expect(listed.icon, PlannerService.defaultMeetingIcon);

      final private = PlannerService.parsePlannedElementDetail(
        jsonDecode(_with(_meeting, changes: {'privacy': 'private'})),
      );
      expect(private.isPrivate, isTrue);
      expect(private.type, PlannedElementType.meeting);
    });

    test('an element without a privacy (an assignment) has none', () {
      expect(_listed(_assignment).isPrivate, isNull);
      expect(
        PlannerService.parsePlannedElementDetail(
          jsonDecode(_assignment),
        ).isPrivate,
        isNull,
      );
    });

    test('a text location, which has no ID, is read with its text as its '
        'title, next to a room (#268)', () {
      // The planner gives a text location as {type, text, platformId,
      // platformName}: reading one threw for its missing ID before #268.
      final json = _at(_meeting, [_sporthal, _room]);
      for (final element in [
        _listed(json),
        PlannerService.parsePlannedElementDetail(jsonDecode(json)),
      ]) {
        final [text, room] = element.locations;
        expect(text.isText, isTrue);
        expect(text.type, PlannerLocation.textType);
        expect(text.title, 'Sporthal');
        expect(text.id, '');
        expect(text.platformId, 4069);
        expect(text.toString(), 'PlannerLocation(text: Sporthal)');
        expect(() => text.calendar, throwsStateError);
        expect(room.isText, isFalse);
        expect(room.id, _roomId);
        expect(room.title, 'A.101');
        expect(room.calendar, PlannerCalendar.location('4069_$_roomId'));
      }
    });

    test('PlannerLocation.text makes a text location', () {
      expect(_sporthal.isText, isTrue);
      expect(_sporthal.title, 'Sporthal');
      expect(_sporthal.id, '');
      expect(_sporthal.platformId, 0);
      expect(_sporthal.type, 'text');
      expect(_room.isText, isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // planMeeting
  // ---------------------------------------------------------------------------

  group('PlannerService.planMeeting', () {
    test('reads the user, then creates the appointment once with the body '
        'the web client sends, in the own calendar only, and returns it '
        'from the 201', () async {
      final (server, planner) = await serve({
        _create: [_json(_meeting, status: 201)],
      });

      final meeting = await planner.planMeeting(
        name: _name,
        from: _from,
        to: _to,
      );

      expect(server.log, ['GET /course-list/api/v1/courses', 'GET /', _create]);
      final create = server.one(_create);
      expect(create.query, isEmpty);
      expect(create.body, _createBody(period: _timed));

      expect(meeting, isA<PlannedElementDetail>());
      expect(meeting.id, _meetingId);
      expect(meeting.type, PlannedElementType.meeting);
      expect(meeting.name, _name);
      expect(meeting.period.from.isAtSameMomentAs(_from), isTrue);
      expect(meeting.period.to.isAtSameMomentAs(_to), isTrue);
      expect(meeting.period.wholeDay, isFalse);
      expect(meeting.isPrivate, isFalse);
      expect(meeting.organiserUsers.single.id, _me);
      expect(meeting.icon, 'businesspeople2');
      expect(meeting.capabilities.canReschedule, isTrue);
      expect(meeting.capabilities.canTrash, isTrue);
    });

    test('the period goes out as formatDateTime writes from and to: a UTC '
        'moment in UTC', () async {
      final (server, planner) = await serve({
        _create: [_json(_meeting, status: 201)],
      });

      await planner.planMeeting(name: _name, from: _from, to: _to);

      final period =
          (server.one(_create).body! as Map<String, dynamic>)['period'] as Map;
      expect(period['dateTimeFrom'], '2027-01-18T12:40:00+00:00');
      expect(period['dateTimeTo'], '2027-01-18T14:20:00+00:00');
    });

    test('a 200 with the appointment is accepted too', () async {
      final (_, planner) = await serve({
        _create: [_json(_meeting)],
      });

      final meeting = await planner.planMeeting(
        name: _name,
        from: _from,
        to: _to,
      );
      expect(meeting.id, _meetingId);
    });

    test('the name without the white space around it, the info, the icon '
        'and a private appointment', () async {
      const info = '<p>Lokaal 101, <strong>examens</strong>.</p>';
      final (server, planner) = await serve({
        _create: [
          _json(
            _with(
              _meeting,
              changes: {
                'publicInfo': info,
                'info': info,
                'privacy': 'private',
                'icon': 'calendar',
              },
            ),
            status: 201,
          ),
        ],
      });

      final meeting = await planner.planMeeting(
        name: '  $_name\n',
        from: _from,
        to: _to,
        publicInfo: info,
        private: true,
        icon: 'calendar',
      );

      expect(
        server.one(_create).body,
        _createBody(
          period: _timed,
          publicInfo: info,
          privacy: 'private',
          icon: 'calendar',
        ),
      );
      expect(meeting.isPrivate, isTrue);
      // An appointment has no pupils: its info follows the public info.
      expect(meeting.publicInfo, info);
      expect(meeting.info, info);
      expect(meeting.privateInfo, '');
    });

    test('a whole day goes out from 00:00:00 to 23:59:59 of the day; the '
        'planner keeps it at its own hours', () async {
      final (server, planner) = await serve({
        _create: [_json(_wholeDays('2027-01-18'), status: 201)],
      });

      final meeting = await planner.planMeeting(
        name: _name,
        from: DateTime(2027, 1, 18, 13, 40),
        to: DateTime(2027, 1, 18, 9),
        wholeDay: true,
      );

      expect(
        server.one(_create).body,
        _createBody(
          period: _wholeDaysWire(DateTime(2027, 1, 18), DateTime(2027, 1, 18)),
        ),
      );
      expect(meeting.period.wholeDay, isTrue);
    });

    test('whole days from one day to another', () async {
      final (server, planner) = await serve({
        _create: [_json(_wholeDays('2027-01-18', '2027-01-19'), status: 201)],
      });

      final meeting = await planner.planMeeting(
        name: _name,
        from: DateTime(2027, 1, 18),
        to: DateTime(2027, 1, 19),
        wholeDay: true,
      );

      expect(
        (server.one(_create).body! as Map<String, dynamic>)['period'],
        _wholeDaysWire(DateTime(2027, 1, 18), DateTime(2027, 1, 19)),
      );
      expect(meeting.period.wholeDay, isTrue);
    });

    group('refuses before sending anything', () {
      final cases =
          <String, (Future<Object?> Function(PlannerService), String)>{
            'an empty name': (
              (planner) => planner.planMeeting(name: ' ', from: _from, to: _to),
              'name',
            ),
            'an empty icon': (
              (planner) => planner.planMeeting(
                name: _name,
                from: _from,
                to: _to,
                icon: '',
              ),
              'icon',
            ),
            'an end before the start': (
              (planner) =>
                  planner.planMeeting(name: _name, from: _to, to: _from),
              'to',
            ),
            'an end at the start': (
              (planner) =>
                  planner.planMeeting(name: _name, from: _from, to: _from),
              'to',
            ),
            'whole days that end a day before they start': (
              (planner) => planner.planMeeting(
                name: _name,
                from: DateTime(2027, 1, 19),
                to: DateTime(2027, 1, 18, 23, 59),
                wholeDay: true,
              ),
              'to',
            ),
          };
      for (final MapEntry(key: name, value: (call, argument))
          in cases.entries) {
        test(name, () async {
          final (server, planner) = await serve({});

          await expectLater(
            call(planner),
            throwsA(
              isA<ArgumentError>().having((e) => e.name, 'name', argument),
            ),
          );
          expect(server.log, isEmpty);
        });
      }
    });

    group('an answer that does not confirm the create', () {
      final answers = <String, (_Answer, Matcher, Object?)>{
        'a 400': (_json(_badRequest, status: 400), contains('HTTP 400'), 400),
        'an HTML page': (_json(_errorPage), contains('HTML page'), 200),
        'invalid JSON': (_json('{"id":'), contains('invalid JSON'), 200),
        'an assignment': (
          _json(_assignment, status: 201),
          contains('a planned-assignments instead of an appointment'),
          201,
        ),
        'another name': (
          _json(_with(_meeting, changes: {'name': 'Overleg'}), status: 201),
          contains('named "Overleg"'),
          201,
        ),
        'another start': (
          _json(
            _in(_meeting, {
              'dateTimeFrom': '2027-01-18T13:50:00+01:00',
              'dateTimeTo': '2027-01-18T15:20:00+01:00',
              'wholeDay': false,
            }),
            status: 201,
          ),
          contains('an appointment from'),
          201,
        ),
        'whole days for hours': (
          _json(_wholeDays('2027-01-18'), status: 201),
          contains('over whole days'),
          201,
        ),
        'private for standard': (
          _json(_with(_meeting, changes: {'privacy': 'private'}), status: 201),
          contains('of privacy "private" instead of "standard"'),
          201,
        ),
        'no privacy': (
          _json(_with(_meeting, changes: {'privacy': null}), status: 201),
          contains('of privacy "none" instead of "standard"'),
          201,
        ),
        "a colleague's appointment": (
          _json(_with(_other, changes: {'id': _meetingId, 'name': _name})),
          contains('not organised by $_me'),
          200,
        ),
      };
      for (final MapEntry(key: name, value: (answer, message, status))
          in answers.entries) {
        test(name, () async {
          final (server, planner) = await serve({
            _create: [answer],
          });

          await expectLater(
            planner.planMeeting(name: _name, from: _from, to: _to),
            throwsA(
              _unconfirmed(
                allOf(
                  contains('planMeeting'),
                  contains('the creation of standard appointment "$_name"'),
                  message,
                  contains('look for it in the own calendar'),
                ),
                statusCode: status,
              ),
            ),
          );
          expect(server.plannerPosts, [_create]);
        });
      }

      test('a whole day answered on another day', () async {
        final (server, planner) = await serve({
          _create: [_json(_wholeDays('2027-01-19'), status: 201)],
        });

        await expectLater(
          planner.planMeeting(
            name: _name,
            from: DateTime(2027, 1, 18),
            to: DateTime(2027, 1, 18),
            wholeDay: true,
          ),
          throwsA(
            _unconfirmed(
              allOf(
                contains('on 2027-01-18 (whole day)'),
                contains('over the whole days from 2027-01-19 to 2027-01-19'),
              ),
            ),
          ),
        );
        expect(server.plannerPosts, [_create]);
      });

      test('hours answered for a whole day', () async {
        final (_, planner) = await serve({
          _create: [_json(_meeting, status: 201)],
        });

        await expectLater(
          planner.planMeeting(
            name: _name,
            from: DateTime(2027, 1, 18),
            to: DateTime(2027, 1, 18),
            wholeDay: true,
          ),
          throwsA(_unconfirmed(contains('not whole days'))),
        );
      });

      test('the connection drops after the create went out', () async {
        final (server, planner) = await serve(
          {},
          failures: {_create: _dropped},
        );

        await expectLater(
          planner.planMeeting(name: _name, from: _from, to: _to),
          throwsA(
            _unconfirmed(
              contains('no answer came in'),
              statusCode: isNull,
              cause: isA<SmartschoolConnectionError>(),
            ),
          ),
        );
        expect(server.plannerPosts, [_create]);
      });

      test('a session refused for the create is not retried after logging in '
          'again: no login, no second create', () async {
        final (server, planner) = await serve({
          _create: [_toLogin, _json(_meeting, status: 201)],
        });

        await expectLater(
          planner.planMeeting(name: _name, from: _from, to: _to),
          throwsA(_notRetried),
        );
        expect(server.log, isNot(contains('GET /login')));
        expect(server.plannerPosts, [_create]);
      });
    });
  });

  // ---------------------------------------------------------------------------
  // planMeeting with locations (#268)
  // ---------------------------------------------------------------------------

  group('PlannerService.planMeeting with locations (#268)', () {
    test('sends the rooms and text locations as the web client does, each '
        'once and without the white space around a text; an answer that '
        'gives them in another order confirms it', () async {
      final (server, planner) = await serve({
        _create: [
          _json(_at(_meeting, [_sporthal, _room]), status: 201),
        ],
      });

      final meeting = await planner.planMeeting(
        name: _name,
        from: _from,
        to: _to,
        locations: [
          _room,
          const PlannerLocation.text('  Sporthal '),
          _room,
          _sporthal,
        ],
      );

      expect(
        server.one(_create).body,
        _createBody(
          period: _timed,
          locations: [_sent(_room), _sent(_sporthal)],
        ),
      );
      expect(server.plannerPosts, [_create]);
      expect(meeting.locations.map((location) => location.title), [
        'Sporthal',
        'A.101',
      ]);
    });

    test('a room without a type goes out as a mini-db-item; a room of a '
        'timetable slot as it is', () async {
      const bare = PlannerLocation(
        id: _roomId,
        platformId: 4069,
        platformName: 'Springfield Academy',
        title: 'A.101',
      );
      final (server, planner) = await serve({
        _create: [
          _json(_at(_meeting, [_room]), status: 201),
        ],
      });

      await planner.planMeeting(
        name: _name,
        from: _from,
        to: _to,
        locations: [bare],
      );

      expect((server.one(_create).body! as Map<String, dynamic>)['locations'], [
        _sent(_room),
      ]);
    });

    group('refuses before sending anything', () {
      final cases = <String, PlannerLocation>{
        'a room without an ID': const PlannerLocation(
          id: ' ',
          platformId: 4069,
          title: 'A.101',
        ),
        'a text location without a text': const PlannerLocation.text('  '),
        'a text location longer than 255 characters': PlannerLocation.text(
          'x' * 256,
        ),
      };
      for (final MapEntry(key: name, value: location) in cases.entries) {
        test(name, () async {
          final (server, planner) = await serve({});

          await expectLater(
            planner.planMeeting(
              name: _name,
              from: _from,
              to: _to,
              locations: [_room, location],
            ),
            throwsA(
              isA<ArgumentError>().having((e) => e.name, 'name', 'locations'),
            ),
          );
          expect(server.log, isEmpty);
        });
      }

      test('a text location of 255 characters goes out', () async {
        final long = PlannerLocation.text('x' * 255);
        final (server, planner) = await serve({
          _create: [
            _json(_at(_meeting, [long]), status: 201),
          ],
        });

        await planner.planMeeting(
          name: _name,
          from: _from,
          to: _to,
          locations: [long],
        );
        expect(server.plannerPosts, [_create]);
      });
    });

    group('an answer without the locations asked for does not confirm the '
        'create', () {
      final answers = <String, (List<PlannerLocation>, String)>{
        'no location': (const [], 'an appointment in no location'),
        'another room': ([_otherRoom], 'an appointment in room A.102'),
        'the room only': ([_room], 'an appointment in room A.101'),
        'another text': (
          [_room, const PlannerLocation.text('Turnzaal')],
          'text "Turnzaal"',
        ),
      };
      for (final MapEntry(key: name, value: (locations, message))
          in answers.entries) {
        test(name, () async {
          final (server, planner) = await serve({
            _create: [_json(_at(_meeting, locations), status: 201)],
          });

          await expectLater(
            planner.planMeeting(
              name: _name,
              from: _from,
              to: _to,
              locations: [_room, _sporthal],
            ),
            throwsA(
              _unconfirmed(
                allOf(
                  contains('in room A.101, text "Sporthal"'),
                  contains(message),
                  contains('look for it in the own calendar'),
                ),
                statusCode: 201,
              ),
            ),
          );
          expect(server.plannerPosts, [_create]);
        });
      }
    });
  });

  // ---------------------------------------------------------------------------
  // rescheduleMeeting
  // ---------------------------------------------------------------------------

  group('PlannerService.rescheduleMeeting', () {
    final later = (
      from: DateTime.utc(2027, 1, 19, 12, 40),
      to: DateTime.utc(2027, 1, 19, 14, 20),
    );
    final laterAnswer = _in(_meeting, {
      'dateTimeFrom': '2027-01-19T13:40:00+01:00',
      'dateTimeTo': '2027-01-19T15:20:00+01:00',
      'wholeDay': false,
    });

    test('reads the appointment again and sends the new period to '
        'planned-meetings/{platformId}/{id}/reschedule', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting)],
        _reschedule: [_json(laterAnswer)],
      });

      final moved = await planner.rescheduleMeeting(
        _listed(_meeting),
        from: later.from,
        to: later.to,
      );

      expect(server.plannerLog, [_readMeeting, _reschedule]);
      expect(server.one(_reschedule).body, {
        'period': {
          'dateTimeFrom': '2027-01-19T12:40:00+00:00',
          'dateTimeTo': '2027-01-19T14:20:00+00:00',
          'wholeDay': false,
        },
      });
      expect(moved.period.from.isAtSameMomentAs(later.from), isTrue);
      expect(moved.period.to.isAtSameMomentAs(later.to), isTrue);
    });

    test('to whole days, and back to hours', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting), _json(_wholeDays('2027-01-19'))],
        _reschedule: [
          _json(_wholeDays('2027-01-19', '2027-01-20')),
          _json(laterAnswer),
        ],
      });

      final days = await planner.rescheduleMeeting(
        _listed(_meeting),
        from: DateTime(2027, 1, 19),
        to: DateTime(2027, 1, 20),
        wholeDay: true,
      );
      expect(days.period.wholeDay, isTrue);
      final hours = await planner.rescheduleMeeting(
        days,
        from: later.from,
        to: later.to,
      );
      expect(hours.period.wholeDay, isFalse);

      expect(
        [
          for (final r in server.requests)
            if (r.label == _reschedule) r.body,
        ],
        [
          {
            'period': _wholeDaysWire(
              DateTime(2027, 1, 19),
              DateTime(2027, 1, 20),
            ),
          },
          {
            'period': {
              'dateTimeFrom': '2027-01-19T12:40:00+00:00',
              'dateTimeTo': '2027-01-19T14:20:00+00:00',
              'wholeDay': false,
            },
          },
        ],
      );
    });

    test('sends nothing when the appointment is in that period already: '
        'the same moments, or the same whole days at the planner\'s own '
        'hours', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting), _json(_wholeDays('2027-01-18'))],
      });

      final same = await planner.rescheduleMeeting(
        _listed(_meeting),
        from: _from,
        to: _to,
      );
      expect(same.id, _meetingId);
      final sameDay = await planner.rescheduleMeeting(
        _listed(_meeting),
        from: DateTime(2027, 1, 18, 10),
        to: DateTime(2027, 1, 18, 11),
        wholeDay: true,
      );
      expect(sameDay.period.wholeDay, isTrue);

      expect(server.plannerPosts, isEmpty);
    });

    test('a refused session is retried once after logging in again: the '
        'change sets a value', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting)],
        _reschedule: [_toLogin, _json(laterAnswer)],
      });

      await planner.rescheduleMeeting(
        _listed(_meeting),
        from: later.from,
        to: later.to,
      );

      expect(server.log.sublist(server.log.indexOf(_reschedule)), [
        _reschedule,
        ..._login,
        _reschedule,
      ]);
    });

    test('an answer in another period is not confirmed', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting)],
        _reschedule: [_json(_meeting)],
      });

      await expectLater(
        planner.rescheduleMeeting(
          _listed(_meeting),
          from: later.from,
          to: later.to,
        ),
        throwsA(
          _unconfirmed(
            allOf(
              contains('rescheduleMeeting'),
              contains('the reschedule of planned-meetings $_meetingId'),
              contains('an appointment from'),
              contains('read the appointment again'),
            ),
            statusCode: 200,
          ),
        ),
      );
      expect(server.plannerPosts, [_reschedule]);
    });

    test('a period it refuses, and an element that is not an appointment: '
        'an ArgumentError, before anything is sent', () async {
      final (server, planner) = await serve({});

      await expectLater(
        planner.rescheduleMeeting(_listed(_meeting), from: _to, to: _from),
        throwsA(isA<ArgumentError>().having((e) => e.name, 'name', 'to')),
      );
      await expectLater(
        planner.rescheduleMeeting(
          _listed(_assignment),
          from: later.from,
          to: later.to,
        ),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'meeting')
              .having(
                (e) => e.message,
                'message',
                contains('not an appointment'),
              ),
        ),
      );
      expect(server.log, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // changeMeetingLocations (#268)
  // ---------------------------------------------------------------------------

  group('PlannerService.changeMeetingLocations (#268)', () {
    test('reads the appointment again and sends the locations to '
        'planned-meetings/{platformId}/{id}/change-locations, as the web '
        'client does', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting)],
        _changeLocations: [
          _json(_at(_meeting, [_sporthal, _room])),
        ],
      });

      final changed = await planner.changeMeetingLocations(_listed(_meeting), [
        _room,
        _sporthal,
      ]);

      expect(server.plannerLog, [_readMeeting, _changeLocations]);
      final change = server.one(_changeLocations);
      expect(change.query, isEmpty);
      expect(change.body, {
        'locations': [_sent(_room), _sent(_sporthal)],
      });
      expect(changed.id, _meetingId);
      expect(changed.locations.map((location) => location.title), [
        'Sporthal',
        'A.101',
      ]);
    });

    test('no locations takes them away', () async {
      final (server, planner) = await serve({
        _readMeeting: [
          _json(_at(_meeting, [_room, _sporthal])),
        ],
        _changeLocations: [_json(_meeting)],
      });

      final changed = await planner.changeMeetingLocations(
        _listed(_meeting),
        const [],
      );

      expect(server.one(_changeLocations).body, {'locations': <Object>[]});
      expect(changed.locations, isEmpty);
    });

    test('one room for another', () async {
      final (server, planner) = await serve({
        _readMeeting: [
          _json(_at(_meeting, [_room])),
        ],
        _changeLocations: [
          _json(_at(_meeting, [_otherRoom])),
        ],
      });

      final changed = await planner.changeMeetingLocations(_listed(_meeting), [
        _otherRoom,
      ]);

      expect(server.one(_changeLocations).body, {
        'locations': [_sent(_otherRoom)],
      });
      expect(changed.locations.single.id, _otherRoomId);
    });

    test('sends nothing when the appointment has those locations already, '
        'in any order, a room in another case, a text with white space '
        'around it; and none for an appointment without any', () async {
      final (server, planner) = await serve({
        _readMeeting: [
          _json(_at(_meeting, [_sporthal, _room])),
          _json(_meeting),
        ],
      });

      final same = await planner.changeMeetingLocations(_listed(_meeting), [
        const PlannerLocation(
          id: 'B0000000-0000-4000-8000-000000000041',
          platformId: 4069,
          title: 'A.101',
        ),
        const PlannerLocation.text(' Sporthal'),
      ]);
      expect(same.locations, hasLength(2));
      final none = await planner.changeMeetingLocations(
        _listed(_meeting),
        const [],
      );
      expect(none.locations, isEmpty);

      expect(server.plannerPosts, isEmpty);
    });

    test('a refused session is retried once after logging in again: the '
        'change sets a value', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting)],
        _changeLocations: [
          _toLogin,
          _json(_at(_meeting, [_room])),
        ],
      });

      await planner.changeMeetingLocations(_listed(_meeting), [_room]);

      expect(server.log.sublist(server.log.indexOf(_changeLocations)), [
        _changeLocations,
        ..._login,
        _changeLocations,
      ]);
    });

    test(
      'an answer without the locations asked for is not confirmed',
      () async {
        final (server, planner) = await serve({
          _readMeeting: [_json(_meeting)],
          _changeLocations: [
            _json(_at(_meeting, [_otherRoom])),
          ],
        });

        await expectLater(
          planner.changeMeetingLocations(_listed(_meeting), [_room]),
          throwsA(
            _unconfirmed(
              allOf(
                contains('changeMeetingLocations'),
                contains(
                  'the change of the locations of planned-meetings $_meetingId',
                ),
                contains('to room A.101'),
                contains('an appointment in room A.102'),
                contains('read the appointment again'),
              ),
              statusCode: 200,
            ),
          ),
        );
        expect(server.plannerPosts, [_changeLocations]);
      },
    );

    test('another element in the answer is not confirmed', () async {
      final (_, planner) = await serve({
        _readMeeting: [_json(_meeting)],
        _changeLocations: [
          _json(_at(_with(_meeting, changes: {'id': _otherId}), [_room])),
        ],
      });

      await expectLater(
        planner.changeMeetingLocations(_listed(_meeting), [_room]),
        throwsA(_unconfirmed(contains('element $_otherId'))),
      );
    });

    test('an appointment the planner does not let the user give locations '
        '(no canUserChangeLocations)', () async {
      final (server, planner) = await serve({
        _readMeeting: [
          _json(
            _with(_meeting, capabilities: {'canUserChangeLocations': false}),
          ),
        ],
      });

      await expectLater(
        planner.changeMeetingLocations(_listed(_meeting), [_room]),
        throwsA(
          _refused(
            contains('canUserChangeLocations not set'),
            reason: PlannerWriteRefusalReason.notAllowed,
            flags: ['canUserChangeLocations'],
          ),
        ),
      );
      expect(server.plannerPosts, isEmpty);
    });

    test('locations it refuses, and an element that is not an appointment: '
        'an ArgumentError, before anything is sent', () async {
      final (server, planner) = await serve({});

      await expectLater(
        planner.changeMeetingLocations(_listed(_meeting), [
          const PlannerLocation.text(''),
        ]),
        throwsA(
          isA<ArgumentError>().having((e) => e.name, 'name', 'locations'),
        ),
      );
      await expectLater(
        planner.changeMeetingLocations(_listed(_assignment), [_room]),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'meeting')
              .having(
                (e) => e.message,
                'message',
                contains('not an appointment'),
              ),
        ),
      );
      expect(server.log, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // trashMeeting
  // ---------------------------------------------------------------------------

  group('PlannerService.trashMeeting', () {
    test('reads the appointment again, moves it to the trash once without a '
        'body, and checks that it is gone', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting), _json(_notFound, status: 404)],
        _trash: [_json('[]')],
      });

      await planner.trashMeeting(_listed(_meeting));

      expect(server.plannerLog, [_readMeeting, _trash, _readMeeting]);
      expect(server.one(_trash).body, isNull);
      expect(server.log.where((l) => l.startsWith('DELETE')), isEmpty);
    });

    test(
      'an appointment still there after the trash is not confirmed',
      () async {
        final (server, planner) = await serve({
          _readMeeting: [_json(_meeting)],
          _trash: [_json('[]')],
        });

        await expectLater(
          planner.trashMeeting(_listed(_meeting)),
          throwsA(
            _unconfirmed(
              allOf(
                contains('trashMeeting'),
                contains('still has the appointment'),
              ),
            ),
          ),
        );
        expect(server.plannerPosts, [_trash]);
      },
    );

    test('a session refused for the trash is not retried after logging in '
        'again', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting)],
        _trash: [_toLogin, _json('[]')],
      });

      await expectLater(
        planner.trashMeeting(_listed(_meeting)),
        throwsA(_notRetried),
      );
      expect(server.log, isNot(contains('GET /login')));
      expect(server.plannerPosts, [_trash]);
    });

    test('an appointment that is gone: nothing is sent', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_notFound, status: 404)],
      });

      await expectLater(
        planner.trashMeeting(_listed(_meeting)),
        throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
      );
      expect(server.plannerPosts, isEmpty);
    });

    test('an element that is not an appointment: an ArgumentError, before '
        'anything is sent', () async {
      final (server, planner) = await serve({});

      await expectLater(
        planner.trashMeeting(_listed(_assignment)),
        throwsA(isA<ArgumentError>().having((e) => e.name, 'name', 'meeting')),
      );
      expect(server.log, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // The edits of #87 on an appointment
  // ---------------------------------------------------------------------------

  group('the edits on an appointment', () {
    test('renameElement and changePublicInfo send to the planned-meetings '
        'routes; the info follows the public info', () async {
      const newName = 'Toezicht examens (6de jaar)';
      const info = '<p>Lokaal 101 &amp; 102</p>';
      final renamed = _with(_meeting, changes: {'name': newName});
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting), _json(renamed)],
        _rename: [_json(renamed)],
        _changePublic: [
          _json(_with(renamed, changes: {'publicInfo': info, 'info': info})),
        ],
      });

      final afterRename = await planner.renameElement(
        _listed(_meeting),
        newName,
      );
      final afterInfo = await planner.changePublicInfo(afterRename, info);

      expect(server.plannerPosts, [_rename, _changePublic]);
      expect(server.one(_rename).body, {'newName': newName});
      expect(server.one(_changePublic).body, {'newInfo': info});
      expect(afterInfo.name, newName);
      expect(afterInfo.publicInfo, info);
      expect(afterInfo.info, info);
    });

    test('changePrivateInfo is refused: an appointment has no private info '
        '(no canUserChangePrivateInfo)', () async {
      final (server, planner) = await serve({
        _readMeeting: [_json(_meeting)],
      });

      await expectLater(
        planner.changePrivateInfo(_listed(_meeting), '<p>Geheim</p>'),
        throwsA(
          _refused(
            contains('canUserChangePrivateInfo not set'),
            reason: PlannerWriteRefusalReason.notAllowed,
            flags: ['canUserChangePrivateInfo'],
          ),
        ),
      );
      expect(server.plannerPosts, isEmpty);
      expect(server.log, isNot(contains(_changePrivate)));
    });
  });

  // ---------------------------------------------------------------------------
  // The refusals of every change of an appointment
  // ---------------------------------------------------------------------------

  group('every change of an appointment refuses, sending nothing', () {
    final changes =
        <String, Future<Object?> Function(PlannerService, PlannedElement)>{
          'renameElement': (planner, meeting) =>
              planner.renameElement(meeting, 'Nieuw'),
          'changePublicInfo': (planner, meeting) =>
              planner.changePublicInfo(meeting, '<p>Nieuw</p>'),
          'rescheduleMeeting': (planner, meeting) => planner.rescheduleMeeting(
            meeting,
            from: DateTime.utc(2027, 1, 19, 12, 40),
            to: DateTime.utc(2027, 1, 19, 14, 20),
          ),
          'changeMeetingLocations': (planner, meeting) =>
              planner.changeMeetingLocations(meeting, [_room]),
          'trashMeeting': (planner, meeting) => planner.trashMeeting(meeting),
        };

    for (final MapEntry(key: operation, value: change) in changes.entries) {
      group(operation, () {
        test("a colleague's appointment", () async {
          final (server, planner) = await serve({
            _readOther: [_json(_other)],
          });

          await expectLater(
            change(planner, _listed(_other)),
            throwsA(
              _refused(
                allOf(contains(operation), contains('Wim Willems')),
                reason: PlannerWriteRefusalReason.notOwn,
                element: _otherId,
              ),
            ),
          );
          expect(server.plannerPosts, isEmpty);
        });

        test(
          'an appointment the planner does not let the user change',
          () async {
            final (server, planner) = await serve({
              _readMeeting: [
                _json(
                  _with(
                    _meeting,
                    capabilities: {'canUserEdit': false, 'canUserTrash': false},
                  ),
                ),
              ],
            });

            await expectLater(
              change(planner, _listed(_meeting)),
              throwsA(
                _refused(
                  contains(operation),
                  reason: PlannerWriteRefusalReason.notAllowed,
                  flags: operation == 'trashMeeting'
                      ? ['canUserTrash']
                      : contains('canUserEdit'),
                ),
              ),
            );
            expect(server.plannerPosts, isEmpty);
          },
        );

        for (final MapEntry(key: name, value: (parts, named))
            in _sharedParts.entries) {
          test('an appointment with $name', () async {
            final (server, planner) = await serve({
              _readMeeting: [_json(_with(_meeting, changes: parts))],
            });

            await expectLater(
              change(planner, _listed(_meeting)),
              throwsA(
                _refused(
                  allOf(
                    contains(operation),
                    contains('reaches others than you'),
                    contains(named),
                  ),
                  reason: PlannerWriteRefusalReason.sharedMeeting,
                ),
              ),
            );
            expect(server.plannerPosts, isEmpty);
          });
        }

        for (final MapEntry(key: name, value: parts)
            in _repeatedParts.entries) {
          test('an appointment with $name', () async {
            final (server, planner) = await serve({
              _readMeeting: [_json(_with(_meeting, changes: parts))],
            });

            await expectLater(
              change(planner, _listed(_meeting)),
              throwsA(
                _refused(
                  allOf(contains(operation), contains('repeats')),
                  reason: PlannerWriteRefusalReason.recurring,
                ),
              ),
            );
            expect(server.plannerPosts, isEmpty);
          });
        }
      });
    }

    test(
      'empty repeat options and an empty recurrence are no series',
      () async {
        final (server, planner) = await serve({
          _readMeeting: [
            _json(
              _with(
                _meeting,
                changes: {
                  'repeatOptions': <String, Object?>{},
                  'recurrence': {
                    'originalPlannedElementId': null,
                    'originalRecurrenceDate': null,
                  },
                },
              ),
            ),
          ],
          _rename: [
            _json(_with(_meeting, changes: {'name': 'Nieuw'})),
          ],
        });

        final renamed = await planner.renameElement(_listed(_meeting), 'Nieuw');
        expect(renamed.name, 'Nieuw');
        expect(server.plannerPosts, [_rename]);
      },
    );
  });

  // ---------------------------------------------------------------------------
  // The whole flow
  // ---------------------------------------------------------------------------

  test('the flow of the issue against a planner that keeps its state: plan '
      'an appointment, find it in the own week, rename it, change its info, '
      'reschedule it, leave a colleague\'s appointment alone, move it to the '
      'trash, and find it gone', () async {
    // A planner with nothing in the own week, that changes as the live
    // planner did: the create makes an appointment that the week lists at
    // once, the edits and the reschedule change it, the trash takes it (its
    // detail is 404).
    String? meeting;

    _Answer? planner(_Request request) {
      final body = request.body;
      switch (request.label) {
        case _readWeek:
          return _json('[${[?meeting].join(',')}]');
        case _create:
          final create = body! as Map<String, dynamic>;
          expect(create['calendars'], [
            {'type': 'user', 'userId': _me},
          ]);
          expect(create['extraParticipants'], {'users': <Object>[]});
          meeting = _with(
            _meeting,
            changes: {
              'name': create['name'],
              'publicInfo': create['publicInfo'],
              'info': create['publicInfo'],
              'privacy': create['privacy'],
              'period': {...create['period'] as Map, 'deadline': false},
            },
          );
          return _json(meeting!, status: 201);
        case _readMeeting:
          return meeting == null
              ? _json(_notFound, status: 404)
              : _json(meeting!);
        case _readOther:
          return _json(_other);
        case _rename:
          meeting = _with(
            meeting!,
            changes: {'name': (body! as Map<String, dynamic>)['newName']},
          );
          return _json(meeting!);
        case _changePublic:
          final info = (body! as Map<String, dynamic>)['newInfo'];
          meeting = _with(
            meeting!,
            changes: {'publicInfo': info, 'info': info},
          );
          return _json(meeting!);
        case _reschedule:
          final period = (body! as Map<String, dynamic>)['period'] as Map;
          meeting = _with(
            meeting!,
            changes: {
              'period': {...period, 'deadline': false},
            },
          );
          return _json(meeting!);
        case _trash:
          expect(body, isNull, reason: 'the trash has no body');
          meeting = null;
          return _json('[]');
      }
      return null;
    }

    final (server, service) = await serve({}, respond: planner);
    final me = await service.ownCalendar();
    final week = (
      from: DateTime.utc(2027, 1, 17, 23),
      to: DateTime.utc(2027, 1, 24, 22, 59, 59),
    );
    expect(
      await service.getPlannedElements(me, from: week.from, to: week.to),
      isEmpty,
    );

    final planned = await service.planMeeting(
      name: '[dartschool test] Toezicht examens',
      from: _from,
      to: _to,
      private: true,
    );
    expect(planned.isPrivate, isTrue);

    final listed = await service.getPlannedElements(
      me,
      from: week.from,
      to: week.to,
      types: {PlannedElementType.meeting},
    );
    expect(listed.map((e) => e.id), [_meetingId]);
    expect(listed.single.type, PlannedElementType.meeting);
    expect(listed.single.isPrivate, isTrue);

    final renamed = await service.renameElement(
      listed.single,
      '[dartschool test] Toezicht',
    );
    final informed = await service.changePublicInfo(
      renamed,
      '<p>Lokaal 101</p>',
    );
    final moved = await service.rescheduleMeeting(
      informed,
      from: DateTime.utc(2027, 1, 19, 12, 40),
      to: DateTime.utc(2027, 1, 19, 14, 20),
    );
    expect(moved.name, '[dartschool test] Toezicht');
    expect(moved.publicInfo, '<p>Lokaal 101</p>');
    expect(
      moved.period.from.isAtSameMomentAs(DateTime.utc(2027, 1, 19, 12, 40)),
      isTrue,
    );

    // A colleague's appointment is left alone, and the refusal says whose it
    // is (#100).
    final colleagues = _listed(_other);
    final notOwn = isA<SmartschoolPlannerWriteRefusedError>()
        .having((e) => e.reason, 'reason', PlannerWriteRefusalReason.notOwn)
        .having(
          (e) => e.element?.organiserUsers.map((u) => u.name),
          'organisers',
          ['Wim Willems'],
        );
    await expectLater(
      service.rescheduleMeeting(colleagues, from: _from, to: _to),
      throwsA(notOwn),
    );
    await expectLater(service.trashMeeting(colleagues), throwsA(notOwn));

    await service.trashMeeting(moved);
    await expectLater(
      service.getDetail(moved),
      throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
    );
    expect(
      await service.getPlannedElements(me, from: week.from, to: week.to),
      isEmpty,
    );

    // A second trash finds it gone, and sends nothing.
    await expectLater(
      service.trashMeeting(moved),
      throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
    );

    expect(server.plannerPosts, [
      _create,
      _rename,
      _changePublic,
      _reschedule,
      _trash,
    ]);
    expect(server.log.where((l) => l.startsWith('DELETE')), isEmpty);
  });

  test('the flow of #268 against a planner that keeps its state: plan an '
      'appointment in the room of a timetable slot, find it in the room\'s '
      'calendar, give it a text location instead, find the room free again, '
      'give it the room back, move it to the trash, and find the room free '
      'and the appointment gone', () async {
    // A planner with a timetable slot in room A.101 on the Monday and
    // nothing in the room on the Saturday; the room's calendar lists the
    // appointment while it has the room, as the live planner did.
    const slotId = 'e0000000-0000-4000-8000-000000000034';
    final slot = _at(
      _with(
        _assignment,
        changes: {
          'id': slotId,
          'name': null,
          'plannedElementType': 'planned-placeholders',
          'period': {
            'dateTimeFrom': '2027-01-18T08:25:00+01:00',
            'dateTimeTo': '2027-01-18T09:15:00+01:00',
            'wholeDay': false,
            'deadline': false,
          },
        },
      ),
      [_room],
    );
    String? meeting;

    bool inRoom() =>
        meeting != null &&
        (jsonDecode(meeting!)['locations'] as List).any(
          (location) => (location as Map)['id'] == _roomId,
        );

    _Answer? planner(_Request request) {
      final body = request.body;
      switch (request.label) {
        case _readWeek:
          return _json('[${[slot, ?meeting].join(',')}]');
        case _readRoom:
          return _json('[${[if (inRoom()) meeting!].join(',')}]');
        case _create:
          final create = body! as Map<String, dynamic>;
          expect(create['calendars'], [
            {'type': 'user', 'userId': _me},
          ]);
          expect(create['reservations'], isEmpty);
          meeting = _with(
            _meeting,
            changes: {
              'name': create['name'],
              'privacy': create['privacy'],
              'period': {...create['period'] as Map, 'deadline': false},
              'locations': [
                for (final location in create['locations'] as List)
                  if ((location as Map)['type'] == 'text')
                    _answered(PlannerLocation.text(location['text'] as String))
                  else if (location['id'] == _roomId)
                    _answered(_room),
              ],
            },
          );
          return _json(meeting!, status: 201);
        case _readMeeting:
          return meeting == null
              ? _json(_notFound, status: 404)
              : _json(meeting!);
        case _changeLocations:
          final locations =
              (body! as Map<String, dynamic>)['locations'] as List;
          meeting = _at(meeting!, [
            for (final location in locations)
              if ((location as Map)['type'] == 'text')
                PlannerLocation.text(location['text'] as String)
              else if (location['id'] == _roomId)
                _room,
          ]);
          return _json(meeting!);
        case _rename:
          meeting = _with(
            meeting!,
            changes: {'name': (body! as Map<String, dynamic>)['newName']},
          );
          return _json(meeting!);
        case _trash:
          meeting = null;
          return _json('[]');
      }
      return null;
    }

    final (server, service) = await serve({}, respond: planner);
    final me = await service.ownCalendar();
    final monday = (
      from: DateTime.utc(2027, 1, 17, 23),
      to: DateTime.utc(2027, 1, 18, 22, 59, 59),
    );
    final saturday = (
      from: DateTime.utc(2027, 1, 22, 23),
      to: DateTime.utc(2027, 1, 23, 22, 59, 59),
    );

    // The room of the Monday's slot, free on the Saturday.
    final timetable = await service.getPlannedElements(
      me,
      from: monday.from,
      to: monday.to,
      types: {PlannedElementType.placeholder},
    );
    final room = timetable.single.locations.single;
    expect(room.id, _roomId);
    Future<List<PlannedElement>> roomOnSaturday() => service.getPlannedElements(
      room.calendar,
      from: saturday.from,
      to: saturday.to,
    );
    expect(await roomOnSaturday(), isEmpty);

    final planned = await service.planMeeting(
      name: '[dartschool test] Toezicht examens',
      from: DateTime.utc(2027, 1, 23, 12, 40),
      to: DateTime.utc(2027, 1, 23, 14, 20),
      private: true,
      locations: timetable.single.locations,
    );
    expect(planned.locations.single.title, 'A.101');
    expect((await roomOnSaturday()).map((e) => e.id), [_meetingId]);

    final texted = await service.changeMeetingLocations(planned, [_sporthal]);
    expect(texted.locations.single.isText, isTrue);
    expect(await roomOnSaturday(), isEmpty);

    final roomed = await service.changeMeetingLocations(texted, [room]);
    expect(roomed.locations.single.id, _roomId);
    expect((await roomOnSaturday()).map((e) => e.id), [_meetingId]);

    // Its rooms do not make it reach others: the other changes go on.
    final renamed = await service.renameElement(
      roomed,
      '[dartschool test] Toezicht',
    );
    expect(renamed.locations.single.id, _roomId);

    await service.trashMeeting(renamed);
    expect(await roomOnSaturday(), isEmpty);
    await expectLater(
      service.getDetail(renamed),
      throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
    );

    expect(server.plannerPosts, [
      _create,
      _changeLocations,
      _changeLocations,
      _rename,
      _trash,
    ]);
    expect(server.one(_create).body, containsPair('locations', [_sent(_room)]));
  });
}
