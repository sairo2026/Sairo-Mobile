import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import '../../core/error_messages.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';
import '../../core/write_policy.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import '../customers/customer_api.dart';
import 'building_data.dart';
import 'building_lookup_screen.dart';
import 'property_address_suggestions.dart';
import 'property_api.dart';

bool canEditProperty(BuildContext context, [PropertyDetail? property]) {
  final session = SessionScope.maybeOf(context);
  return session != null &&
      session.identityKnown &&
      session.canViewPropertiesAndCustomers &&
      session.accessCondition == AccessCondition.active &&
      !session.legalNoticePending &&
      session.officeId != null &&
      (property == null ||
          (property.officeId == session.officeId &&
              property.version != null &&
              (property.isDraft || property.registrationStage == 'ACTIVE') &&
              !property.archived));
}

class PropertyEditor extends StatefulWidget {
  const PropertyEditor({
    super.key,
    required this.session,
    required this.repository,
    required this.customers,
    this.property,
  });

  final SessionInfo session;
  final PropertyRepository repository;
  final CustomerRepository customers;
  final PropertyDetail? property;

  @override
  State<PropertyEditor> createState() => _PropertyEditorState();
}

class _PropertyEditorState extends State<PropertyEditor> {
  late final _original = editableProperty(widget.property);
  late final _fields = {
    for (final entry in _original.entries)
      entry.key: TextEditingController(text: entry.value?.toString() ?? ''),
    'duplicateOverrideReason': TextEditingController(),
  };
  late final ResourceState<List<PropertyCategory>> _categories = ResourceState(
    fetch: widget.repository.categories,
  );
  late final ResourceState<bool> _building = ResourceState(
    fetch: widget.repository.buildingAvailable,
  );
  bool _looking = false;
  Future<void> _lookup() async {
    if (!_allowed || _looking || _busy || _building.value != true) {
      return;
    }
    final current = {
      for (final field in buildingFields.keys) field: _fields[field]!.text,
    };
    setState(() => _looking = true);
    final patch = await Navigator.of(context).push<Map<String, String>>(
      MaterialPageRoute<Map<String, String>>(
        builder: (_) => BuildingLookupScreen(
          repository: widget.repository,
          accessKey: widget.session.accessKey,
          current: current,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (patch != null &&
        _allowed &&
        !_busy &&
        _pending == null &&
        !_blocked &&
        current.entries.every(
          (entry) => _fields[entry.key]!.text == entry.value,
        )) {
      for (final entry in patch.entries) {
        _fields[entry.key]!.text = entry.value;
        _changed(entry.key);
      }
    }
    setState(() => _looking = false);
  }

  int? _category;
  bool _busy = false;
  bool _denied = false;
  bool _blocked = false;
  bool _leaving = false;
  String? _message;
  List<String>? _matches;
  Json? _pending;
  String? _key;
  DateTime? _createdAt;
  CancelToken? _checking;

  bool get _creating => widget.property == null;
  bool get _allowed {
    final session = SessionScope.maybeOf(context);
    return !_denied &&
        session != null &&
        session.continuesAccessOf(widget.session) &&
        canEditProperty(context, widget.property);
  }

  @override
  void initState() {
    super.initState();
    if (_creating) _categories.load();
    _building.load();
  }

  @override
  void dispose() {
    _checking?.cancel();
    _categories.dispose();
    _building.dispose();
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  String _value(String key) => _fields[key]!.text.trim();

  static const _areas = {
    'exclusiveAreaSqm',
    'supplyAreaSqm',
    'landAreaSqm',
    'grossFloorAreaSqm',
  };

  Json _changes() {
    final body = <String, dynamic>{};
    for (final entry in _original.entries) {
      final value = _value(entry.key);
      final parsed = value.isEmpty
          ? null
          : _areas.contains(entry.key)
          ? num.parse(value)
          : value;
      if (parsed != entry.value) body[entry.key] = parsed;
    }
    return body;
  }

  String? _validate(bool activate) {
    if (_creating && _category == null) return '매물 종류를 선택해 주세요.';
    if (_value('name').isEmpty) return '매물명을 입력해 주세요.';
    if (_value('address').isEmpty &&
        (activate || widget.property?.registrationStage == 'ACTIVE')) {
      return '등록을 완료한 매물은 주소가 필요합니다.';
    }
    for (final key in _areas) {
      final raw = _value(key);
      if (raw.isNotEmpty &&
          (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(raw) ||
              num.parse(raw) <= 0)) {
        return '면적은 0보다 큰 숫자로 소수점 둘째 자리까지 입력해 주세요.';
      }
    }
    if (_matches != null && _value('duplicateOverrideReason').isEmpty) {
      return '같은 주소에 별도 매물을 등록하는 사유를 입력해 주세요.';
    }
    if (!_creating && !activate && _changes().isEmpty) return '변경된 내용이 없습니다.';
    return null;
  }

  Future<void> _save({bool activate = false}) async {
    if (_busy || _blocked || !_allowed) return;
    final original = widget.property;
    final retry = _pending != null;
    // 서버의 멱등 키 보존 기간은 24시간이다. 만료 직전·시계 역행 시 재전송하지 않는다.
    if (retry && original == null) {
      final age = DateTime.now().toUtc().difference(_createdAt!);
      if (age.isNegative || age >= const Duration(hours: 23, minutes: 55)) {
        setState(
          () => _message =
              '등록 요청을 다시 보낼 수 있는 시간이 지났습니다. 새로 등록하지 말고 매물 목록을 확인해 주세요.',
        );
        return;
      }
    }
    if (!retry) {
      final error = _validate(activate);
      if (error != null) {
        setState(() => _message = error);
        return;
      }
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _message = null;
    });
    final token = _checking = CancelToken();
    var writing = false;
    try {
      if (retry && original == null) {
        // 서버의 멱등 범위에는 사무소뿐 아니라 소속 번호도 포함된다.
        final manager = await widget.customers.myMembershipId(
          widget.session,
          token,
        );
        if (!mounted || !_allowed) return;
        if (manager != _pending!['managingMembershipId']) {
          setState(
            () => _message = '소속이 달라져 같은 요청을 보낼 수 없습니다. 매물 목록을 확인해 주세요.',
          );
          return;
        }
      }
      if (retry && original != null) {
        final matched = await widget.repository.confirmPatch(
          original,
          _pending!,
          token,
        );
        if (!mounted || !_allowed) return;
        if (matched) {
          Navigator.of(context).pop(original.propertyId);
        } else {
          setState(
            () =>
                _message = '저장 결과가 일치하지 않습니다. 다시 저장하지 말고 상세에서 최신 내용을 확인해 주세요.',
          );
        }
        return;
      }
      if (!retry) {
        final changes = _changes();
        final address = _value('address');
        if (changes.containsKey('address') ||
            changes.containsKey('addressDetail')) {
          if (address.isNotEmpty && _matches == null) {
            final matches = await widget.repository.duplicates(
              address,
              _value('addressDetail'),
              original?.propertyId,
              token,
            );
            if (!mounted || !_allowed) return;
            if (matches.isNotEmpty) {
              setState(() => _matches = matches);
              return;
            }
          }
          if (_matches != null) {
            changes['duplicateOverrideReason'] = _value(
              'duplicateOverrideReason',
            );
          } else if (original != null) {
            // 예전 주소의 별도 등록 사유를 새 주소에 적용하지 않는다.
            changes['duplicateOverrideReason'] = null;
          }
        }
        if (original == null ||
            (activate && original.managingMembershipId == null)) {
          final manager = await widget.customers.myMembershipId(
            widget.session,
            token,
          );
          if (!mounted || !_allowed) return;
          changes['managingMembershipId'] = manager;
        }
        if (original == null) {
          changes['categoryId'] = _category!;
          _key = IdempotencyKeys().newKey();
          _createdAt = DateTime.now().toUtc();
        } else if (activate) {
          changes['registrationStage'] = 'ACTIVE';
        }
        _pending = Map.unmodifiable(changes);
      }
      if (!mounted || !_allowed) return;
      writing = true;
      final id = original == null
          ? await widget.repository.registerDraft(
              _pending!,
              _key!,
              widget.session.officeId!,
            )
          : await widget.repository.update(original, _pending!);
      if (mounted && _allowed) Navigator.of(context).pop(id);
    } on RequestCancelledException {
      if (!mounted) return;
      setState(
        () =>
            _message = _pending == null ? '확인이 중단되었습니다. 다시 시도해 주세요.' : _unknown,
      );
    } on ApiError catch (error) {
      if (!mounted) return;
      if (error.statusCode == 403) {
        setState(() => _denied = true);
        return;
      }
      if (writing && !retry && !error.isWriteOutcomeUnknown) {
        _pending = null;
        _key = null;
      }
      if (_pending != null) {
        setState(() => _message = _unknown);
      } else if (error.fieldErrors.any(
        (field) => field.field == 'duplicateOverrideReason',
      )) {
        setState(() {
          _matches = const [];
          _message = '같은 주소의 매물이 확인됐습니다. 별도 등록 사유가 필요합니다.';
        });
      } else if (error.statusCode == 409 ||
          error.statusCode == 412 ||
          error.statusCode == 404) {
        setState(() {
          _blocked = true;
          _message = error.statusCode == 404
              ? '대상을 찾을 수 없습니다. 목록에서 다시 확인해 주세요.'
              : '최신 정보와 충돌합니다. 입력 내용을 확인한 뒤 돌아가 최신 정보를 다시 열어 주세요.';
        });
      } else {
        setState(() => _message = describeError(error).message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _unknown = '저장 결과가 확인되지 않았습니다. 입력을 그대로 두고 아래에서 저장 여부를 확인해 주세요.';

  void _changed(String key) {
    if (_blocked || _pending != null || _busy) return;
    setState(() {
      _message = null;
      if (key == 'address' || key == 'addressDetail') {
        _matches = null;
        _fields['duplicateOverrideReason']!.clear();
      }
    });
  }

  Widget _field(String key, String title, int max, {int lines = 1}) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      key: Key('property-$key'),
      controller: _fields[key],
      onChanged: (_) => _changed(key),
      keyboardType: _areas.contains(key)
          ? const TextInputType.numberWithOptions(decimal: true)
          : null,
      maxLines: lines,
      maxLength: max,
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      decoration: InputDecoration(
        labelText: title,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Widget _categoryPicker() => ListenableBuilder(
    listenable: _categories,
    builder: (context, _) {
      final categories = _categories.value;
      final error = _categories.error;
      if (error != null) {
        return Column(
          children: [
            Text(describeError(error).message),
            if (error is! ApiError || error.statusCode != 403)
              TextButton(
                onPressed: _categories.load,
                child: const Text('매물 종류 다시 불러오기'),
              ),
          ],
        );
      }
      if (categories == null) return const Text('매물 종류를 불러오는 중입니다.');
      if (categories.isEmpty) {
        return const Text('사용 가능한 매물 종류가 없습니다. 사무소 설정을 확인해 주세요.');
      }
      return Wrap(
        spacing: 8,
        children: [
          for (final category in categories)
            ChoiceChip(
              label: Text(category.name),
              selected: _category == category.id,
              onSelected: (_) => setState(() {
                _category = category.id;
                _message = null;
              }),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final title = _creating ? '매물 등록' : '매물 수정';
    if (!_allowed) return NoAccessScreen(title: title);
    final locked = _pending != null || _blocked || _busy;
    final draft = widget.property?.isDraft == true;
    return PopScope<int>(
      canPop: !_busy && _pending == null,
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AbsorbPointer(
                  absorbing: locked,
                  child: ExcludeFocus(
                    excluding: locked,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_creating) ...[
                          const Text(
                            '내 담당 매물로 임시저장합니다. 상세에서 수정한 뒤 등록을 완료할 수 있습니다.',
                          ),
                          const SizedBox(height: 12),
                          const Text('매물 종류'),
                          _categoryPicker(),
                        ] else
                          Text('매물 종류 · ${widget.property!.categoryName}'),
                        _field('name', '매물명', 100),
                        ListenableBuilder(
                          listenable: _building,
                          builder: (context, _) => _building.value == true
                              ? OutlinedButton(
                                  onPressed: _looking || locked
                                      ? null
                                      : _lookup,
                                  child: const Text('건물·면적 조회'),
                                )
                              : const SizedBox.shrink(),
                        ),
                        _field('address', '주소', 300),
                        PropertyAddressSuggestions(
                          controller: _fields['address']!,
                          repository: widget.repository,
                          locked: locked || _looking,
                          onSelected: () => _changed('address'),
                        ),
                        _field('addressDetail', '상세 주소 (동·호수)', 100),
                        _field('exclusiveAreaSqm', '전용면적 (㎡)', 13),
                        _field('supplyAreaSqm', '공급면적 (㎡)', 13),
                        _field('landAreaSqm', '대지면적 (㎡)', 13),
                        _field('grossFloorAreaSqm', '연면적 (㎡)', 13),
                        _field('description', '매물 설명', 10000, lines: 3),
                        _field('memo', '내부 메모', 10000, lines: 3),
                        if (_matches != null) ...[
                          const Text('주소가 비슷한 매물이 있습니다. 기존 매물과 다른지 확인해 주세요.'),
                          for (final match in _matches!.take(5)) Text(match),
                          _field(
                            'duplicateOverrideReason',
                            '별도 등록 사유',
                            500,
                            lines: 2,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_message != null)
                  Semantics(liveRegion: true, child: Text(_message!)),
                if (draft && !locked) ...[
                  if (widget.property!.managingMembershipId == null)
                    const Text('등록을 완료하면 담당자를 나로 지정합니다.'),
                  FilledButton(
                    key: const Key('property-activate'),
                    onPressed: () => _save(activate: true),
                    child: const Text('등록 완료'),
                  ),
                ],
                FilledButton(
                  key: const Key('property-save'),
                  onPressed: _busy || _blocked ? null : _save,
                  child: Text(
                    _busy
                        ? '확인 중…'
                        : _pending != null
                        ? (_creating ? '같은 등록 요청으로 확인' : '저장 결과 조회')
                        : _creating || draft
                        ? '임시저장'
                        : '수정 저장',
                  ),
                ),
                if (_pending != null && !_busy) ...[
                  if (_leaving)
                    const Text(
                      '나가면 입력 내용과 확인용 요청 번호가 사라집니다. 새로 등록하기 전에 반드시 기존 매물을 확인해 주세요.',
                    ),
                  TextButton(
                    onPressed: () {
                      if (!_leaving) {
                        setState(() => _leaving = true);
                        return;
                      }
                      Navigator.of(context).pop();
                    },
                    child: Text(_leaving ? '나가서 직접 확인' : '직접 확인 방법'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
