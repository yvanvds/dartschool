// The template of a note category and the write rights of the categories,
// in the answers of the LVS (#259). Internal: not exported by the library.
//
// The shapes (seen live, 2026-12-04; placeholders only, doc/lvs-privacy.md):
//
// lvs_cats/getCatParams with catID, the XML dispatcher's action
// renderCatParamsObject (subsystem lvs_cat), its data:
//   <params>
//     <param>
//       <paramID>{int}</paramID> <name>{label}</name> <type>{1..8}</type>
//       <default>{text}</default> <randomDir>{25 characters}</randomDir>
//       <tooltip>{text, or empty}</tooltip> <mandatory>{0|1}</mandatory>
//       <options>                                    (types 3, 4, 5 only)
//         <option><optionID>{int}</optionID><value>{label}</value></option>
//       </options>
//     </param> ...
//   </params>
// or <params /> for a category without fields (a top category with
// sub-categories, seen live). The children of a param are read by their
// names.
//
// jqDispatcher_settings/getCategories, with no fields, JSON sent as
// text/html, keyed by parent ("0" is the top):
//   {"categories": {"<parent id>": [
//     {"catID": "<int as text>", "parentID": "<int as text>", "name": "<text>",
//      "catOrder": "<int as text>", "isTitle": "0|1", "hidden": "0|1",
//      "deleted": "0|1", "catType": "0", "catRole": "normal", ...,
//      "write": 0|1, "tituWrite": 0|1,
//      "writeClasses": [<class id: int>, ...]},  (only when write is 1)
//     ...]}}
// Every category of the school, deleted ones included.
import 'package:xml/xml.dart';

import '../exceptions.dart';
import '../models/lvs_models.dart';
import '../models/lvs_template_models.dart';
import 'lvs_wire.dart';

/// Reads the answers of [LvsWire.noteTemplate] and [LvsWire.categoryRights].
abstract final class LvsTemplateAnswers {
  /// The template of category [categoryId] in [content], the data of the
  /// action `renderCatParamsObject`: a `<params>` of `<param>`s, or an empty
  /// one.
  ///
  /// Throws a [SmartschoolLvsError] for an unknown shape; its message names
  /// the part, never a value.
  static LvsNoteTemplate template(
    XmlElement content, {
    required int categoryId,
  }) {
    const read = LvsWire.noteTemplate;
    if (content.name.local != 'params') {
      throw LvsWire.unknownShape(read, 'the data is not <params>');
    }
    final fields = <LvsTemplateField>[];
    for (final (i, param) in content.childElements.indexed) {
      if (param.name.local != 'param') {
        throw LvsWire.unknownShape(read, 'params[$i] is not a <param>');
      }
      fields.add(_field(param, 'params[$i]'));
    }
    return LvsNoteTemplate(categoryId: categoryId, fields: fields);
  }

  static LvsTemplateField _field(XmlElement param, String where) {
    const read = LvsWire.noteTemplate;
    final paramId = LvsWire.tryId(_text(param, 'paramID'));
    if (paramId == null || paramId <= 0) {
      throw LvsWire.unknownShape(read, '$where: no paramID');
    }
    final typeCode = LvsWire.tryId(_text(param, 'type'));
    if (typeCode == null || typeCode < 0) {
      throw LvsWire.unknownShape(read, '$where: no type');
    }
    final mandatory = _text(param, 'mandatory')?.trim() ?? '';
    final isMandatory = mandatory.isEmpty ? false : LvsWire.tryFlag(mandatory);
    if (isMandatory == null) {
      throw LvsWire.unknownShape(read, '$where: mandatory is not a flag');
    }
    return LvsTemplateField(
      paramId: paramId,
      label: _text(param, 'name')?.trim() ?? '',
      typeCode: typeCode,
      type: LvsNoteFieldType.of(typeCode),
      options: _options(param.getElement('options'), where),
      isMandatory: isMandatory,
      tooltip: _text(param, 'tooltip')?.trim() ?? '',
      defaultValue: _text(param, 'default') ?? '',
      uploadDirectory: _text(param, 'randomDir')?.trim() ?? '',
    );
  }

  /// The options of `<options>` (none when [options] is `null`): each
  /// `<option>` with an `<optionID>` and a `<value>`.
  static List<LvsFieldOption> _options(XmlElement? options, String where) {
    const read = LvsWire.noteTemplate;
    if (options == null) return const [];
    final result = <LvsFieldOption>[];
    for (final (i, option) in options.childElements.indexed) {
      if (option.name.local != 'option') {
        throw LvsWire.unknownShape(
          read,
          '$where: options[$i] is not an option',
        );
      }
      final id = LvsWire.tryId(_text(option, 'optionID'));
      if (id == null || id <= 0) {
        throw LvsWire.unknownShape(read, '$where: options[$i]: no optionID');
      }
      result.add(
        LvsFieldOption(id: id, label: _text(option, 'value')?.trim() ?? ''),
      );
    }
    return result;
  }

  /// The text of the child [name] of [element], or `null` when it has none.
  static String? _text(XmlElement element, String name) =>
      element.getElement(name)?.innerText;

  /// The categories of [json], the answer of `getCategories`, in its order.
  ///
  /// Throws a [SmartschoolLvsError] for an unknown shape; its message names
  /// the part, never a value.
  static LvsCategoryRights rights(Object? json) {
    const read = LvsWire.categoryRights;
    if (json is! Map) throw LvsWire.unknownShape(read, 'not an object');
    final byParent = json['categories'];
    // PHP sends an empty map as a list.
    if (byParent is List && byParent.isEmpty) return LvsCategoryRights([]);
    if (byParent is! Map) {
      throw LvsWire.unknownShape(read, 'no map of categories');
    }
    final categories = <LvsCategoryRight>[];
    for (final (p, MapEntry(:key, :value)) in byParent.entries.indexed) {
      final parentId = LvsWire.tryId(key);
      if (parentId == null || parentId < 0) {
        throw LvsWire.unknownShape(read, 'categories key [$p] is not an ID');
      }
      if (value is! List) {
        throw LvsWire.unknownShape(read, 'categories[$p] is not a list');
      }
      for (final (i, node) in value.indexed) {
        categories.add(_right(node, parentId, 'categories[$p][$i]'));
      }
    }
    return LvsCategoryRights(categories);
  }

  static LvsCategoryRight _right(Object? node, int parentKey, String where) {
    const read = LvsWire.categoryRights;
    if (node is! Map) throw LvsWire.unknownShape(read, '$where: no object');
    final id = LvsWire.tryId(node['catID']);
    if (id == null || id <= 0) {
      throw LvsWire.unknownShape(read, '$where: no catID');
    }
    final parent = node['parentID'];
    final parentId = parent == null ? parentKey : LvsWire.tryId(parent);
    if (parentId == null || parentId < 0) {
      throw LvsWire.unknownShape(read, '$where: parentID is not an ID');
    }
    final name = node['name'];
    if (name != null && name is! String) {
      throw LvsWire.unknownShape(read, '$where: name is not a text');
    }
    bool flag(String key) {
      final value = node[key];
      if (value == null) return false;
      return LvsWire.tryFlag(value) ??
          (throw LvsWire.unknownShape(read, '$where: $key is not a flag'));
    }

    return LvsCategoryRight(
      id: id,
      parentId: parentId,
      name: (name as String?)?.trim() ?? '',
      isTitle: flag('isTitle'),
      isHidden: flag('hidden'),
      isDeleted: flag('deleted'),
      canWrite: flag('write'),
      writeClassIds: _classIds(node['writeClasses'], where),
      titularsMayWrite: flag('tituWrite'),
    );
  }

  /// The class IDs of `writeClasses`: a list of IDs (or a map of them, as PHP
  /// sends a list with gaps in its keys); none when it is missing.
  static List<int> _classIds(Object? classes, String where) {
    const read = LvsWire.categoryRights;
    final List<Object?> values;
    if (classes == null) return const [];
    if (classes is List) {
      values = classes;
    } else if (classes is Map) {
      values = classes.values.toList();
    } else {
      throw LvsWire.unknownShape(read, '$where: writeClasses is not a list');
    }
    return [
      for (final (i, value) in values.indexed)
        switch (LvsWire.tryId(value)) {
          final id? when id > 0 => id,
          _ => throw LvsWire.unknownShape(
            read,
            '$where: writeClasses[$i] is not an ID',
          ),
        },
    ];
  }
}
