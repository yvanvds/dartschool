// Tests for issue #258: the allowlist of the writes of an LVS note
// (LvsWire.writes), next to that of the reads (LvsWire.reads).
//
// The writes of a note (the save of a new note, an edit, a delete: the
// commands that #260 to #262 send, as the research of those issues wrote
// them down) are on a list of their own, sent by methods of their own
// (LvsWire.dispatchWrite, sendWrite): a read never goes out as a write, nor
// a write as a read. The list keeps a write to one note of one pupil: no
// other pupils (`bulkPupils` `[]`), no assignees (`fixedData` `{"title",
// "assignees": []}`), `itemID` `0` for a new note, `bulkEdit` `0` for an
// edit, `itemType` `1` (a pupil's note) for a delete, and IDs that are IDs;
// no attachments of another note (`filesToCopy` `{}`, and `filesToDelete`
// `{}` on a save), and on an edit the attachments it removes as
// `{"<file id>": "<file name>"}` (#263). Anything else is refused before it is sent, with an error that names no
// value. An allowed write goes out once: not again after logging in.
//
// The IDs are fakes of the reserved range (test/fixtures/lvs/FAKES.md).
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_smartschool/flutter_smartschool.dart';
import 'package:flutter_smartschool/src/services/lvs_wire.dart';
import 'package:flutter_smartschool/src/xml_interface.dart';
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

/// A Smartschool whose LVS dispatchers answer every request with [status]
/// (`200` with an empty `showStartPage`, or with no other editor for the
/// edit lock of #261; or `401`, a refused session). It fails the test on any
/// other request: a login above all.
class _Lvs implements HttpClientAdapter {
  _Lvs({this.status = 200});

  final int status;

  /// Every request that reached it, as `METHOD path?query`.
  final requests = <String>[];

  /// The form of each of them.
  final forms = <Map<dynamic, dynamic>>[];

  /// The headers of each of them, by their names in lower case.
  final headers = <Map<String, String>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add('${options.method} ${uri.path}?${uri.query}');
    final data = options.data;
    forms.add(data is Map ? data : const {});
    headers.add({
      for (final MapEntry(:key, :value) in options.headers.entries)
        key.toLowerCase(): '$value',
    });
    final file = uri.queryParameters['file'];
    if (options.method != 'POST' ||
        uri.path != '/' ||
        uri.queryParameters['module'] != 'LVS' ||
        (file != 'dispatcher' && file != 'jqDispatcher_item')) {
      fail('Not a request of the LVS dispatcher: ${options.method} $uri');
    }
    return ResponseBody.fromString(
      status != 200
          ? ''
          : file == 'dispatcher'
          ? '<server><response><status>ok</status><actions/></response>'
                '</server>'
          : '{"editorExists":0}',
      status,
      headers: {
        Headers.contentTypeHeader: ['application/xml; charset=UTF-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<(_Lvs, LvsWire)> _wire({int status = 200}) async {
  final server = _Lvs(status: status);
  final client = await SmartschoolClient.create(
    _Credentials(),
    cacheDir: tempCacheDir(),
  );
  addTearDown(client.dispose);
  client.dio.httpClientAdapter = server;
  return (server, LvsWire(client));
}

/// The params of a save of a new note, as #260 sends them (`Testnotitie`
/// fakes).
const _save = {
  'groupID': '900101',
  'fixedData': '{"title":"Testnotitie","assignees":[]}',
  'variableData': '{"900601":"Testtekst."}',
  'itemID': '0',
  'userID': '900001',
  'catID': '900401',
  'private': '0',
  'filesToDelete': '{}',
  'createDate': '1917072000',
  'toolbarSide': 'left',
  'bulkEdit': '1',
  'bulkPupils': '[]',
  'gotoAfterItemSave': 'catitems',
  'refreshPupilNotes': '0',
  'filesToCopy': '{}',
  'referenceId': 'undefined',
};

/// The params of an edit of note 900321, as #261 sends them.
final _edit = {..._save, 'itemID': '900321', 'bulkEdit': '0'};

/// The params of a delete of note 900321, as #262 sends them.
const _delete = {'itemID': '900321', 'itemType': '1', 'catID': '900401'};

/// The `command` form field of the command of [write] with [params], any
/// params: built as the dispatcher takes it, without the checks of
/// LvsCommand.build, to try what the services never send.
String _command(LvsWrite write, Map<String, String> params) =>
    XmlInterface.buildCommand(
      write.command!.subsystem,
      write.command!.action,
      params,
    );

/// [params] without the param [name].
Map<String, String> _without(Map<String, String> params, String name) => {
  for (final MapEntry(:key, :value) in params.entries)
    if (key != name) key: value,
};

/// A [SmartschoolLvsRequestNotAllowedError] for a POST to `/` whose message
/// quotes no value of the params.
final _notAllowed = isA<SmartschoolLvsRequestNotAllowedError>()
    .having((e) => e.method, 'method', 'POST')
    .having((e) => e.path, 'path', '/')
    .having((e) => e.message, 'message', contains('Nothing was sent'))
    .having((e) => e.message, 'message', isNot(contains('9001')))
    .having((e) => e.message, 'message', isNot(contains('9002')))
    .having((e) => e.message, 'message', isNot(contains('9003')))
    .having((e) => e.message, 'message', isNot(contains('9004')))
    .having((e) => e.message, 'message', isNot(contains('Testnotitie')));

void main() {
  forbidRealNetwork();

  group('the allowlist of the writes of a note (#258)', () {
    test('the save, the edit and the delete are on it, as the services will '
        'send them, and on no list of reads', () {
      for (final (write, params) in [
        (LvsWire.saveNote, _save),
        (LvsWire.editNote, _edit),
        (LvsWire.deleteNote, _delete),
      ]) {
        final form = {'command': _command(write, params)};
        expect(
          LvsWire.writeOf(
            'POST',
            '/',
            query: LvsWire.dispatcherQuery,
            form: form,
          ),
          same(write),
          reason: write.what,
        );
        expect(
          LvsWire.readOf(
            'POST',
            '/',
            query: LvsWire.dispatcherQuery,
            form: form,
          ),
          isNull,
          reason: write.what,
        );
      }
      expect(LvsWire.writes, [
        LvsWire.saveNote,
        LvsWire.editNote,
        LvsWire.deleteNote,
        // The edit lock of a note (#261).
        LvsWire.noteEditorCheck,
        LvsWire.noteEditorForce,
      ]);
    });

    test('an edit that removes attachments, by their IDs and names, is on it '
        '(#263)', () {
      for (final files in [
        '{}',
        '{"900801":"Testbijlage.pdf"}',
        '{"900801":"Testbijlage.pdf","900802":"Testverslag.pdf"}',
      ]) {
        expect(
          LvsWire.writeOf(
            'POST',
            '/',
            query: LvsWire.dispatcherQuery,
            form: {
              'command': _command(LvsWire.editNote, {
                ..._edit,
                'filesToDelete': files,
              }),
            },
          ),
          same(LvsWire.editNote),
          reason: files,
        );
      }
    });

    test('no read is a write', () {
      for (final read in LvsWire.reads) {
        final command = read.command;
        if (command == null) continue;
        final form = {
          'command': command.build({
            for (final name in command.params) name: '900001',
          }),
        };
        expect(
          LvsWire.writeOf(
            'POST',
            '/',
            query: LvsWire.dispatcherQuery,
            form: form,
          ),
          isNull,
          reason: read.what,
        );
      }
    });

    test('the params a write must carry are params it may carry', () {
      for (final write in LvsWire.writes) {
        expect(
          write.formFields,
          containsAll(write.checkedForm.keys),
          reason: write.what,
        );
        // The edit lock (#261) is no command of the XML dispatcher.
        final command = write.command;
        if (command == null) continue;
        expect(
          command.params,
          containsAll([
            ...command.fixedParams.keys,
            ...command.checkedParams.keys,
          ]),
          reason: write.what,
        );
      }
    });

    test('a write for other pupils too, with assignees, with other params, or '
        'not as the services send it, is refused before it is sent', () async {
      final (server, wire) = await _wire();

      final refused = <(String, LvsWrite, Map<String, String>)>[
        // Other pupils who get the same note, none, or not as JSON.
        ('bulk pupils', LvsWire.saveNote, {..._save, 'bulkPupils': '[900002]'}),
        ('no bulkPupils', LvsWire.saveNote, _without(_save, 'bulkPupils')),
        ('bulk pupils', LvsWire.editNote, {..._edit, 'bulkPupils': '[900002]'}),
        // Assignees, who are notified; and a fixedData of another shape.
        (
          'assignees',
          LvsWire.saveNote,
          {
            ..._save,
            'fixedData': '{"title":"Testnotitie","assignees":[900201]}',
          },
        ),
        (
          'assignees',
          LvsWire.editNote,
          {
            ..._edit,
            'fixedData': '{"title":"Testnotitie","assignees":["900201"]}',
          },
        ),
        (
          'no assignees',
          LvsWire.saveNote,
          {..._save, 'fixedData': '{"title":"Testnotitie"}'},
        ),
        (
          'another key',
          LvsWire.saveNote,
          {
            ..._save,
            'fixedData': '{"title":"Testnotitie","assignees":[],"notify":true}',
          },
        ),
        (
          'no title',
          LvsWire.saveNote,
          {..._save, 'fixedData': '{"title":null,"assignees":[]}'},
        ),
        ('not JSON', LvsWire.saveNote, {..._save, 'fixedData': 'Testnotitie'}),
        ('no fixedData', LvsWire.saveNote, _without(_save, 'fixedData')),
        // Another param (one of another command).
        ('a param more', LvsWire.saveNote, {..._save, 'viewed': '1'}),
        ('a param more', LvsWire.deleteNote, {..._delete, 'userID': '900001'}),
        // A save that names a note there is already, or none.
        ('itemID', LvsWire.saveNote, {..._save, 'itemID': '900321'}),
        ('no itemID', LvsWire.saveNote, _without(_save, 'itemID')),
        // IDs that are not IDs, or missing.
        ('userID', LvsWire.saveNote, {..._save, 'userID': '0'}),
        ('userID', LvsWire.saveNote, {..._save, 'userID': '900001,900002'}),
        ('no userID', LvsWire.saveNote, _without(_save, 'userID')),
        ('groupID', LvsWire.editNote, {..._edit, 'groupID': ''}),
        ('catID', LvsWire.saveNote, {..._save, 'catID': '-900401'}),
        // An edit for every pupil of a note written for several; of no note.
        ('bulkEdit', LvsWire.editNote, {..._edit, 'bulkEdit': '1'}),
        ('no bulkEdit', LvsWire.editNote, _without(_edit, 'bulkEdit')),
        ('itemID 0', LvsWire.editNote, {..._edit, 'itemID': '0'}),
        // A delete of a class note, or without its note or category.
        ('itemType', LvsWire.deleteNote, {..._delete, 'itemType': '2'}),
        ('no itemType', LvsWire.deleteNote, _without(_delete, 'itemType')),
        ('no catID', LvsWire.deleteNote, _without(_delete, 'catID')),
        ('itemID', LvsWire.deleteNote, {..._delete, 'itemID': 'all'}),
        // Attachments of another note copied or deleted by a save; copied by
        // an edit; deleted by an edit not as {"<file id>": "<file name>"}
        // (#263).
        (
          'filesToDelete',
          LvsWire.saveNote,
          {..._save, 'filesToDelete': '{"900801":"Testbijlage.pdf"}'},
        ),
        (
          'no filesToDelete',
          LvsWire.saveNote,
          _without(_save, 'filesToDelete'),
        ),
        (
          'filesToCopy',
          LvsWire.saveNote,
          {..._save, 'filesToCopy': '{"900801":"Testbijlage.pdf"}'},
        ),
        (
          'filesToCopy',
          LvsWire.editNote,
          {..._edit, 'filesToCopy': '{"900801":"Testbijlage.pdf"}'},
        ),
        ('no filesToCopy', LvsWire.editNote, _without(_edit, 'filesToCopy')),
        (
          'filesToDelete not JSON',
          LvsWire.editNote,
          {..._edit, 'filesToDelete': 'Testbijlage.pdf'},
        ),
        (
          'filesToDelete as a list',
          LvsWire.editNote,
          {..._edit, 'filesToDelete': '["900801"]'},
        ),
        (
          'filesToDelete by a name',
          LvsWire.editNote,
          {..._edit, 'filesToDelete': '{"Testbijlage.pdf":"900801"}'},
        ),
        (
          'filesToDelete without a name',
          LvsWire.editNote,
          {..._edit, 'filesToDelete': '{"900801":900801}'},
        ),
        (
          'no filesToDelete',
          LvsWire.editNote,
          _without(_edit, 'filesToDelete'),
        ),
      ];
      for (final (why, write, params) in refused) {
        await expectLater(
          wire.sendWrite(
            '/',
            query: LvsWire.dispatcherQuery,
            form: {'command': _command(write, params)},
          ),
          throwsA(_notAllowed),
          reason: '${write.what}: $why',
        );
        // As the services send it: a param more is no param of the command
        // (LvsCommand.build), the others are refused on the wire.
        await expectLater(
          wire.dispatchWrite(write, params),
          throwsA(why == 'a param more' ? isA<ArgumentError>() : _notAllowed),
          reason: '${write.what}: $why',
        );
      }

      // Not one command alone, another field, another file, a query more.
      final save = _command(LvsWire.saveNote, _save);
      final bare = <(String, Map<String, String>, Map<String, String>)>[
        (
          'two commands',
          LvsWire.dispatcherQuery,
          {
            'command': save.replaceFirst(
              '</request>',
              '<command><subsystem>lvs_items</subsystem><action>delItem'
                  '</action><params/></command></request>',
            ),
          },
        ),
        ('a field more', LvsWire.dispatcherQuery, {'command': save, 'id': '1'}),
        (
          'another file',
          const {'module': 'LVS', 'file': 'jqDispatcher_item'},
          {'command': save},
        ),
        (
          'a query more',
          {...LvsWire.dispatcherQuery, 'function': 'save'},
          {'command': save},
        ),
        ('no command', LvsWire.dispatcherQuery, const {}),
      ];
      for (final (why, query, form) in bare) {
        await expectLater(
          wire.sendWrite('/', query: query, form: form),
          throwsA(_notAllowed),
          reason: why,
        );
      }

      expect(server.requests, isEmpty);
    });

    test('a write is no read, and a read no write: each is refused by the '
        "other's methods", () async {
      final (server, wire) = await _wire();

      for (final (write, params) in [
        (LvsWire.saveNote, _save),
        (LvsWire.editNote, _edit),
        (LvsWire.deleteNote, _delete),
      ]) {
        await expectLater(
          wire.send(
            'POST',
            '/',
            query: LvsWire.dispatcherQuery,
            form: {'command': _command(write, params)},
          ),
          throwsA(
            _notAllowed.having(
              (e) => e.message,
              'message',
              contains('not one of its reads'),
            ),
          ),
          reason: write.what,
        );
      }
      await expectLater(
        wire.sendWrite(
          '/',
          query: LvsWire.dispatcherQuery,
          form: {
            'command': LvsWire.categoryNotes.command!.build({
              'catID': '900401',
              'userID': '900001',
            }),
          },
        ),
        throwsA(
          _notAllowed
              .having(
                (e) => e.message,
                'message',
                contains('not one of its writes'),
              )
              .having(
                (e) => e.message,
                'message',
                contains('the command lvs_cats/getUserCatItems'),
              ),
        ),
      );

      expect(server.requests, isEmpty);
    });

    test('an allowed write goes out once, as a form of one command with '
        'X-Requested-With', () async {
      final (server, wire) = await _wire();

      final response = await wire.dispatchWrite(LvsWire.saveNote, _save);

      expect(response.statusCode, 200);
      expect(server.requests, ['POST /?module=LVS&file=dispatcher']);
      expect(server.forms.single.keys, ['command']);
      expect(
        LvsWire.writeOf(
          'POST',
          '/',
          query: LvsWire.dispatcherQuery,
          form: {'command': '${server.forms.single['command']}'},
        ),
        same(LvsWire.saveNote),
      );
      expect(server.headers.single['x-requested-with'], 'XMLHttpRequest');
    });

    test('a write that Smartschool refuses the session for is not sent '
        'again: no login, no second note', () async {
      final (server, wire) = await _wire(status: 401);

      await expectLater(
        wire.dispatchWrite(LvsWire.saveNote, _save),
        throwsA(
          isA<SmartschoolSessionExpiredError>().having(
            (e) => e.message,
            'message',
            isNot(contains('9000')),
          ),
        ),
      );

      expect(server.requests, ['POST /?module=LVS&file=dispatcher']);
    });
  });

  group('the edit lock of a note on the allowlist of writes (#261)', () {
    const check =
        '/?module=LVS&file=jqDispatcher_item&function=checkItemEditor';

    test('the check and the take-over of the lock of one note, by its ID, '
        'and on no list of reads', () {
      for (final write in [LvsWire.noteEditorCheck, LvsWire.noteEditorForce]) {
        final form = {'itemID': '900321'};
        expect(
          LvsWire.writeOf('POST', '/', query: write.fixedQuery, form: form),
          same(write),
          reason: write.what,
        );
        expect(
          LvsWire.readOf('POST', '/', query: write.fixedQuery, form: form),
          isNull,
          reason: write.what,
        );
      }
      expect(LvsWire.noteEditorCheck.fixedQuery, {
        'module': 'LVS',
        'file': 'jqDispatcher_item',
        'function': 'checkItemEditor',
      });
      expect(LvsWire.noteEditorForce.fixedQuery['function'], 'forceMeAsEditor');
    });

    test('another function of the lock (deleteEditor), no ID, an ID that is '
        'not one, a field more, or a GET: refused before it is sent', () async {
      final (server, wire) = await _wire();
      final query = LvsWire.noteEditorCheck.fixedQuery;

      final refused = <(String, Map<String, String>, Map<String, String>)>[
        (
          'deleteEditor',
          {...query, 'function': 'deleteEditor'},
          {'itemID': '900321'},
        ),
        (
          'another file',
          {...query, 'file': 'jqDispatcher_settings'},
          {'itemID': '900321'},
        ),
        (
          'no function',
          {'module': 'LVS', 'file': 'jqDispatcher_item'},
          {'itemID': '900321'},
        ),
        ('no ID', query, const {}),
        ('an ID of 0', query, {'itemID': '0'}),
        ('not an ID', query, {'itemID': '9003 21'}),
        ('a field more', query, {'itemID': '900321', 'force': '1'}),
      ];
      for (final (why, query, form) in refused) {
        await expectLater(
          wire.sendWrite('/', query: query, form: form),
          throwsA(_notAllowed),
          reason: why,
        );
      }
      await expectLater(
        wire.send('POST', '/', query: query, form: {'itemID': '900321'}),
        throwsA(
          _notAllowed.having(
            (e) => e.message,
            'message',
            contains('not one of its reads'),
          ),
        ),
      );
      expect(LvsWire.writeOf('GET', '/', query: query, form: const {}), isNull);

      expect(server.requests, isEmpty);
    });

    test('the check goes out once, as a form of the ID alone, and not again '
        'when Smartschool refuses the session', () async {
      final (server, wire) = await _wire();
      final query = LvsWire.noteEditorCheck.fixedQuery;

      final response = await wire.sendWrite(
        '/',
        query: query,
        form: {'itemID': '900321'},
      );
      expect(response.statusCode, 200);
      expect(server.requests, ['POST $check']);
      expect(server.forms.single, {'itemID': '900321'});

      final (refused, refusedWire) = await _wire(status: 401);
      await expectLater(
        refusedWire.sendWrite('/', query: query, form: {'itemID': '900321'}),
        throwsA(isA<SmartschoolSessionExpiredError>()),
      );
      expect(refused.requests, ['POST $check']);
    });
  });
}
