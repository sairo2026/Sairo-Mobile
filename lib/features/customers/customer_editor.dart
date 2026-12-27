import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import '../../core/error_messages.dart';
import '../../core/wire.dart';
import '../../core/write_policy.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import 'customer_api.dart';

bool canEditCustomer(BuildContext context, [CustomerDetail? customer]) {
  final session = SessionScope.maybeOf(context);
  return session != null &&
      session.canViewPropertiesAndCustomers &&
      session.accessCondition == AccessCondition.active &&
      session.officeId != null &&
      (customer == null ||
          (customer.officeId == session.officeId &&
              customer.version != null &&
              customer.status == 'ACTIVE' &&
              !customer.archived));
}

const _basis = {
  'CONSENT': '동의',
  'CONTRACT_PERFORMANCE': '계약 이행',
  'LEGAL_OBLIGATION': '법령상 의무',
  'LEGITIMATE_INTEREST': '정당한 이익',
  'OTHER_LAW': '그 밖의 법령 근거',
};

Map<String, String> _contact(CustomerDetail? customer) => {
  'name': customer?.name ?? '',
  'phone': customer?.phone ?? '',
  'secondaryPhone': customer?.secondaryPhone ?? '',
  'email': customer?.email ?? '',
  'memo': customer?.memo ?? '',
};

class CustomerEditor extends StatefulWidget {
  const CustomerEditor({super.key, required this.repository, this.customer});
  final CustomerRepository repository;
  final CustomerDetail? customer;
  @override
  State<CustomerEditor> createState() => _CustomerEditorState();
}

class _CustomerEditorState extends State<CustomerEditor> {
  late final _original = _contact(widget.customer);
  late final _fields = {
    for (final e in _original.entries)
      e.key: TextEditingController(text: e.value),
    if (widget.customer == null)
      for (final key in ['dataSource', 'dataPurpose', 'retentionUntil'])
        key: TextEditingController(),
  };
  String? _processing;
  bool _corp = false;
  bool _busy = false;
  bool _blocked = false;
  String? _message;
  String? _duplicateWarning;
  String? _createKey;
  Json? _pending;
  CancelToken? _checking;

  @override
  void dispose() {
    _checking?.cancel();
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  String _value(String key) => _fields[key]!.text.trim();

  Json _changes() => {
    for (final key in _original.keys)
      if (_original[key] != _value(key))
        key: _value(key).isEmpty ? null : _value(key),
  };

  String _expected(String key, Object? value) {
    final text = value as String? ?? '';
    if (key != 'phone' && key != 'secondaryPhone') return text;
    final match = RegExp(r'^(01[016789])-?(\d{3,4})-?(\d{4})$').firstMatch(text);
    return match == null ? text : '${match[1]}-${match[2]}-${match[3]}';
  }

  bool _validPhone(String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    return RegExp(r'^\+?[0-9()\- ]+$').hasMatch(value) &&
        value.length <= 30 &&
        digits.length >= 7 &&
        digits.length <= 15;
  }

  String? _validate() {
    if (_value('name').isEmpty) return '고객 이름 또는 법인명을 입력해 주세요.';
    if (_fields.values.any(
      (field) => RegExp(r'\d{6}\s?-?\s?[1-8]\d{6}').hasMatch(field.text),
    )) {
      return '주민등록번호 등 민감한 정보는 입력할 수 없습니다.';
    }
    for (final key in ['phone', 'secondaryPhone']) {
      final value = _value(key);
      if (value.isNotEmpty && value != _original[key] && !_validPhone(value)) {
        return '연락처는 숫자 7~15자리로 입력해 주세요. 국가 코드와 괄호, 공백, 붙임표도 쓸 수 있습니다.';
      }
    }
    if (_value('email').isNotEmpty &&
        _original['email'] != _value('email') &&
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(_value('email'))) {
      return '이메일 주소 형식을 확인해 주세요.';
    }
    if (widget.customer != null) {
      return _changes().isEmpty ? '변경된 내용이 없습니다.' : null;
    }
    if (_value('dataSource').isEmpty ||
        _value('dataPurpose').isEmpty ||
        _processing == null) {
      return '수집 출처와 이용 목적을 입력하고 처리 근거를 선택해 주세요.';
    }
    try {
      final date = parseCalendarDate(_value('retentionUntil'));
      final today = DateTime.now().toUtc().add(const Duration(hours: 9));
      if (date.isBefore(DateTime.utc(today.year, today.month, today.day))) {
        return '보관 기한은 오늘 이후로 입력해 주세요.';
      }
    } on ApiError {
      return '보관 기한을 연도-월-일 형식으로 입력해 주세요.';
    }
    return null;
  }

  Future<void> _save() async {
    if (_busy || _blocked || !canEditCustomer(context, widget.customer)) return;
    final session = SessionScope.maybeOf(context)!;
    final customer = widget.customer;
    final invalid = _pending == null ? _validate() : null;
    if (invalid != null) {
      setState(() => _message = invalid);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _message = null;
    });
    final token = _checking = CancelToken();
    final recovering = _pending != null;
    var writing = false;
    try {
      if (_pending == null) {
        final changes = _changes();
        final phone = _value('phone');
        if (_validPhone(phone) &&
            _duplicateWarning == null &&
            (changes.containsKey('name') || changes.containsKey('phone'))) {
          final duplicates = await widget.repository.duplicates(
            _value('name'),
            phone,
            customer?.customerId,
            token,
          );
          if (!mounted) return;
          if (duplicates.isNotEmpty) {
            final names = duplicates
                .take(3)
                .map((item) => item.archived ? '${item.name} (보관)' : item.name)
                .join(', ');
            setState(
              () => _duplicateWarning =
                  '이름과 연락처가 모두 같은 고객이 있습니다. $names. 다른 고객인지 확인해 주세요.',
            );
            return;
          }
        }
        if (customer == null) {
          final manager = await widget.repository.myMembershipId(
            session,
            token,
          );
          if (!mounted) return;
          _createKey = IdempotencyKeys().newKey();
          _pending = {
            ...changes,
            'isCorporation': _corp,
            'managingMembershipId': manager,
            'dataSource': _value('dataSource'),
            'dataPurpose': _value('dataPurpose'),
            'processingBasis': _processing!,
            'retentionUntil': _value('retentionUntil'),
          };
        } else {
          _pending = changes;
        }
      } else if (customer != null) {
        // PATCH 응답이 유실된 경우 쓰기를 반복하지 않고 서버의 최신 값을 대조한다.
        final current = await widget.repository.detail(
          customer.customerId,
          token,
        );
        if (!mounted) return;
        final saved = _contact(current);
        if (current.officeId == customer.officeId &&
            current.status == 'ACTIVE' &&
            current.version != null &&
            current.version! > customer.version! &&
            _pending!.entries.every(
              (entry) => saved[entry.key] == _expected(entry.key, entry.value),
            )) {
          Navigator.of(context).pop(customer.customerId);
        } else {
          setState(
            () => _message = '수정 결과를 확인할 수 없습니다. 상세로 돌아가 최신 내용과 비교해 주세요.',
          );
        }
        return;
      }
      if (!mounted || !canEditCustomer(context, customer)) return;
      _duplicateWarning = null;
      writing = true;
      final id = customer == null
          ? await widget.repository.register(
              _pending!,
              _createKey!,
              session.officeId!,
            )
          : await widget.repository.update(customer, _pending!);
      if (mounted) Navigator.of(context).pop(id);
    } on RequestCancelledException {
      if (!mounted) return;
      setState(
        () => _message = _pending != null
            ? '저장 여부를 확인해 주세요. 입력 내용은 이 화면에 남아 있습니다.'
            : '요청이 중단되었습니다. 다시 시도해 주세요.',
      );
    } on ApiError catch (error) {
      if (!mounted) return;
      if (writing && !recovering && !error.isWriteOutcomeUnknown) {
        _blocked =
            error.statusCode == 409 ||
            error.statusCode == 412 ||
            error.statusCode == 404 ||
            error.statusCode == 403;
        _pending = null;
      }
      setState(
        () => _message = _pending != null
            ? '저장 결과를 확인할 수 없습니다. 입력 내용을 바꾸지 않고 저장 여부를 확인해 주세요.'
            : error.statusCode == 409 || error.statusCode == 412
            ? '다른 수정이 있습니다. 상세로 돌아가 최신 내용을 확인한 뒤 다시 수정해 주세요.'
            : describeError(error).message,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changed() {
    if (_message != null || _duplicateWarning != null) {
      setState(() {
        _message = null;
        _duplicateWarning = null;
      });
    }
  }

  Widget _field(
    String key,
    String label,
    int max, {
    TextInputType? keyboard,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      key: Key('customer-$key'),
      controller: _fields[key],
      onChanged: (_) => _changed(),
      keyboardType: keyboard,
      maxLines: lines,
      maxLength: max,
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final creating = widget.customer == null;
    final title = creating ? '고객 등록' : '고객 수정';
    if (!canEditCustomer(context, widget.customer)) {
      return NoAccessScreen(title: title);
    }
    final locked = _pending != null || _blocked;
    return PopScope<int>(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AbsorbPointer(
                  absorbing: locked || _busy,
                  child: ExcludeFocus(
                    excluding: locked || _busy,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (creating) ...[
                          const Text('담당자는 나로 등록됩니다.'),
                          SwitchListTile(
                            title: const Text('법인 고객'),
                            value: _corp,
                            onChanged: (v) {
                              setState(() => _corp = v);
                              _changed();
                            },
                          ),
                        ],
                        _field(
                          'name',
                          (_corp || widget.customer?.isCorporation == true)
                              ? '법인명'
                              : '이름',
                          100,
                        ),
                        _field(
                          'phone',
                          '연락처',
                          30,
                          keyboard: TextInputType.phone,
                        ),
                        _field(
                          'secondaryPhone',
                          '보조 연락처',
                          30,
                          keyboard: TextInputType.phone,
                        ),
                        _field(
                          'email',
                          '이메일',
                          254,
                          keyboard: TextInputType.emailAddress,
                        ),
                        _field('memo', '메모', 10000, lines: 3),
                        if (creating) ...[
                          _field('dataSource', '수집 출처', 100),
                          _field('dataPurpose', '이용 목적', 200),
                          const Text('처리 근거'),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final entry in _basis.entries)
                                ChoiceChip(
                                  label: Text(entry.value),
                                  selected: _processing == entry.key,
                                  onSelected: (_) {
                                    setState(() => _processing = entry.key);
                                    _changed();
                                  },
                                ),
                            ],
                          ),
                          _field(
                            'retentionUntil',
                            '보관 기한 (연도-월-일)',
                            10,
                            keyboard: TextInputType.datetime,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_message != null)
                  Semantics(liveRegion: true, child: Text(_message!)),
                if (_duplicateWarning != null)
                  Semantics(liveRegion: true, child: Text(_duplicateWarning!)),
                FilledButton(
                  key: const Key('customer-save'),
                  onPressed: _busy || _blocked ? null : _save,
                  child: Text(
                    _busy
                        ? '확인 중…'
                        : _pending != null
                        ? (creating ? '같은 등록 요청으로 확인' : '저장 결과 조회')
                        : _duplicateWarning == null
                        ? '저장'
                        : '다른 고객으로 확인하고 저장',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
