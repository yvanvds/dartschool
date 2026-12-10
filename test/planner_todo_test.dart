// Tests for issue #267: the own to-do's ("Eigen to-do", `planned-to-dos`) of
// the own planner: listing them (`PlannerService.getToDos`), adding one
// (`addToDo`), marking it as done and not done (`resolveToDo`,
// `unresolveToDo`), moving it to the planner's trash (`trashToDo`), the
// edits of #87 (`renameElement`, `changePublicInfo`) on a to-do, and
// `PlannedElement.isResolved` and `PlannedElementCapabilities.canResolve`.
//
// The answers below are written by hand in the shape of the live planner
// API, as the developer's own planner answered it on 2026-12-08 (two test
// to-do's, far ahead, each moved to the trash again):
//   - POST /planner/api/v1/planned-to-dos/ -> 201 with the to-do
//       (`resolvedStatus` `unresolved`, organised by the user only, no
//       participants, calendars, privacy, `info` or `privateInfo`); a whole
//       day is kept at `00:00:00` to `23:59:59`
//   - POST .../planned-to-dos/{platformId}/{id}/resolve and .../unresolve
//       (no body) -> 200 with the to-do (`resolvedStatus` `resolved`,
//       `unresolved`); a second `unresolve` is answered 200 too
//   - POST .../planned-to-dos/{platformId}/{id}/rename and
//       .../change-public-info -> 200 with the to-do
//   - POST .../planned-to-dos/{platformId}/{id}/trash (no body) -> 200 `[]`;
//       the detail is 404 afterwards
//   - GET  .../planned-elements/user/{id}?from=&to=&types=planned-to-dos
//       lists it at once, done or not, without its `publicInfo`
// with fakes for every name, picture, user and element ID and every text
// ("Jan Janssens" is the authenticated user `4069_1001_0`, "Wim Willems" a
// colleague). The capabilities are trimmed to the flags that matter. The
// answers the planner did not give live (a colleague's to-do, unusable
// answers) are made up from those.
//
// The fake Smartschool answers only the requests each test scripts (and the
// login chain), and fails the test on any other request: `DELETE`, `pin`,
// `change-user-color`, `user-settings/save/todo`, the bulk endpoints, the
// period trash and a second create or trash never get an answer.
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

const _toDoId = 'e0000000-0000-4000-8000-000000000041';
const _otherId = 'e0000000-0000-4000-8000-000000000042';
const _assignmentId = 'e0000000-0000-4000-8000-000000000043';

const _api = '/planner/api/v1';
const _createPath = '$_api/planned-to-dos/';
const _toDoPath = '$_api/planned-to-dos/4069/$_toDoId';
const _otherPath = '$_api/planned-to-dos/4069/$_otherId';
const _weekPath = '$_api/planned-elements/user/$_me';

/// The requests, as the fake logs them (method and path, without the
/// query).
const _create = 'POST $_createPath';
const _readToDo = 'GET $_toDoPath';
const _resolve = 'POST $_toDoPath/resolve';
const _unresolve = 'POST $_toDoPath/unresolve';
const _rename = 'POST $_toDoPath/rename';
const _changePublic = 'POST $_toDoPath/change-public-info';
const _changePrivate = 'POST $_toDoPath/change-private-info';
const _trash = 'POST $_toDoPath/trash';
const _readOther = 'GET $_otherPath';
const _readWeek = 'GET $_weekPath';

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

/// The planner's answer to the create (`201`), as the detail of the to-do
/// reads too: the new to-do of the authenticated user on Wednesday 20
/// January 2027 from 10:00 to 10:30 (winter time, `+01:00`), not done, no
/// info.
const _toDo =
    '{"id":"$_toDoId","platformId":4069,"linkedPlannedElement":null,'
    '"name":"Rapportcommentaren nalezen","color":"tangerine-500",'
    '"icon":"icon_fill_flag","publicInfo":"",'
    '"period":{"dateTimeFrom":"2027-01-20T10:00:00+01:00",'
    '"dateTimeTo":"2027-01-20T10:30:00+01:00","wholeDay":false,'
    '"deadline":false},"organisers":{"users":[$_jan],"groups":[]},'
    '"attachments":[],"weblinks":[],"reservations":[],'
    '"capabilities":{"canUserTrash":true,"canUserDelete":true,'
    '"canUserEdit":true,"canUserChangePublicInfo":true,'
    '"canUserReplace":false,"canUserReschedule":true,"canUserPin":true,'
    '"canUserResolve":true,"canUserRename":true,"canUserChangeIcon":true,'
    '"canUserChangeUserColor":true,"canUserLinkToDo":false},'
    '"resolvedStatus":"unresolved","plannedElementType":"planned-to-dos",'
    '"sort":"20270120100000_2__Rapportcommentaren nalezen",'
    '"unconfirmed":false,"pinned":false,"reminders":[],'
    '"joinIds":{"from":"f0000000-0000-5000-8000-000000000041",'
    '"to":"f0000000-0000-5000-8000-000000000042"}}';

/// [_toDo] as the calendar lists it: without its info, attachments,
/// weblinks, reservations and reminders, and with fewer capabilities (no
/// `canUserRename`).
const _toDoListed =
    '{"id":"$_toDoId","platformId":4069,"name":"Rapportcommentaren nalezen",'
    '"icon":"icon_fill_flag","color":"tangerine-500",'
    '"period":{"dateTimeFrom":"2027-01-20T10:00:00+01:00",'
    '"dateTimeTo":"2027-01-20T10:30:00+01:00","wholeDay":false,'
    '"deadline":false},"organisers":{"users":[$_jan],"groups":[]},'
    '"capabilities":{"canUserTrash":true,"canUserDelete":true,'
    '"canUserEdit":true,"canUserChangePublicInfo":true,'
    '"canUserReplace":false,"canUserReschedule":true,"canUserPin":true,'
    '"canUserResolve":true,"canUserChangeUserColor":true,'
    '"canUserRestoreFromTrash":false},'
    '"plannedElementType":"planned-to-dos","resolvedStatus":"unresolved",'
    '"sort":"20270120100000_2__Rapportcommentaren nalezen",'
    '"unconfirmed":false,"pinned":false,'
    '"joinIds":{"from":"f0000000-0000-5000-8000-000000000041",'
    '"to":"f0000000-0000-5000-8000-000000000042"}}';

/// [_toDo] done.
final _done = _with(_toDo, changes: {'resolvedStatus': 'resolved'});

/// A colleague's to-do (Wim Willems), as its detail reads: the planner lets
/// the user change nothing of it.
final _other = _with(
  _toDo,
  changes: {
    'id': _otherId,
    'name': 'Verslag schrijven',
    'organisers': {
      'users': [jsonDecode(_wim)],
      'groups': <Object>[],
    },
  },
  capabilities: {
    'canUserTrash': false,
    'canUserDelete': false,
    'canUserEdit': false,
    'canUserChangePublicInfo': false,
    'canUserReschedule': false,
    'canUserResolve': false,
    'canUserRename': false,
  },
);

/// An assignment of the authenticated user: not a to-do.
const _assignment =
    '{"id":"$_assignmentId","platformId":4069,"name":"Test: lussen",'
    '"period":{"dateTimeFrom":"2027-01-20T11:10:00+01:00",'
    '"dateTimeTo":"2027-01-20T12:00:00+01:00","wholeDay":false,'
    '"deadline":true},"organisers":{"users":[$_jan],"groups":[]},'
    '"capabilities":{"canUserTrash":true,"canUserEdit":true},'
    '"plannedElementType":"planned-assignments"}';

/// The name the tests add the to-do with: that of [_toDo].
const _name = 'Rapportcommentaren nalezen';

/// 10:00 and 10:30 on 20 January 2027 in Belgium (`+01:00`).
final _from = DateTime.utc(2027, 1, 20, 9);
final _to = DateTime.utc(2027, 1, 20, 9, 30);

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

/// [json], a to-do, in [period] (as the planner writes one).
String _in(String json, Map<String, Object?> period) => _with(
  json,
  changes: {
    'period': {'deadline': false, ...period},
  },
);

/// [_toDo] as the planner answers it after a whole-day create from [first]
/// to [last] (`2027-01-20`): from `00:00:00` on the first day to `23:59:59`
/// on the last, as it keeps them.
String _wholeDays(String first, [String? last]) => _in(_toDo, {
  'dateTimeFrom': '${first}T00:00:00+01:00',
  'dateTimeTo': '${last ?? first}T23:59:59+01:00',
  'wholeDay': true,
});

/// [json] as the calendar lists it (`getPlannedElements`).
PlannedElement _listed(String json) =>
    PlannerService.parsePlannedElements(jsonDecode('[$json]')).single;

/// The body the planner's web client sends to create a to-do (as tried
/// live), with [name], [period], [publicInfo], [icon] and [color].
Map<String, Object?> _createBody({
  String name = _name,
  required Map<String, Object?> period,
  String publicInfo = '',
  String icon = 'icon_fill_flag',
  String color = 'tangerine-500',
}) => {
  'organisers': <String, Object?>{},
  'participants': {
    'groups': <Object>[],
    'users': <Object>[],
    'userRoles': <Object>[],
  },
  'courses': <Object>[],
  'period': period,
  'name': name,
  'publicInfo': publicInfo,
  'icon': icon,
  'color': color,
  'weblinks': <Object>[],
  'reservations': <Object>[],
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
  'dateTimeFrom': PlannerService.formatDateTime(
    DateTime(first.year, first.month, first.day),
  ),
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
  Object? element = _toDoId,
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

/// An [ArgumentError] for the argument [name].
Matcher _argumentError(String name) =>
    throwsA(isA<ArgumentError>().having((e) => e.name, 'name', name));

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
  // Reading a to-do
  // ---------------------------------------------------------------------------

  group('a to-do as the planner gives it', () {
    test('its detail is a PlannedElementType.toDo, organised by the user, '
        'not done, that the user may mark; with only a public info', () {
      final toDo = PlannerService.parsePlannedElementDetail(jsonDecode(_toDo));
      expect(toDo.type, PlannedElementType.toDo);
      expect(toDo.typeName, 'planned-to-dos');
      expect(toDo.resolvedStatus, 'unresolved');
      expect(toDo.isResolved, isFalse);
      expect(toDo.capabilities.canResolve, isTrue);
      expect(toDo.capabilities.canTrash, isTrue);
      expect(toDo.capabilities.canChangePrivateInfo, isFalse);
      expect(toDo.organiserUsers.single.id, _me);
      expect(toDo.participantGroups, isEmpty);
      expect(toDo.participantUsers, isEmpty);
      expect(toDo.isPrivate, isNull);
      expect(toDo.pinned, isFalse);
      expect(toDo.icon, PlannerService.defaultToDoIcon);
      expect(toDo.publicInfo, '');
      expect(toDo.info, '');
      expect(toDo.privateInfo, '');
    });

    test('as the calendar lists it, and done', () {
      final listed = _listed(_toDoListed);
      expect(listed.type, PlannedElementType.toDo);
      expect(listed.isResolved, isFalse);
      expect(listed.capabilities.canResolve, isTrue);
      expect(listed.capabilities.canRename, isFalse);

      expect(_listed(_done).isResolved, isTrue);
      expect(
        PlannerService.parsePlannedElementDetail(jsonDecode(_done)).isResolved,
        isTrue,
      );
    });

    test('an element without a resolvedStatus is neither done nor not '
        'done, and has no canResolve', () {
      final assignment = _listed(_assignment);
      expect(assignment.resolvedStatus, isNull);
      expect(assignment.isResolved, isNull);
      expect(assignment.capabilities.canResolve, isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // getToDos
  // ---------------------------------------------------------------------------

  group('PlannerService.getToDos', () {
    final week = (
      from: DateTime.utc(2027, 1, 17, 23),
      to: DateTime.utc(2027, 1, 24, 22, 59, 59),
    );

    test('lists the to-do\'s of the own planner in the period: '
        'planned-elements/user/{me} with types=planned-to-dos, done ones '
        'too', () async {
      final doneOne = _with(
        _toDoListed,
        changes: {'id': _otherId, 'resolvedStatus': 'resolved'},
      );
      final (server, planner) = await serve({
        _readWeek: [_json('[$_toDoListed,$doneOne]')],
      });

      final toDos = await planner.getToDos(from: week.from, to: week.to);

      expect(server.plannerLog, [_readWeek]);
      expect(server.one(_readWeek).query, {
        'from': '2027-01-17T23:00:00+00:00',
        'to': '2027-01-24T22:59:59+00:00',
        'types': 'planned-to-dos',
      });
      expect(toDos.map((t) => t.id), [_toDoId, _otherId]);
      expect(toDos.map((t) => t.type), everyElement(PlannedElementType.toDo));
      expect(toDos.map((t) => t.isResolved), [false, true]);
    });

    test('an end before the start: an ArgumentError, before anything is '
        'sent', () async {
      final (server, planner) = await serve({});

      await expectLater(
        planner.getToDos(from: week.to, to: week.from),
        _argumentError('to'),
      );
      expect(server.log, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // addToDo
  // ---------------------------------------------------------------------------

  group('PlannerService.addToDo', () {
    test('reads the user, then creates the to-do once with the body the web '
        'client sends, ending 30 minutes after its start by default, and '
        'returns it from the 201', () async {
      final (server, planner) = await serve({
        _create: [_json(_toDo, status: 201)],
      });

      final toDo = await planner.addToDo(name: _name, from: _from);

      expect(server.log, ['GET /course-list/api/v1/courses', 'GET /', _create]);
      final create = server.one(_create);
      expect(create.query, isEmpty);
      expect(create.body, _createBody(period: _timed));
      expect(PlannerService.defaultToDoDuration, const Duration(minutes: 30));

      expect(toDo, isA<PlannedElementDetail>());
      expect(toDo.id, _toDoId);
      expect(toDo.type, PlannedElementType.toDo);
      expect(toDo.name, _name);
      expect(toDo.isResolved, isFalse);
      expect(toDo.period.from.isAtSameMomentAs(_from), isTrue);
      expect(toDo.period.to.isAtSameMomentAs(_to), isTrue);
      expect(toDo.period.wholeDay, isFalse);
      expect(toDo.organiserUsers.single.id, _me);
      expect(toDo.color, PlannerService.defaultToDoColor);
      expect(toDo.capabilities.canResolve, isTrue);
    });

    test('an end of its own; the period goes out as formatDateTime writes '
        'from and to', () async {
      final end = DateTime.utc(2027, 1, 20, 10, 15);
      final (server, planner) = await serve({
        _create: [
          _json(
            _in(_toDo, {
              'dateTimeFrom': '2027-01-20T10:00:00+01:00',
              'dateTimeTo': '2027-01-20T11:15:00+01:00',
              'wholeDay': false,
            }),
            status: 201,
          ),
        ],
      });

      final toDo = await planner.addToDo(name: _name, from: _from, to: end);

      final period =
          (server.one(_create).body! as Map<String, dynamic>)['period'] as Map;
      expect(period, {
        'dateTimeFrom': '2027-01-20T09:00:00+00:00',
        'dateTimeTo': '2027-01-20T10:15:00+00:00',
        'wholeDay': false,
      });
      expect(toDo.period.to.isAtSameMomentAs(end), isTrue);
    });

    test('a 200 with the to-do is accepted too', () async {
      final (_, planner) = await serve({
        _create: [_json(_toDo)],
      });

      final toDo = await planner.addToDo(name: _name, from: _from, to: _to);
      expect(toDo.id, _toDoId);
    });

    test('the name without the white space around it, the info, the icon '
        'and the colour', () async {
      const info = '<p>Klas 5A &amp; 5B</p>';
      final (server, planner) = await serve({
        _create: [
          _json(
            _with(
              _toDo,
              changes: {
                'publicInfo': info,
                'icon': 'icon_fill_star',
                'color': 'aqua-200',
              },
            ),
            status: 201,
          ),
        ],
      });

      final toDo = await planner.addToDo(
        name: '  $_name\n',
        from: _from,
        to: _to,
        publicInfo: info,
        icon: 'icon_fill_star',
        color: 'aqua-200',
      );

      expect(
        server.one(_create).body,
        _createBody(
          period: _timed,
          publicInfo: info,
          icon: 'icon_fill_star',
          color: 'aqua-200',
        ),
      );
      // A to-do has its public info only.
      expect(toDo.publicInfo, info);
      expect(toDo.info, '');
      expect(toDo.privateInfo, '');
      expect(toDo.color, 'aqua-200');
    });

    test('a whole day goes out from 00:00:00 to 23:59:59 of the day of from, '
        'which the planner keeps', () async {
      final (server, planner) = await serve({
        _create: [_json(_wholeDays('2027-01-20'), status: 201)],
      });

      final toDo = await planner.addToDo(
        name: _name,
        from: DateTime(2027, 1, 20, 13, 40),
        wholeDay: true,
      );

      expect(
        server.one(_create).body,
        _createBody(
          period: _wholeDaysWire(DateTime(2027, 1, 20), DateTime(2027, 1, 20)),
        ),
      );
      expect(toDo.period.wholeDay, isTrue);
    });

    test('whole days from one day to another', () async {
      final (server, planner) = await serve({
        _create: [_json(_wholeDays('2027-01-20', '2027-01-22'), status: 201)],
      });

      final toDo = await planner.addToDo(
        name: _name,
        from: DateTime(2027, 1, 20),
        to: DateTime(2027, 1, 22, 9),
        wholeDay: true,
      );

      expect(
        (server.one(_create).body! as Map<String, dynamic>)['period'],
        _wholeDaysWire(DateTime(2027, 1, 20), DateTime(2027, 1, 22)),
      );
      expect(toDo.period.wholeDay, isTrue);
    });

    group('refuses before sending anything', () {
      final cases =
          <String, (Future<Object?> Function(PlannerService), String)>{
            'an empty name': (
              (planner) => planner.addToDo(name: ' ', from: _from),
              'name',
            ),
            'an empty icon': (
              (planner) => planner.addToDo(name: _name, from: _from, icon: ' '),
              'icon',
            ),
            'a colour without a tint': (
              (planner) =>
                  planner.addToDo(name: _name, from: _from, color: 'tangerine'),
              'color',
            ),
            'a colour as a hex code': (
              (planner) =>
                  planner.addToDo(name: _name, from: _from, color: '#ff8800'),
              'color',
            ),
            'an empty colour': (
              (planner) => planner.addToDo(name: _name, from: _from, color: ''),
              'color',
            ),
            'an end before the start': (
              (planner) => planner.addToDo(name: _name, from: _to, to: _from),
              'to',
            ),
            'an end at the start': (
              (planner) => planner.addToDo(name: _name, from: _from, to: _from),
              'to',
            ),
            'whole days that end a day before they start': (
              (planner) => planner.addToDo(
                name: _name,
                from: DateTime(2027, 1, 21),
                to: DateTime(2027, 1, 20, 23, 59),
                wholeDay: true,
              ),
              'to',
            ),
          };
      for (final MapEntry(key: name, value: (call, argument))
          in cases.entries) {
        test(name, () async {
          final (server, planner) = await serve({});

          await expectLater(call(planner), _argumentError(argument));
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
          contains('a planned-assignments instead of a to-do'),
          201,
        ),
        'another name': (
          _json(_with(_toDo, changes: {'name': 'Iets anders'}), status: 201),
          contains('a to-do named "Iets anders"'),
          201,
        ),
        'another start': (
          _json(
            _in(_toDo, {
              'dateTimeFrom': '2027-01-20T10:10:00+01:00',
              'dateTimeTo': '2027-01-20T10:30:00+01:00',
              'wholeDay': false,
            }),
            status: 201,
          ),
          contains('a to-do from'),
          201,
        ),
        'whole days for hours': (
          _json(_wholeDays('2027-01-20'), status: 201),
          contains('over whole days'),
          201,
        ),
        "a colleague's to-do": (
          _json(_with(_other, changes: {'id': _toDoId, 'name': _name})),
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
            planner.addToDo(name: _name, from: _from, to: _to),
            throwsA(
              _unconfirmed(
                allOf(
                  contains('addToDo'),
                  contains('the creation of to-do "$_name"'),
                  message,
                  contains("look for it among the own to-do's (getToDos)"),
                  contains('trying again adds another to-do'),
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
          _create: [_json(_wholeDays('2027-01-21'), status: 201)],
        });

        await expectLater(
          planner.addToDo(
            name: _name,
            from: DateTime(2027, 1, 20),
            wholeDay: true,
          ),
          throwsA(
            _unconfirmed(
              allOf(
                contains('on 2027-01-20 (whole day)'),
                contains('over the whole days from 2027-01-21 to 2027-01-21'),
              ),
            ),
          ),
        );
        expect(server.plannerPosts, [_create]);
      });

      test('hours answered for a whole day', () async {
        final (_, planner) = await serve({
          _create: [_json(_toDo, status: 201)],
        });

        await expectLater(
          planner.addToDo(
            name: _name,
            from: DateTime(2027, 1, 20),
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
          planner.addToDo(name: _name, from: _from),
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
          _create: [_toLogin, _json(_toDo, status: 201)],
        });

        await expectLater(
          planner.addToDo(name: _name, from: _from),
          throwsA(_notRetried),
        );
        expect(server.log, isNot(contains('GET /login')));
        expect(server.plannerPosts, [_create]);
      });
    });
  });

  // ---------------------------------------------------------------------------
  // resolveToDo and unresolveToDo
  // ---------------------------------------------------------------------------

  group('PlannerService.resolveToDo and unresolveToDo', () {
    test('resolveToDo reads the to-do again and sends resolve without a '
        'body; it comes back done', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_toDo)],
        _resolve: [_json(_done)],
      });

      final done = await planner.resolveToDo(_listed(_toDoListed));

      expect(server.plannerLog, [_readToDo, _resolve]);
      expect(server.one(_resolve).body, isNull);
      expect(server.one(_resolve).query, isEmpty);
      expect(done.id, _toDoId);
      expect(done.isResolved, isTrue);
      expect(done.resolvedStatus, 'resolved');
    });

    test('unresolveToDo sends unresolve without a body; it comes back not '
        'done', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_done)],
        _unresolve: [_json(_toDo)],
      });

      final open = await planner.unresolveToDo(_listed(_done));

      expect(server.plannerLog, [_readToDo, _unresolve]);
      expect(server.one(_unresolve).body, isNull);
      expect(open.isResolved, isFalse);
    });

    test('sends nothing when the to-do is in that state already', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_done), _json(_toDo)],
      });

      final done = await planner.resolveToDo(_listed(_toDoListed));
      expect(done.isResolved, isTrue);
      final open = await planner.unresolveToDo(_listed(_done));
      expect(open.isResolved, isFalse);

      expect(server.plannerLog, [_readToDo, _readToDo]);
      expect(server.plannerPosts, isEmpty);
    });

    test('a refused session is retried once after logging in again: the mark '
        'sets a state', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_toDo)],
        _resolve: [_toLogin, _json(_done)],
      });

      final done = await planner.resolveToDo(_listed(_toDoListed));

      expect(done.isResolved, isTrue);
      expect(server.log.sublist(server.log.indexOf(_resolve)), [
        _resolve,
        ..._login,
        _resolve,
      ]);
    });

    group('an answer that does not confirm the mark', () {
      final answers = <String, (String, _Answer, Matcher)>{
        'resolve answered with the to-do not done': (
          'resolveToDo',
          _json(_toDo),
          contains('resolvedStatus is "unresolved" instead of "resolved"'),
        ),
        'unresolve answered with the to-do done': (
          'unresolveToDo',
          _json(_done),
          contains('resolvedStatus is "resolved" instead of "unresolved"'),
        ),
        'resolve answered with another element': (
          'resolveToDo',
          _json(_with(_done, changes: {'id': _otherId})),
          contains('element $_otherId'),
        ),
        'resolve answered without a status': (
          'resolveToDo',
          _json(_with(_toDo, changes: {'resolvedStatus': null})),
          contains('resolvedStatus is "none"'),
        ),
        'resolve answered with a 400': (
          'resolveToDo',
          _json(_badRequest, status: 400),
          contains('HTTP 400'),
        ),
      };
      for (final MapEntry(key: name, value: (operation, answer, message))
          in answers.entries) {
        test(name, () async {
          final resolve = operation == 'resolveToDo';
          final (server, planner) = await serve({
            _readToDo: [_json(resolve ? _toDo : _done)],
            resolve ? _resolve : _unresolve: [answer],
          });

          await expectLater(
            resolve
                ? planner.resolveToDo(_listed(_toDoListed))
                : planner.unresolveToDo(_listed(_done)),
            throwsA(
              _unconfirmed(
                allOf(
                  contains(operation),
                  contains('the mark of planned-to-dos $_toDoId'),
                  contains(resolve ? 'as done' : 'as not done'),
                  message,
                  contains('read the to-do again'),
                ),
              ),
            ),
          );
          expect(server.plannerPosts, [if (resolve) _resolve else _unresolve]);
        });
      }
    });

    test('a to-do that is gone: nothing is sent', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_notFound, status: 404)],
      });

      await expectLater(
        planner.resolveToDo(_listed(_toDoListed)),
        throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
      );
      await expectLater(
        planner.unresolveToDo(_listed(_done)),
        throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
      );
      expect(server.plannerPosts, isEmpty);
    });

    test('an element that is not a to-do: an ArgumentError, before anything '
        'is sent', () async {
      final (server, planner) = await serve({});

      await expectLater(
        planner.resolveToDo(_listed(_assignment)),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'toDo')
              .having((e) => e.message, 'message', contains('not a to-do')),
        ),
      );
      await expectLater(
        planner.unresolveToDo(_listed(_assignment)),
        _argumentError('toDo'),
      );
      expect(server.log, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // trashToDo
  // ---------------------------------------------------------------------------

  group('PlannerService.trashToDo', () {
    test('reads the to-do again, moves it to the trash once without a body, '
        'and checks that it is gone', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_toDo), _json(_notFound, status: 404)],
        _trash: [_json('[]')],
      });

      await planner.trashToDo(_listed(_toDoListed));

      expect(server.plannerLog, [_readToDo, _trash, _readToDo]);
      expect(server.one(_trash).body, isNull);
      expect(server.log.where((l) => l.startsWith('DELETE')), isEmpty);
    });

    test('a done to-do is trashed the same way', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_done), _json(_notFound, status: 404)],
        _trash: [_json('[]')],
      });

      await planner.trashToDo(_listed(_done));

      expect(server.plannerPosts, [_trash]);
    });

    test('a to-do still there after the trash is not confirmed', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_toDo)],
        _trash: [_json('[]')],
      });

      await expectLater(
        planner.trashToDo(_listed(_toDoListed)),
        throwsA(
          _unconfirmed(
            allOf(
              contains('trashToDo'),
              contains('still has the to-do'),
              contains('read the to-do again'),
            ),
          ),
        ),
      );
      expect(server.plannerPosts, [_trash]);
    });

    test('a session refused for the trash is not retried after logging in '
        'again', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_toDo)],
        _trash: [_toLogin, _json('[]')],
      });

      await expectLater(
        planner.trashToDo(_listed(_toDoListed)),
        throwsA(_notRetried),
      );
      expect(server.log, isNot(contains('GET /login')));
      expect(server.plannerPosts, [_trash]);
    });

    test('a to-do that is gone: nothing is sent', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_notFound, status: 404)],
      });

      await expectLater(
        planner.trashToDo(_listed(_toDoListed)),
        throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
      );
      expect(server.plannerPosts, isEmpty);
    });

    test('an element that is not a to-do: an ArgumentError, before anything '
        'is sent', () async {
      final (server, planner) = await serve({});

      await expectLater(
        planner.trashToDo(_listed(_assignment)),
        _argumentError('toDo'),
      );
      expect(server.log, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // The edits of #87 on a to-do
  // ---------------------------------------------------------------------------

  group('the edits on a to-do', () {
    test('renameElement and changePublicInfo send to the planned-to-dos '
        'routes; a to-do has no other info', () async {
      const newName = 'Rapportcommentaren 5A nalezen';
      const info = '<p>Klas 5A &amp; 5B</p>';
      final renamed = _with(_toDo, changes: {'name': newName});
      final (server, planner) = await serve({
        _readToDo: [_json(_toDo), _json(renamed)],
        _rename: [_json(renamed)],
        _changePublic: [
          _json(_with(renamed, changes: {'publicInfo': info})),
        ],
      });

      final afterRename = await planner.renameElement(
        _listed(_toDoListed),
        newName,
      );
      final afterInfo = await planner.changePublicInfo(afterRename, info);

      expect(server.plannerPosts, [_rename, _changePublic]);
      expect(server.one(_rename).body, {'newName': newName});
      expect(server.one(_changePublic).body, {'newInfo': info});
      expect(afterInfo.name, newName);
      expect(afterInfo.publicInfo, info);
      expect(afterInfo.info, '');
      expect(afterInfo.privateInfo, '');
    });

    test('changePrivateInfo is refused: a to-do has no private info (no '
        'canUserChangePrivateInfo)', () async {
      final (server, planner) = await serve({
        _readToDo: [_json(_toDo)],
      });

      await expectLater(
        planner.changePrivateInfo(_listed(_toDoListed), '<p>Geheim</p>'),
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
  // The refusals of every change of a to-do
  // ---------------------------------------------------------------------------

  group('every change of a to-do refuses, sending nothing', () {
    final changes =
        <
          String,
          (Future<Object?> Function(PlannerService, PlannedElement), Object?)
        >{
          'resolveToDo': (
            (planner, toDo) => planner.resolveToDo(toDo),
            ['canUserResolve'],
          ),
          'unresolveToDo': (
            (planner, toDo) => planner.unresolveToDo(toDo),
            ['canUserResolve'],
          ),
          'trashToDo': (
            (planner, toDo) => planner.trashToDo(toDo),
            ['canUserTrash'],
          ),
          'renameElement': (
            (planner, toDo) => planner.renameElement(toDo, 'Nieuw'),
            contains('canUserEdit'),
          ),
          'changePublicInfo': (
            (planner, toDo) => planner.changePublicInfo(toDo, '<p>Nieuw</p>'),
            contains('canUserEdit'),
          ),
        };

    for (final MapEntry(key: operation, value: (change, flags))
        in changes.entries) {
      group(operation, () {
        test("a colleague's to-do", () async {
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

        test('a to-do the planner does not let the user change', () async {
          final (server, planner) = await serve({
            _readToDo: [
              _json(
                _with(
                  _toDo,
                  capabilities: {
                    'canUserEdit': false,
                    'canUserResolve': false,
                    'canUserTrash': false,
                  },
                ),
              ),
            ],
          });

          await expectLater(
            change(planner, _listed(_toDoListed)),
            throwsA(
              _refused(
                contains(operation),
                reason: PlannerWriteRefusalReason.notAllowed,
                flags: flags,
              ),
            ),
          );
          expect(server.plannerPosts, isEmpty);
        });
      });
    }
  });

  // ---------------------------------------------------------------------------
  // The whole flow
  // ---------------------------------------------------------------------------

  test('the flow of the issue against a planner that keeps its state: add a '
      'to-do, find it among the own to-do\'s, mark it done and not done, '
      'rename it, change its info, leave a colleague\'s to-do alone, move it '
      'to the trash, and find it gone', () async {
    // A planner with no to-do's in the own week, that changes as the live
    // planner did: the create makes a to-do that the week lists at once, the
    // marks and edits change it, the trash takes it (its detail is 404).
    String? toDo;

    _Answer? planner(_Request request) {
      final body = request.body;
      switch (request.label) {
        case _readWeek:
          expect(request.query['types'], 'planned-to-dos');
          return _json('[${[?toDo].join(',')}]');
        case _create:
          final create = body! as Map<String, dynamic>;
          expect(create['organisers'], isEmpty);
          expect(create['participants'], {
            'groups': <Object>[],
            'users': <Object>[],
            'userRoles': <Object>[],
          });
          expect(create.containsKey('calendars'), isFalse);
          toDo = _with(
            _toDo,
            changes: {
              'name': create['name'],
              'publicInfo': create['publicInfo'],
              'period': {...create['period'] as Map, 'deadline': false},
            },
          );
          return _json(toDo!, status: 201);
        case _readToDo:
          return toDo == null ? _json(_notFound, status: 404) : _json(toDo!);
        case _readOther:
          return _json(_other);
        case _resolve || _unresolve:
          expect(body, isNull, reason: 'a mark has no body');
          toDo = _with(
            toDo!,
            changes: {
              'resolvedStatus': request.label == _resolve
                  ? 'resolved'
                  : 'unresolved',
            },
          );
          return _json(toDo!);
        case _rename:
          toDo = _with(
            toDo!,
            changes: {'name': (body! as Map<String, dynamic>)['newName']},
          );
          return _json(toDo!);
        case _changePublic:
          toDo = _with(
            toDo!,
            changes: {'publicInfo': (body! as Map<String, dynamic>)['newInfo']},
          );
          return _json(toDo!);
        case _trash:
          expect(body, isNull, reason: 'the trash has no body');
          toDo = null;
          return _json('[]');
      }
      return null;
    }

    final (server, service) = await serve({}, respond: planner);
    final week = (
      from: DateTime.utc(2027, 1, 17, 23),
      to: DateTime.utc(2027, 1, 24, 22, 59, 59),
    );
    expect(await service.getToDos(from: week.from, to: week.to), isEmpty);

    final added = await service.addToDo(
      name: '[dartschool test] Rapportcommentaren nalezen',
      from: _from,
    );
    expect(added.isResolved, isFalse);

    final listed = await service.getToDos(from: week.from, to: week.to);
    expect(listed.map((e) => e.id), [_toDoId]);
    expect(listed.single.type, PlannedElementType.toDo);

    final done = await service.resolveToDo(listed.single);
    expect(done.isResolved, isTrue);
    expect(
      (await service.getToDos(from: week.from, to: week.to)).single.isResolved,
      isTrue,
      reason: 'a done to-do stays listed',
    );
    final open = await service.unresolveToDo(done);
    expect(open.isResolved, isFalse);

    final renamed = await service.renameElement(
      open,
      '[dartschool test] Rapportcommentaren',
    );
    final informed = await service.changePublicInfo(renamed, '<p>Klas 5A</p>');
    expect(informed.name, '[dartschool test] Rapportcommentaren');
    expect(informed.publicInfo, '<p>Klas 5A</p>');

    // A colleague's to-do is left alone, and the refusal says whose it is
    // (#100).
    final colleagues = _listed(_other);
    final notOwn = isA<SmartschoolPlannerWriteRefusedError>()
        .having((e) => e.reason, 'reason', PlannerWriteRefusalReason.notOwn)
        .having(
          (e) => e.element?.organiserUsers.map((u) => u.name),
          'organisers',
          ['Wim Willems'],
        );
    await expectLater(service.resolveToDo(colleagues), throwsA(notOwn));
    await expectLater(service.trashToDo(colleagues), throwsA(notOwn));

    await service.trashToDo(informed);
    await expectLater(
      service.getDetail(informed),
      throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
    );
    expect(await service.getToDos(from: week.from, to: week.to), isEmpty);

    // A second trash finds it gone, and sends nothing.
    await expectLater(
      service.trashToDo(informed),
      throwsA(isA<SmartschoolPlannedElementNotFoundError>()),
    );

    expect(server.plannerPosts, [
      _create,
      _resolve,
      _unresolve,
      _rename,
      _changePublic,
      _trash,
    ]);
    expect(server.log.where((l) => l.startsWith('DELETE')), isEmpty);
  });
}
