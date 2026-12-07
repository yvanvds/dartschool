// Tests for issue #259: what an app needs before it writes a note in the
// LVS, read as the logged-in teacher through LvsService: the template of a
// note category (getNoteTemplate: the dispatcher's lvs_cats/getCatParams,
// answered with renderCatParamsObject) and the account's write rights per
// category and class (getCategoryRights: jqDispatcher_settings,
// getCategories), the allowlist of both reads, and errors that carry no
// label.
//
// The answers are the hand-written fixtures of test/fixtures/lvs/templates/
// and test/fixtures/lvs/categories/ (doc/lvs-privacy.md: never trimmed from
// a live answer), in the shapes the research of #259 wrote down (seen live,
// 2026-12-04). Smaller variants (an unknown shape, a refusal) are made from
// them below.
//
// The fake Smartschool fails the test on any request that is not one of
// these two reads.
import 'dart:convert';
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

/// The answer of the dispatcher of [body], XML.
ResponseBody Function() _xml(String body) =>
    () => _answer(body);

/// The answer of `getCategories` of [body]: JSON sent as `text/html`, as
/// the LVS sends it (seen live).
ResponseBody Function() _json(String body) =>
    () => _answer(body, contentType: 'text/html; charset=UTF-8');

/// The answer of `getCategories` of [json], encoded.
ResponseBody Function() _jsonOf(Object? json) => _json(jsonEncode(json));

/// A POST that the LVS sent on to Smartschool's start page: the redirect
/// itself (the client does not follow one after a POST).
ResponseBody _redirectToStartPage() => _answer(
  '',
  status: 302,
  contentType: 'text/html',
  headers: {
    'location': ['/?module=Homepage'],
  },
);

/// The template of every type (templates/template.xml).
final _template = _fixture('templates/template.xml');

/// The categories with their write rights (categories/categories.json).
final _categories = _fixture('categories/categories.json');

/// A command the fake Smartschool received from the XML dispatcher.
typedef _Command = ({
  String subsystem,
  String action,
  Map<String, String> params,
});

/// A Smartschool whose LVS answers the two reads of #259 with [answers],
/// by read: `template` (getCatParams) and `rights` (getCategories). Any
/// other request fails the test.
class _Lvs implements HttpClientAdapter {
  _Lvs(this.answers);

  final Map<String, ResponseBody Function()> answers;

  /// Every request that reached it, as `METHOD path?query`.
  final requests = <String>[];

  /// The form of each of them, in order.
  final forms = <Map<String, String>>[];

  /// The `X-Requested-With` header of each of them, in order.
  final requestedWith = <String?>[];

  /// The dispatcher commands among them.
  final commands = <_Command>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add(
      '${options.method} ${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}',
    );
    final data = options.data;
    final form = data is Map ? data.cast<String, String>() : <String, String>{};
    forms.add(form);
    requestedWith.add(options.headers['X-Requested-With'] as String?);
    final query = uri.queryParameters;
    final isPost = options.method == 'POST' && uri.path == '/';
    final String? read;
    if (isPost &&
        query.length == 2 &&
        query['module'] == 'LVS' &&
        query['file'] == 'dispatcher') {
      final command = XmlDocument.parse(form['command']!);
      final received = (
        subsystem: command.findAllElements('subsystem').single.innerText,
        action: command.findAllElements('action').single.innerText,
        params: {
          for (final param in command.findAllElements('param'))
            param.getAttribute('name')!: param.innerText,
        },
      );
      commands.add(received);
      read =
          (received.subsystem, received.action) == ('lvs_cats', 'getCatParams')
          ? 'template'
          : null;
    } else if (isPost &&
        query.length == 3 &&
        query['module'] == 'LVS' &&
        query['file'] == 'jqDispatcher_settings' &&
        query['function'] == 'getCategories') {
      read = 'rights';
    } else {
      read = null;
    }
    if (read == null) {
      fail('Not a read of #259: ${options.method} $uri');
    }
    final answer = answers[read];
    if (answer == null) fail('The test gave no answer to the $read read');
    return answer();
  }

  @override
  void close({bool force = false}) {}
}

Future<(_Lvs, LvsService)> _serve(
  Map<String, ResponseBody Function()> answers,
) async {
  final server = _Lvs(answers);
  final client = await SmartschoolClient.create(
    _Credentials(),
    cacheDir: tempCacheDir(),
  );
  addTearDown(client.dispose);
  client.dio.httpClientAdapter = server;
  return (server, LvsService(client));
}

/// The fake labels, texts and IDs of the fixtures: an error message and a
/// model's `toString()` hold none of them.
const _answerValues = [
  'Test',
  'test',
  '9004',
  '9006',
  '9001',
  'zzzz',
  'current',
  '2030',
];

/// A text that quotes nothing of the answers.
Matcher get _quotesNothing =>
    allOf([for (final value in _answerValues) isNot(contains(value))]);

/// A plain [SmartschoolLvsError]: an answer the service cannot use, no
/// refusal.
Matcher _unreadable({int? statusCode}) => allOf(
  isNot(isA<SmartschoolLvsAccessDeniedError>()),
  isNot(isA<SmartschoolLvsRequestNotAllowedError>()),
  isNot(isA<SmartschoolAuthenticationError>()),
  isA<SmartschoolLvsError>()
      .having((e) => e.message, 'message', _quotesNothing)
      .having((e) => '$e', 'toString()', _quotesNothing)
      .having((e) => e.statusCode, 'statusCode', statusCode ?? anything),
);

/// A [SmartschoolLvsAccessDeniedError] for [what].
Matcher _refused(String what) => isA<SmartschoolLvsAccessDeniedError>()
    .having((e) => e.message, 'message', contains('refused $what'))
    .having((e) => e.message, 'message', _quotesNothing);

void main() {
  forbidRealNetwork();

  group('getNoteTemplate', () {
    test("one request: the dispatcher's lvs_cats/getCatParams with catID "
        'alone, as the web client opens the form of a new note', () async {
      final (server, lvs) = await _serve({'template': _xml(_template)});

      await lvs.getNoteTemplate(categoryId: 900401);

      expect(server.requests, ['POST /?module=LVS&file=dispatcher']);
      expect(server.forms.single.keys, ['command']);
      expect(server.requestedWith.single, 'XMLHttpRequest');
      final command = server.commands.single;
      expect(command.subsystem, 'lvs_cats');
      expect(command.action, 'getCatParams');
      expect(command.params, {'catID': '900401'});
    });

    test(
      "the fields in the LVS's order, of every type, with their labels, "
      'options, tooltips, mandatory flags, defaults and directories',
      () async {
        final (_, lvs) = await _serve({'template': _xml(_template)});

        final template = await lvs.getNoteTemplate(categoryId: 900401);

        expect(template.categoryId, 900401);
        final fields = template.fields;
        expect(fields.map((f) => f.paramId), [
          for (var id = 900601; id <= 900609; id++) id,
        ]);
        expect(fields.map((f) => f.type), [
          LvsNoteFieldType.heading,
          LvsNoteFieldType.text,
          LvsNoteFieldType.richText,
          LvsNoteFieldType.radio,
          LvsNoteFieldType.checkbox,
          LvsNoteFieldType.select,
          LvsNoteFieldType.attachment,
          LvsNoteFieldType.date,
          LvsNoteFieldType.unknown,
        ]);
        expect(fields.map((f) => f.typeCode), [8, 1, 2, 3, 4, 5, 6, 7, 9]);
        expect(fields.map((f) => f.label).toSet(), {'Testveld'});
        // The options of the choices, in their order; none for the others.
        expect(fields.map((f) => [for (final o in f.options) o.id]), [
          <int>[],
          <int>[],
          <int>[],
          [900611, 900612],
          [900613, 900614],
          [900615],
          <int>[],
          <int>[],
          <int>[],
        ]);
        expect(fields[3].options.map((o) => o.label), [
          'Testoptie',
          'Testoptie 2',
        ]);
        expect(
          [for (final f in fields) f.isMandatory],
          [false, false, true, false, false, true, false, false, false],
        );
        expect(fields.map((f) => f.tooltip), [
          '',
          'Testuitleg bij het veld.',
          for (var i = 0; i < 7; i++) '',
        ]);
        // The heading's level and the date's "today", as the LVS sends them.
        expect(fields.map((f) => f.defaultValue), [
          '2',
          for (var i = 0; i < 6; i++) '',
          'current',
          '',
        ]);
        expect(fields.map((f) => f.uploadDirectory), [
          for (var id = 900601; id <= 900609; id++) 'zzzzzzzzzzzzzzzzzzz$id',
        ]);
      },
    );

    test('field() finds a field by its param ID', () async {
      final (_, lvs) = await _serve({'template': _xml(_template)});

      final template = await lvs.getNoteTemplate(categoryId: 900401);

      expect(template.field(900606)?.type, LvsNoteFieldType.select);
      expect(template.field(900699), isNull);
    });

    test('a category without fields: an empty template', () async {
      final (_, lvs) = await _serve({
        'template': _xml(_fixture('templates/template_empty.xml')),
      });

      final template = await lvs.getNoteTemplate(categoryId: 900401);

      expect(template.categoryId, 900401);
      expect(template.fields, isEmpty);
    });

    test('an answer of two templates (two commands of one request) is not '
        'the answer to one command: a SmartschoolLvsError', () async {
      final (_, lvs) = await _serve({
        'template': _xml(_fixture('templates/two_templates.xml')),
      });

      await expectLater(
        lvs.getNoteTemplate(categoryId: 900401),
        throwsA(
          allOf(
            _unreadable(statusCode: 200),
            isA<SmartschoolLvsError>().having(
              (e) => e.message,
              'message',
              contains('more than one template'),
            ),
          ),
        ),
      );
    });

    test('of two responses, the template is read from the one with the '
        'template, whichever comes first', () async {
      final two = _fixture('templates/two_templates.xml');
      final secondOnly = two.replaceFirst(
        'renderCatParamsObject',
        'renderOtherThing',
      );
      const action = 'renderCatParamsObject';
      final last = two.lastIndexOf(action);
      final firstOnly =
          '${two.substring(0, last)}renderOtherThing'
          '${two.substring(last + action.length)}';
      final (_, lvs) = await _serve({'template': _xml(secondOnly)});
      final (_, lvsFirst) = await _serve({'template': _xml(firstOnly)});

      final second = await lvs.getNoteTemplate(categoryId: 900401);
      final first = await lvsFirst.getNoteTemplate(categoryId: 900401);

      expect(second.fields, isEmpty);
      expect(first.fields.map((f) => f.paramId), [900602]);
    });

    test('an ID that is not positive is an ArgumentError, before anything '
        'is sent', () async {
      final (server, lvs) = await _serve({});

      for (final id in [0, -1]) {
        expect(
          () => lvs.getNoteTemplate(categoryId: id),
          throwsA(
            isA<ArgumentError>().having((e) => e.name, 'name', 'categoryId'),
          ),
        );
      }
      expect(server.requests, isEmpty);
    });

    test('a refusal is a SmartschoolLvsAccessDeniedError', () async {
      for (final answer in [
        () => _answer('', status: 403),
        _redirectToStartPage,
      ]) {
        final (_, lvs) = await _serve({'template': answer});
        await expectLater(
          lvs.getNoteTemplate(categoryId: 900401),
          throwsA(_refused('the template of a category')),
        );
      }
    });

    test('an answer it cannot read is a SmartschoolLvsError that quotes '
        'nothing of it', () async {
      String param(String inner) => _template.replaceFirst(
        RegExp('<param>.*?</param>', dotAll: true),
        '<param>$inner</param>',
      );
      final answers = <String, (ResponseBody Function(), int)>{
        'another status': (() => _answer(_template, status: 500), 500),
        'an HTML page': (
          _xml('<!DOCTYPE html><html><body>Testpagina</body></html>'),
          200,
        ),
        'malformed XML': (_xml('<server><response>'), 200),
        'a status that is not ok': (
          _xml(
            _template.replaceFirst(
              '<status>ok</status>',
              '<status>error</status><message>Testfout</message>',
            ),
          ),
          200,
        ),
        'no template action': (
          _xml(
            _template.replaceFirst(
              '<command>renderCatParamsObject</command>',
              '<command>renderOtherThing</command>',
            ),
          ),
          200,
        ),
        'data that is not <params>': (
          _xml(
            _fixture(
              'templates/template_empty.xml',
            ).replaceFirst('<params />', '<fields />'),
          ),
          200,
        ),
        'a child that is not a <param>': (
          _xml(
            _fixture(
              'templates/template_empty.xml',
            ).replaceFirst('<params />', '<params><field/></params>'),
          ),
          200,
        ),
        'a param without paramID': (
          _xml(param('<name>Testveld</name><type>1</type>')),
          200,
        ),
        'a param without type': (
          _xml(param('<paramID>900601</paramID><name>Testveld</name>')),
          200,
        ),
        'a mandatory that is not a flag': (
          _xml(
            param(
              '<paramID>900601</paramID><type>1</type>'
              '<mandatory>Test</mandatory>',
            ),
          ),
          200,
        ),
        'an option without optionID': (
          _xml(
            param(
              '<paramID>900601</paramID><type>3</type><options><option>'
              '<value>Testoptie</value></option></options>',
            ),
          ),
          200,
        ),
        'an option that is not an <option>': (
          _xml(
            param(
              '<paramID>900601</paramID><type>3</type><options><choice>'
              '<optionID>900611</optionID></choice></options>',
            ),
          ),
          200,
        ),
      };
      for (final MapEntry(key: what, value: (answer, status))
          in answers.entries) {
        final (_, lvs) = await _serve({'template': answer});
        await expectLater(
          lvs.getNoteTemplate(categoryId: 900401),
          throwsA(_unreadable(statusCode: status)),
          reason: what,
        );
      }
    });

    test('the models print counts and types only', () async {
      final (_, lvs) = await _serve({'template': _xml(_template)});

      final template = await lvs.getNoteTemplate(categoryId: 900401);

      expect('$template', 'LvsNoteTemplate(fields: 9)');
      expect(
        '${template.fields[3]}',
        'LvsTemplateField(type: radio, options: 2, isMandatory: false)',
      );
      expect(
        '${template.fields[3].options.first}',
        'LvsFieldOption(<values hidden>)',
      );
      for (final text in [
        '$template',
        ...template.fields.map((f) => '$f'),
        ...template.fields.expand((f) => f.options).map((o) => '$o'),
      ]) {
        expect(text, _quotesNothing);
      }
    });
  });

  group('getCategoryRights', () {
    /// One category of the answer, with [changes].
    Map<String, Object?> category([Map<String, Object?> changes = const {}]) =>
        {
          'catID': '900411',
          'parentID': '900401',
          'name': 'Testsubcategorie',
          'isTitle': '0',
          'hidden': '0',
          'deleted': '0',
          'write': 1,
          'tituWrite': 0,
          'writeClasses': [900101],
          ...changes,
        };

    test(
      'one POST of jqDispatcher_settings getCategories, with no fields',
      () async {
        final (server, lvs) = await _serve({'rights': _json(_categories)});

        await lvs.getCategoryRights();

        expect(server.requests, [
          'POST /?module=LVS&file=jqDispatcher_settings&function=getCategories',
        ]);
        expect(server.forms.single, isEmpty);
        expect(server.requestedWith.single, 'XMLHttpRequest');
      },
    );

    test("every category, deleted ones included, in the LVS's order (by "
        'parent), with its parent, flags and classes', () async {
      final (_, lvs) = await _serve({'rights': _json(_categories)});

      final rights = await lvs.getCategoryRights();

      final all = rights.categories;
      expect(all.map((c) => c.id), [
        900401,
        900402,
        900403,
        900404,
        900411,
        900412,
        900421,
      ]);
      expect(all.map((c) => c.parentId), [0, 0, 0, 0, 900401, 900401, 900402]);
      expect(all.map((c) => c.name), [
        for (var i = 0; i < 4; i++) 'Testcategorie',
        for (var i = 0; i < 3; i++) 'Testsubcategorie',
      ]);
      expect(all.map((c) => c.isTitle), [
        false,
        true,
        false,
        false,
        false,
        false,
        false,
      ]);
      expect(all.map((c) => c.isDeleted), [
        false,
        false,
        true,
        false,
        false,
        false,
        false,
      ]);
      expect(all.map((c) => c.isHidden), [
        false,
        false,
        false,
        true,
        false,
        false,
        false,
      ]);
      expect(all.map((c) => c.canWrite), [
        false,
        false,
        true,
        true,
        true,
        true,
        false,
      ]);
      expect(all.map((c) => c.titularsMayWrite), [
        false,
        false,
        false,
        true,
        false,
        false,
        false,
      ]);
      expect(all.map((c) => c.writeClassIds), [
        <int>[],
        <int>[],
        [900101],
        [900101],
        [900101, 900102],
        [900102],
        <int>[],
      ]);
      expect(rights.category(900412)?.parentId, 900401);
      expect(rights.category(900499), isNull);
      expect(rights.childrenOf(0).map((c) => c.id), [
        900401,
        900402,
        900403,
        900404,
      ]);
      expect(rights.childrenOf(900401).map((c) => c.id), [900411, 900412]);
      expect(rights.childrenOf(900411), isEmpty);
    });

    test('canWrite: the write right, with the class among its classes, as '
        'the web client decides it; never in a deleted category', () async {
      final (_, lvs) = await _serve({'rights': _json(_categories)});

      final rights = await lvs.getCategoryRights();

      bool can(int categoryId, int classId) =>
          rights.canWrite(categoryId: categoryId, classId: classId);
      // A sub-category with the right, for its classes only.
      expect(can(900411, 900101), isTrue);
      expect(can(900411, 900102), isTrue);
      expect(can(900412, 900101), isFalse);
      expect(can(900412, 900102), isTrue);
      // The top category above them: no right (seen live), nor the folder.
      expect(can(900401, 900101), isFalse);
      expect(can(900402, 900101), isFalse);
      // A deleted category with the right: none.
      expect(can(900403, 900101), isFalse);
      // A hidden category with the right: as the web client, by the right.
      expect(can(900404, 900101), isTrue);
      // A category the LVS does not list.
      expect(can(900499, 900101), isFalse);
      expect(rights.writableIn(900101).map((c) => c.id), [900404, 900411]);
      expect(rights.writableIn(900102).map((c) => c.id), [900411, 900412]);
      expect(rights.writableIn(900103), isEmpty);
    });

    test('IDs and flags as numbers or texts, writeClasses as a map (PHP), '
        'no parentID (the key is the parent), no categories', () async {
      final (_, lvs) = await _serve({
        'rights': _jsonOf({
          'categories': {
            '900401': [
              category({
                'catID': 900411,
                'parentID': null,
                'isTitle': 0,
                'write': '1',
                'tituWrite': true,
                'writeClasses': {'0': '900101', '2': 900102},
              }),
            ],
          },
        }),
      });
      final (_, none) = await _serve({
        'rights': _jsonOf({'categories': <Object?>[]}),
      });

      final rights = await lvs.getCategoryRights();
      final empty = await none.getCategoryRights();

      final only = rights.categories.single;
      expect(only.id, 900411);
      expect(only.parentId, 900401);
      expect(only.canWrite, isTrue);
      expect(only.titularsMayWrite, isTrue);
      expect(only.writeClassIds, [900101, 900102]);
      expect(empty.categories, isEmpty);
      expect(empty.writableIn(900101), isEmpty);
    });

    test('a refusal is a SmartschoolLvsAccessDeniedError', () async {
      for (final answer in [
        () => _answer('', status: 403),
        _redirectToStartPage,
      ]) {
        final (_, lvs) = await _serve({'rights': answer});
        await expectLater(
          lvs.getCategoryRights(),
          throwsA(_refused('the write rights of the categories')),
        );
      }
    });

    test('an answer it cannot read is a SmartschoolLvsError that quotes '
        'nothing of it', () async {
      Map<String, Object?> one(Map<String, Object?> changes) => {
        'categories': {
          '900401': [category(changes)],
        },
      };
      final answers = <String, (ResponseBody Function(), int)>{
        'another status': (() => _answer(_categories, status: 500), 500),
        'an HTML page': (
          _json('<!DOCTYPE html><html><body>Testpagina</body></html>'),
          200,
        ),
        'not JSON': (_json('Testantwoord'), 200),
        'not an object': (_jsonOf(['Testcategorie']), 200),
        'no categories': (_jsonOf({'other': 'Test'}), 200),
        'categories that are not a map': (
          _jsonOf({'categories': 'Testcategorie'}),
          200,
        ),
        'a key that is not an ID': (
          _jsonOf({
            'categories': {
              'Testcategorie': [category()],
            },
          }),
          200,
        ),
        'a parent that is not a list': (
          _jsonOf({
            'categories': {'900401': category()},
          }),
          200,
        ),
        'a category that is not an object': (
          _jsonOf({
            'categories': {
              '900401': ['Testcategorie'],
            },
          }),
          200,
        ),
        'no catID': (_jsonOf(one({'catID': null})), 200),
        'a parentID that is not an ID': (
          _jsonOf(one({'parentID': 'Test'})),
          200,
        ),
        'a name that is not a text': (_jsonOf(one({'name': 900401})), 200),
        'a write that is not a flag': (_jsonOf(one({'write': 'Test'})), 200),
        'writeClasses that are not a list': (
          _jsonOf(one({'writeClasses': 'Test'})),
          200,
        ),
        'a class that is not an ID': (
          _jsonOf(
            one({
              'writeClasses': ['Test'],
            }),
          ),
          200,
        ),
      };
      for (final MapEntry(key: what, value: (answer, status))
          in answers.entries) {
        final (_, lvs) = await _serve({'rights': answer});
        await expectLater(
          lvs.getCategoryRights(),
          throwsA(_unreadable(statusCode: status)),
          reason: what,
        );
      }
    });

    test('the models print flags and counts only', () async {
      final (_, lvs) = await _serve({'rights': _json(_categories)});

      final rights = await lvs.getCategoryRights();

      expect('$rights', 'LvsCategoryRights(categories: 7)');
      expect(
        '${rights.category(900411)}',
        'LvsCategoryRight(isTitle: false, canWrite: true, writeClasses: 2)',
      );
      for (final text in ['$rights', ...rights.categories.map((c) => '$c')]) {
        expect(text, _quotesNothing);
      }
    });
  });

  group('the allowlist (#259)', () {
    test('holds both reads, and neither is a write', () {
      expect(LvsWire.reads, contains(LvsWire.noteTemplate));
      expect(LvsWire.reads, contains(LvsWire.categoryRights));
      final template = {
        'command': LvsWire.noteTemplate.command!.build({'catID': '900401'}),
      };
      expect(
        LvsWire.readOf(
          'POST',
          '/',
          query: LvsWire.dispatcherQuery,
          form: template,
        ),
        same(LvsWire.noteTemplate),
      );
      expect(
        LvsWire.readOf('POST', '/', query: LvsWire.categoryRights.fixedQuery),
        same(LvsWire.categoryRights),
      );
      expect(
        LvsWire.writeOf(
          'POST',
          '/',
          query: LvsWire.dispatcherQuery,
          form: template,
        ),
        isNull,
      );
    });

    test('refuses them with a field or a param more, in another subsystem, '
        'and the other functions of jqDispatcher_settings, before anything '
        'is sent', () async {
      final (server, _) = await _serve({});
      final client = await SmartschoolClient.create(
        _Credentials(),
        cacheDir: tempCacheDir(),
      );
      addTearDown(client.dispose);
      client.dio.httpClientAdapter = server;
      final wire = LvsWire(client);
      String command(String subsystem, Map<String, String> params) =>
          LvsCommand(
            subsystem: subsystem,
            action: 'getCatParams',
            params: params.keys.toSet(),
          ).build(params);

      final refused = [
        (
          LvsWire.dispatcherQuery,
          {
            'command': command('lvs_cats', {
              'catID': '900401',
              'userID': '900001',
            }),
          },
        ),
        (
          LvsWire.dispatcherQuery,
          {
            'command': command('lvs_pupils', {'catID': '900401'}),
          },
        ),
        (
          LvsWire.dispatcherQuery,
          {
            'command': command('lvs_cats', {'catID': '900401'}),
            'save': '1',
          },
        ),
        (LvsWire.categoryRights.fixedQuery, {'catID': '900401'}),
        (
          {...LvsWire.categoryRights.fixedQuery, 'function': 'saveCategories'},
          <String, String>{},
        ),
      ];
      for (final (query, form) in refused) {
        await expectLater(
          wire.send('POST', '/', query: query, form: form),
          throwsA(isA<SmartschoolLvsRequestNotAllowedError>()),
        );
      }
      expect(server.requests, isEmpty);
    });
  });
}
