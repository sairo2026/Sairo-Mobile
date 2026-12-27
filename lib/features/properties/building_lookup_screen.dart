import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import '../../core/wire.dart';
import '../auth/session_scope.dart';
import 'building_data.dart';
import 'property_api.dart';

class BuildingLookupScreen extends StatefulWidget {
  const BuildingLookupScreen({
    super.key,
    required this.repository,
    required this.accessKey,
    required this.current,
  });
  final PropertyRepository repository;
  final String accessKey;
  final Map<String, String> current;
  @override
  State<BuildingLookupScreen> createState() => _BuildingLookupState();
}

class _BuildingLookupState extends State<BuildingLookupScreen> {
  final _search = TextEditingController();
  final _filter = TextEditingController();
  Timer? _timer;
  CancelToken? _request;
  String? _requestPath;
  Json? _areaMatch;
  int _page = 0;
  bool _more = false;
  String? _hint;
  List<Json> _items = [];
  Json? _building;
  Json? _ledger;
  bool _units = false;
  bool _hasLedgerConflict = false;
  Map<String, BuildingValue> _preview = {};
  final _approved = <String>{};
  String _previous = '';
  bool _composing = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(_typed);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _request?.cancel();
    _search.dispose();
    _filter.dispose();
    super.dispose();
  }

  void _typed() {
    final value = _search.value;
    final composing = value.composing.isValid && !value.composing.isCollapsed;
    if (_previous == value.text && _composing == composing) {
      return;
    }
    _previous = value.text;
    _composing = composing;
    _timer?.cancel();
    _request?.cancel();
    setState(() {
      _items = [];
      _page = 0;
      _more = false;
      _hint = null;
      _building = null;
      _ledger = null;
      _units = false;
      _approved.clear();
      _preview = {};
      _hasLedgerConflict = false;
      _request = null;
    });
    if (!composing && value.text.trim().length >= 2) {
      _timer = Timer(const Duration(milliseconds: 400), () => _find(0));
    }
  }

  void _find(int page) {
    final query = _search.text.trim();
    if (query.length < 2 || query.length > 100 || _composing) {
      return;
    }
    _timer?.cancel();
    _building = null;
    _ledger = null;
    _items = [];
    _units = false;
    _more = false;
    _page = page;
    _hasLedgerConflict = false;
    _preview = {};
    _load('search', {'query': query, 'page': page}, (data) {
      _items = data.items;
      _more = data.hasNext;
    });
  }

  Future<void> _load(
    String path,
    Json body,
    void Function(BuildingPage) apply,
  ) async {
    _request?.cancel();
    final token = CancelToken();
    setState(() {
      _request = token;
      _requestPath = path;
      _areaMatch = null;
      _hint = null;
      _approved.clear();
    });
    try {
      final data = await widget.repository.buildingLookup(path, body, token);
      if (!mounted || token.isCancelled) {
        return;
      }
      if (data.items.isEmpty) {
        _hint = '확인할 수 있는 자료가 없습니다. 다른 후보를 선택하거나 직접 입력해 주세요.';
      }
      apply(data);
    } on BuildingLookupError catch (error) {
      if (mounted && !token.isCancelled) {
        _hint = error.message;
      }
    } on ApiError catch (error) {
      if (mounted && !token.isCancelled) {
        _hint = error.statusCode == 403
            ? '조회 권한이 없습니다.'
            : '공식 자료를 확인하지 못했습니다. 다시 검색하거나 직접 입력해 주세요.';
      }
    } on RequestCancelledException {
      if (!token.isCancelled) {
        _hint = '조회가 중단되었습니다. 다시 검색해 주세요.';
      }
    } finally {
      if (mounted && identical(_request, token)) {
        setState(() => _request = null);
      }
    }
  }

  void _register(Json item) {
    _building = item;
    _items = [];
    _preview = {};
    _load('register', {'buildingKey': item['buildingKey']}, (data) {
      _items = data.items;
      _hasLedgerConflict = _items.any((row) => !sameBuildingAddress(item, row));
      if (!_hasLedgerConflict) {
        _preview = buildingPreview(item, null, null);
      }
    });
  }

  void _chooseLedger(Json? item) {
    final building = _building!;
    if (item != null && !sameBuildingAddress(building, item)) {
      setState(() {
        _approved.clear();
        _preview = {};
        _hint = '검색 주소와 건축물대장 주소가 다릅니다. 다른 동을 선택해 주세요.';
      });
      return;
    }
    _ledger = item;
    _filter.clear();
    _items = [];
    _units = true;
    _preview = buildingPreview(building, item, null);
    _load(
      'units',
      {
        'buildingKey': building['buildingKey'],
        if (item?['dongName'] != null) 'dongName': item!['dongName'],
      },
      (data) {
        _items = data.items
            .where(
              (row) =>
                  row['unitName'] != null &&
                  (item?['dongName'] == null ||
                      row['dongName'] == item!['dongName']) &&
                  (item?['buildingName'] == null ||
                      row['buildingName'] == null ||
                      row['buildingName'] == item!['buildingName']),
            )
            .toList();
        if (!data.complete) {
          _hint = '조회된 일부 호실만 표시합니다. 누락된 호실은 직접 입력해 주세요.';
        }
      },
    );
  }

  void _area(Json item) {
    final building = _building!;
    _preview = {};
    _load(
      'unit-area',
      {
        'buildingKey': building['buildingKey'],
        'unitName': item['unitName'],
        'buildingName': item['buildingName'] ?? _ledger?['buildingName'],
        'dongName': item['dongName'],
      },
      (data) {
        final area = confirmUnit(item, data, _ledger);
        _preview = buildingPreview(building, _ledger, area);
        _areaMatch = area;
      },
    );
  }

  String _label(Json row) => [
    row['buildingName'],
    row['dongName'],
    row['unitName'],
    row['ledgerKind'],
    row['roadAddress'],
    row['jibunAddress'],
  ].whereType<String>().join(' · ');

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.maybeOf(context);
    if (session == null ||
        session.accessKey != widget.accessKey ||
        !session.canViewPropertiesAndCustomers ||
        session.isReadOnlyOffice) {
      return const NoAccessScreen(title: '건물·면적 조회');
    }
    final busy = _request != null;
    final building = _building;
    final rows = _items
        .where((row) => !_units || _label(row).contains(_filter.text.trim()))
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('건물·면적 조회')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _search,
                maxLength: 100,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                decoration: const InputDecoration(
                  labelText: '주소 또는 건물명 (두 글자 이상)',
                ),
                onSubmitted: (_) => _find(0),
              ),
              TextButton(
                onPressed: busy ? null : () => _find(0),
                child: const Text('건물 다시 검색'),
              ),
              if (busy) const LinearProgressIndicator(),
              if (_hint != null)
                Semantics(liveRegion: true, child: Text(_hint!)),
              if (building != null) ...[
                Text(_label(building)),
                Text(_units ? '호실 선택' : '건축물대장 동 선택'),
                if (!_units &&
                    !_hasLedgerConflict &&
                    !busy &&
                    _preview.isNotEmpty)
                  TextButton(
                    onPressed: () => _chooseLedger(null),
                    child: const Text('대장 선택 없이 호실 찾기'),
                  ),
                if (_units)
                  TextField(
                    key: const Key('building-unit-filter'),
                    controller: _filter,
                    onChanged: (_) => setState(() {
                      if (_requestPath == 'unit-area') {
                        _request?.cancel();
                        _request = null;
                        _hint = null;
                      }
                      _approved.clear();
                      _areaMatch = null;
                      _preview = buildingPreview(building, _ledger, null);
                    }),
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: const InputDecoration(
                      labelText: '조회된 동·호수에서 찾기',
                    ),
                  ),
              ],
              if (!busy && _preview.isNotEmpty) ...[
                const Text(
                  '공식 자료에서 반영할 값만 선택하세요. 나머지 기존 값이 선택한 매물과 맞는지 확인해 주세요.',
                ),
                for (final note in buildingAreaNotes(
                  _ledger,
                  _areaMatch,
                  _preview,
                ))
                  Text(note),
                for (final field in _preview.entries)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _approved.contains(field.key),
                    title: Text(
                      '${buildingFields[field.key]} · ${field.value.display}',
                    ),
                    subtitle: widget.current[field.key]?.isNotEmpty == true
                        ? Text('기존 값 ${widget.current[field.key]} 변경')
                        : null,
                    onChanged: (checked) => setState(() {
                      if (checked == true) {
                        _approved.add(field.key);
                      } else {
                        _approved.remove(field.key);
                      }
                    }),
                  ),
                FilledButton(
                  onPressed: _approved.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(<String, String>{
                          for (final field in _approved)
                            field: _preview[field]!.value,
                        }),
                  child: const Text('선택한 값만 입력'),
                ),
              ],
              if (rows.isNotEmpty)
                SizedBox(
                  height: 260,
                  child: ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      final label = _label(row);
                      return TextButton(
                        onPressed: busy
                            ? null
                            : () {
                                if (building == null) {
                                  _register(row);
                                } else if (_units) {
                                  _area(row);
                                } else {
                                  _chooseLedger(row);
                                }
                              },
                        child: Text(label.isEmpty ? '표제부 ${index + 1}' : label),
                      );
                    },
                  ),
                ),
              if (building == null)
                Wrap(
                  children: [
                    if (_page > 0)
                      TextButton(
                        onPressed: busy ? null : () => _find(_page - 1),
                        child: const Text('이전'),
                      ),
                    if (_more && _page < 99999999)
                      TextButton(
                        onPressed: busy ? null : () => _find(_page + 1),
                        child: const Text('다음'),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
