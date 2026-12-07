// Tests for issue #262: the delete of a note in a pupil's file, as the
// logged-in teacher, through LvsService.deleteNote: the check before
// anything is sent (the note's IDs, and its rights: the `del` right, as the
// web client shows its delete button), the one write (lvs_items/delItem,
// itemType 1, by the allowlist of writes, once), and its answer
// (updateDelItems, check 1 for the note's ID). A note the LVS does not know
// is answered with the text `geen toegang`, which cannot be told from a
// refusal: a SmartschoolLvsAccessDeniedError.
//
// The answers are the hand-written fixtures of test/fixtures/lvs/
// (doc/lvs-privacy.md: never trimmed from a live answer): notes/
// category_edit.xml (a note the account may delete, read by getNotes as an
// app reads it) and notewrites/deleted.xml (the answer to its delete), in
// the shapes the research of #261 and #262 wrote down.
//
// The fake Smartschool fails the test on any request that is not the read
// of the note or its delete: a login above all.
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_smartschool/flutter_smartschool.dart';
import 'package:flutter_smartschool/src/services/lvs_wire.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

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

String _fixture(String name) =>
    File('test/fixtures/lvs/$name').readAsStringSync();

ResponseBody _answer(
  String body, {
  int status = 200,
  String contentType = 'application/xml; charset=UTF-8',
  Map<String, List<String>> headers = const {},
}) => ResponseBody.fromString(
  body,
  status,
  headers: {
    Headers.contentTypeHeader: [contentType],
    ...headers,
  },
);

/// The pupil, its class, and the category of the note
/// (notes/category_edit.xml).
const _pupil = 900001;
const _class = 900101;
const _category = 900411;

/// The note of notes/category_edit.xml, whose rights let the account
/// delete it.
const _noteId = 900321;

/// The note the account may delete (notes/category_edit.xml).
final _notes = _fixture('notes/category_edit.xml');

/// The LVS's answer to the delete of [_noteId] (notewrites/deleted.xml):
/// updateDelItems, check 1.
final _deleted = _fixture('notewrites/deleted.xml');

/// The LVS's answer to a delete of a note it does not know (seen live,
/// #262): HTTP 200, `text/html`, the text `geen toegang` alone ([text]).
ResponseBody _noAccess([String text = 'geen toegang']) =>
    _answer(text, contentType: 'text/html; charset=UTF-8');

/// A command the fake Smartschool received from the XML dispatcher.
typedef _Command = ({
  String subsystem,
  String action,
  Map<String, String> params,
});

/// A Smartschool whose LVS answers the read of a category's notes
/// (getUserCatItems) with [notes] and a delete (delItem) with [delete].
/// Any other request fails the test.
class _Lvs implements HttpClientAdapter {
  _Lvs({required this.notes, required this.delete});

  String notes;
  ResponseBody Function() delete;

  /// The deletes that reached it, as dispatcher commands, in their order.
  final deletes = <_Command>[];

  /// The `command` form field of each delete, as it was sent.
  final deleteCommands = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    final data = options.data;
    final form = data is Map ? data.cast<String, String>() : <String, String>{};
    final query = uri.queryParameters;
    if (options.method != 'POST' ||
        uri.path != '/' ||
        query.length != 2 ||
        query['module'] != 'LVS' ||
        query['file'] != 'dispatcher') {
      fail('Not a request of #262: ${options.method} $uri');
    }
    final command = XmlDocument.parse(form['command']!);
    final received = (
      subsystem: command.findAllElements('subsystem').single.innerText,
      action: command.findAllElements('action').single.innerText,
      params: {
        for (final param in command.findAllElements('param'))
          param.getAttribute('name')!: param.innerText,
      },
    );
    switch ((received.subsystem, received.action)) {
      case ('lvs_cats', 'getUserCatItems'):
        return _answer(notes);
      case ('lvs_items', 'delItem'):
        deletes.add(received);
        deleteCommands.add(form['command']!);
        return delete();
    }
    fail('Not a command of #262: ${received.subsystem}/${received.action}');
  }

  @override
  void close({bool force = false}) {}
}

/// A fake LVS that answers a delete with [delete] (notewrites/deleted.xml
/// when not given), and the note as getNotes reads it from [notes]
/// (notes/category_edit.xml when not given). The read of the note is not
/// among the deletes the server keeps.
Future<(_Lvs, LvsService, LvsNote)> _serve({
  String? notes,
  ResponseBody Function()? delete,
}) async {
  final server = _Lvs(
    notes: notes ?? _notes,
    delete: delete ?? () => _answer(_deleted),
  );
  final client = await SmartschoolClient.create(
    _Credentials(),
    cacheDir: tempCacheDir(),
  );
  addTearDown(client.dispose);
  client.dio.httpClientAdapter = server;
  final lvs = LvsService(client);
  final read = await lvs.getNotes(
    pupilId: _pupil,
    classId: _class,
    categoryId: _category,
    schoolYear: LvsSchoolYear.starting(2030),
  );
  return (server, lvs, read.single);
}

/// [_notes] with the note's rights [rights] (its `rights` text, as sent).
String _withRights(String rights) => _notes.replaceFirst(
  RegExp(r'<rights>.*?</rights>'),
  '<rights><![CDATA[$rights]]></rights>',
);

/// [_deleted] with its `<handler>`'s [element] holding [value].
String _deletedWith(String element, String value) => _deleted.replaceFirst(
  RegExp('<$element>[^<]*</$element>'),
  '<$element>$value</$element>',
);

/// The IDs and texts of the fixtures: an error message and a model's
/// `toString()` hold none of them.
const _answerValues = ['9000', '9001', '9003', '9004', 'Test', 'Peeters'];

/// A text that quotes nothing of the answers.
Matcher get _quotesNothing =>
    allOf([for (final value in _answerValues) isNot(contains(value))]);

/// A [SmartschoolLvsError] of exactly [type] whose message and `toString()`
/// quote nothing of the answers, and whose message holds [text] when given.
TypeMatcher<T> _lvsError<T extends SmartschoolLvsError>([String? text]) =>
    isA<T>()
        .having((e) => e.message, 'message', _quotesNothing)
        .having((e) => e.message, 'message', contains(text ?? ''))
        .having((e) => '$e', 'toString()', _quotesNothing);

void main() {
  forbidRealNetwork();

  group('deleteNote: the write', () {
    test('one delItem for the note: its ID, itemType 1, its category, in '
        "the web client's order, by the allowlist of writes", () async {
      final (server, lvs, note) = await _serve();
      expect(note.canDelete, isTrue);

      await lvs.deleteNote(note: note);

      expect(server.deletes.length, 1);
      final delete = server.deletes.single;
      expect(delete.subsystem, 'lvs_items');
      expect(delete.action, 'delItem');
      expect(delete.params, {
        'itemID': '$_noteId',
        'itemType': '1',
        'catID': '$_category',
      });
      expect(delete.params.keys, ['itemID', 'itemType', 'catID']);
      expect(
        LvsWire.writeOf(
          'POST',
          '/',
          query: LvsWire.dispatcherQuery,
          form: {'command': server.deleteCommands.single},
        ),
        same(LvsWire.deleteNote),
      );
    });

    test('a note read by getAllNotes is deleted by its own category', () async {
      final note = LvsNote(
        id: 900322,
        categoryId: 900412,
        categoryName: '',
        title: '',
        date: DateTime.utc(2030, 10, 1),
        author: '',
        isConfidential: false,
        isNew: false,
        viewed: true,
        schoolYear: '2030-2031',
        fields: const [],
        rights: const {'del': 1},
      );
      final (server, lvs, _) = await _serve(
        delete: () => _answer(_deletedWith('itemID', '900322')),
      );

      await lvs.deleteNote(note: note);

      expect(server.deletes.single.params, {
        'itemID': '900322',
        'itemType': '1',
        'catID': '900412',
      });
    });

    test('a delete that Smartschool refuses the session for is not sent '
        'again: no login, no second delete', () async {
      final (server, lvs, note) = await _serve(
        delete: () => _answer('', status: 401),
      );

      await expectLater(
        lvs.deleteNote(note: note),
        throwsA(isA<SmartschoolSessionExpiredError>()),
      );

      expect(server.deletes.length, 1);
    });
  });

  group('deleteNote: the checks, before anything is sent', () {
    test("the note's rights do not let the account delete it: a "
        'SmartschoolLvsNoWriteRightError, without a class', () async {
      for (final rights in [
        '{"edit":1,"del":0}',
        '{"edit":1,"del":-1}',
        '{"edit":1}',
        '{"del":"yes"}',
        'not json',
      ]) {
        final (server, lvs, note) = await _serve(notes: _withRights(rights));
        expect(note.canDelete, isFalse, reason: rights);

        await expectLater(
          lvs.deleteNote(note: note),
          throwsA(
            _lvsError<SmartschoolLvsNoWriteRightError>('del right')
                .having((e) => e.categoryId, 'categoryId', _category)
                .having((e) => e.classId, 'classId', isNull)
                .having((e) => e.statusCode, 'statusCode', isNull),
          ),
          reason: rights,
        );
        expect(server.deletes, isEmpty, reason: rights);
      }
    });

    test('an ID that is not positive: an ArgumentError', () async {
      final (server, lvs, read) = await _serve();
      LvsNote note({int id = _noteId, int categoryId = _category}) => LvsNote(
        id: id,
        categoryId: categoryId,
        categoryName: read.categoryName,
        title: read.title,
        date: read.date,
        author: read.author,
        isConfidential: read.isConfidential,
        isNew: read.isNew,
        viewed: read.viewed,
        schoolYear: read.schoolYear,
        fields: read.fields,
        rights: read.rights,
      );

      for (final wrong in [note(id: 0), note(categoryId: -1)]) {
        await expectLater(
          lvs.deleteNote(note: wrong),
          throwsA(isA<ArgumentError>()),
        );
      }
      expect(server.deletes, isEmpty);
    });
  });

  group('deleteNote: the answer', () {
    test('updateDelItems with check 1 for the note: done', () async {
      final (server, lvs, note) = await _serve();

      await expectLater(lvs.deleteNote(note: note), completes);
      expect(server.deletes.length, 1);
    });

    test('the text "geen toegang" (a note the LVS does not know, or a '
        'refusal): a SmartschoolLvsAccessDeniedError', () async {
      for (final text in ['geen toegang', ' Geen toegang\n']) {
        final (server, lvs, note) = await _serve(delete: () => _noAccess(text));

        await expectLater(
          lvs.deleteNote(note: note),
          throwsA(
            _lvsError<SmartschoolLvsAccessDeniedError>(
              'no access',
            ).having((e) => e.statusCode, 'statusCode', 200),
          ),
          reason: text,
        );
        expect(server.deletes.length, 1, reason: text);
      }
    });

    test('a 403 or a redirect to the start page: the LVS refused the '
        'delete', () async {
      for (final answer in [
        () => _answer('', status: 403),
        () => _answer(
          '',
          status: 302,
          headers: {
            'location': ['/?module=Homepage'],
          },
        ),
      ]) {
        final (_, lvs, note) = await _serve(delete: answer);

        await expectLater(
          lvs.deleteNote(note: note),
          throwsA(_lvsError<SmartschoolLvsAccessDeniedError>()),
        );
      }
    });

    test('a check that is not 1, another itemID or another itemType: a '
        'SmartschoolLvsError that says the note may be deleted', () async {
      for (final (element, value, why) in [
        ('check', '0', 'its check is not 1'),
        ('check', '', 'its check is not 1'),
        ('itemID', '900322', 'another itemID'),
        ('itemType', '2', 'itemType is not 1'),
      ]) {
        final (_, lvs, note) = await _serve(
          delete: () => _answer(_deletedWith(element, value)),
        );

        await expectLater(
          lvs.deleteNote(note: note),
          throwsA(
            allOf(
              _lvsError<SmartschoolLvsError>(why),
              isNot(isA<SmartschoolLvsAccessDeniedError>()),
              _lvsError<SmartschoolLvsError>('Read the category to check'),
            ),
          ),
          reason: '$element $value',
        );
      }
    });

    test('an answer in another shape: a SmartschoolLvsError', () async {
      final handler = RegExp(r'<handler>.*</handler>', dotAll: true);
      final action = RegExp(r'<action>.*</action>', dotAll: true);
      for (final (what, body) in [
        ('no check', _deleted.replaceFirst('<check>1</check>', '')),
        (
          'no itemID',
          _deleted.replaceFirst(RegExp(r'<itemID>\d+</itemID>'), ''),
        ),
        ('an itemID that is no ID', _deletedWith('itemID', 'all')),
        ('not XML', _deleted.replaceFirst('</server>', '')),
        (
          'not a handler',
          _deleted.replaceFirst(handler, '<other><check>1</check></other>'),
        ),
        (
          'another action',
          _deleted.replaceFirst(
            '<command>updateDelItems</command>',
            '<command>showStartPage</command>',
          ),
        ),
        ('the status not ok', _deleted.replaceFirst('>ok<', '>error<')),
        (
          'two deletes',
          _deleted.replaceFirst(
            '</actions>',
            '${action.firstMatch(_deleted)!.group(0)}</actions>',
          ),
        ),
        ('an HTML page', '<html><body><p>Test</p></body></html>'),
        ('empty', ''),
      ]) {
        final (_, lvs, note) = await _serve(
          delete: () => _answer(
            body,
            contentType: body.startsWith('<html')
                ? 'text/html; charset=UTF-8'
                : 'application/xml; charset=UTF-8',
          ),
        );

        await expectLater(
          lvs.deleteNote(note: note),
          throwsA(
            allOf(
              _lvsError<SmartschoolLvsError>(),
              isNot(isA<SmartschoolLvsAccessDeniedError>()),
            ),
          ),
          reason: what,
        );
      }
    });
  });

  test('the error of a refused right prints no value', () {
    const error = SmartschoolLvsNoWriteRightError(
      "The note's rights do not let the account delete it.",
      categoryId: _category,
      classId: null,
    );

    expect('$error', isNot(contains('$_category')));
  });
}
