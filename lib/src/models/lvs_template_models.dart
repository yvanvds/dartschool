/// Models of what an app needs before it writes a note in the LVS (#259):
/// the template of a note category, the fields a note of it holds
/// ([LvsNoteTemplate], `LvsService.getNoteTemplate`), and the categories in
/// which the account may write, per class ([LvsCategoryRights],
/// `LvsService.getCategoryRights`).
///
/// Both are the school's configuration, not a pupil's data. But their
/// labels (a category's name, a field's label, an option's text, a tooltip)
/// are the school's own: these models print counts only (`toString()`), as
/// the other LVS models do (`doc/lvs-privacy.md`, rule 6).
library;

import 'lvs_models.dart';

/// The template of a note category (#259): the fields a note of the category
/// holds, in the LVS's order. Empty for a category without fields, such as a
/// top category whose notes go in its sub-categories (seen live).
class LvsNoteTemplate {
  /// The category's ID, as asked for.
  final int categoryId;

  /// The fields, in the LVS's order; empty when the category has none.
  final List<LvsTemplateField> fields;

  const LvsNoteTemplate({required this.categoryId, required this.fields});

  /// The field of [paramId], or `null` when the template has none.
  LvsTemplateField? field(int paramId) {
    for (final field in fields) {
      if (field.paramId == paramId) return field;
    }
    return null;
  }

  /// Shows the count of fields only: the labels are the school's own.
  @override
  String toString() => 'LvsNoteTemplate(fields: ${fields.length})';
}

/// A field of a category's template (#259): what a note of the category
/// holds there ([LvsNoteField] is the value of one in a note).
///
/// The [paramId]s are the school's fields, shared between its categories:
/// the same ID can be in several templates (seen live). A note's fields
/// carry them ([LvsNoteField.paramId]).
class LvsTemplateField {
  /// The ID of the school's field (`paramID`).
  final int paramId;

  /// The field's label (`name`); for a heading, its text.
  final String label;

  /// The LVS's type number (`type`), also for a type the library does not
  /// know.
  final int typeCode;

  /// The type ([LvsNoteFieldType.unknown] for one the library does not
  /// know). A [LvsNoteFieldType.heading] takes no value.
  final LvsNoteFieldType type;

  /// The options of a choice ([LvsNoteFieldType.radio],
  /// [LvsNoteFieldType.checkbox], [LvsNoteFieldType.select]), in the LVS's
  /// order; empty for the other types.
  final List<LvsFieldOption> options;

  /// Whether the web client asks for a value before it saves a note
  /// (`mandatory`). The LVS itself saves a note without it (#258).
  final bool isMandatory;

  /// The help the web client shows with the field (`tooltip`); empty when
  /// it has none.
  final String tooltip;

  /// The field's `default`, as the LVS sends it; empty when it has none. The
  /// web client fills a new note with it (seen in its `createFieldDiv`): for
  /// a radio, a checkbox or a select, the **index** of the option that starts
  /// chosen (not its ID); for a date, `current` for today; for a heading, its
  /// level.
  final String defaultValue;

  /// The `randomDir` of the field: every field has one. For an attachment,
  /// the upload directory of the web client's form (#263).
  final String uploadDirectory;

  const LvsTemplateField({
    required this.paramId,
    required this.label,
    required this.typeCode,
    required this.type,
    this.options = const [],
    required this.isMandatory,
    required this.tooltip,
    required this.defaultValue,
    required this.uploadDirectory,
  });

  /// Shows the type and counts only: the labels are the school's own.
  @override
  String toString() =>
      'LvsTemplateField(type: ${type.name}, options: ${options.length}, '
      'isMandatory: $isMandatory)';
}

/// An option of a choice of a category's template (#259): a radio button,
/// a check box or an entry of a drop-down list.
class LvsFieldOption {
  /// The option's ID (`optionID`): what a note's value of the field holds
  /// ([LvsNoteField.optionIds]).
  final int id;

  /// The option's text (`value`).
  final String label;

  const LvsFieldOption({required this.id, required this.label});

  /// Shows no value: the text is the school's own.
  @override
  String toString() => 'LvsFieldOption(<values hidden>)';
}

/// The note categories of the school, with the account's write rights
/// (#259): every category, deleted ones included, in the LVS's order (by
/// parent, as it lists them).
///
/// [canWrite] tells whether the account may write a note in a category for
/// a pupil of a class, as the web client decides it
/// (`oPupil.filterCatsForClass`): the category's `write` is `1` and the
/// class is one of its `writeClasses`. The LVS itself does not check it
/// (#258): the library's writes do (#260).
class LvsCategoryRights {
  /// Every category, in the LVS's order.
  final List<LvsCategoryRight> categories;

  LvsCategoryRights(List<LvsCategoryRight> categories)
    : categories = List.unmodifiable(categories);

  /// The category of [categoryId], or `null` when the LVS lists none.
  LvsCategoryRight? category(int categoryId) {
    for (final category in categories) {
      if (category.id == categoryId) return category;
    }
    return null;
  }

  /// The categories whose parent is [parentId] (`0` for the top ones), in
  /// the LVS's order.
  List<LvsCategoryRight> childrenOf(int parentId) => [
    for (final category in categories)
      if (category.parentId == parentId) category,
  ];

  /// Whether the account may write a note in category [categoryId] for a
  /// pupil of class [classId]: [LvsCategoryRight.canWriteIn]. `false` for a
  /// category the LVS does not list.
  bool canWrite({required int categoryId, required int classId}) =>
      category(categoryId)?.canWriteIn(classId) ?? false;

  /// The categories in which the account may write a note for a pupil of
  /// class [classId], in the LVS's order.
  List<LvsCategoryRight> writableIn(int classId) => [
    for (final category in categories)
      if (category.canWriteIn(classId)) category,
  ];

  /// Shows the counts only: the names are the school's own.
  @override
  String toString() => 'LvsCategoryRights(categories: ${categories.length})';
}

/// A note category of the school with the account's write right in it
/// (#259).
class LvsCategoryRight {
  /// The category's ID (`catID`).
  final int id;

  /// The ID of its parent (`parentID`); `0` for a top category.
  final int parentId;

  /// The category's name as the school named it.
  final String name;

  /// Whether the category is a folder for its sub-categories (`isTitle`).
  final bool isTitle;

  /// Whether the category is hidden (`hidden`).
  final bool isHidden;

  /// Whether the category is deleted (`deleted`): the LVS lists those too.
  final bool isDeleted;

  /// Whether the account may write in the category (`write`), for the
  /// classes of [writeClassIds].
  final bool canWrite;

  /// The IDs of the classes for whose pupils the account may write in the
  /// category (`writeClasses`); empty when [canWrite] is `false` (the LVS
  /// then sends none).
  final List<int> writeClassIds;

  /// The category's `tituWrite`: probably whether the class teachers
  /// ("titularissen") of a class may write in it (not captured).
  final bool titularsMayWrite;

  LvsCategoryRight({
    required this.id,
    required this.parentId,
    required this.name,
    required this.isTitle,
    required this.isHidden,
    required this.isDeleted,
    required this.canWrite,
    required List<int> writeClassIds,
    required this.titularsMayWrite,
  }) : writeClassIds = List.unmodifiable(writeClassIds);

  /// Whether the account may write a note here for a pupil of class
  /// [classId]: [canWrite], with [classId] one of [writeClassIds], as the
  /// web client decides it; and never in a deleted category ([isDeleted]).
  bool canWriteIn(int classId) =>
      canWrite && !isDeleted && writeClassIds.contains(classId);

  /// Shows flags and counts only: the name is the school's own.
  @override
  String toString() =>
      'LvsCategoryRight(isTitle: $isTitle, canWrite: $canWrite, '
      'writeClasses: ${writeClassIds.length})';
}
