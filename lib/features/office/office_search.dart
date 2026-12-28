part of 'office_screen.dart';

enum _Field {
  name('사무소명'),
  business('사업자등록번호'),
  license('개설등록번호');

  const _Field(this.label);
  final String label;
}

class _OfficeSearch extends StatefulWidget {
  const _OfficeSearch({required this.api, required this.choose});
  final OfficeApi api;
  final ValueChanged<OfficeCandidate> choose;

  @override
  State<_OfficeSearch> createState() => _OfficeSearchState();
}

class _OfficeSearchState extends State<_OfficeSearch> {
  final _number = TextEditingController();
  _Field _field = _Field.name;
  String _name = '', _region = '';
  bool _busy = false;
  CancelToken? _token;
  String? _error;
  OfficePage<OfficeCandidate>? _rows;

  @override
  void dispose() {
    _token?.cancel();
    _number.dispose();
    super.dispose();
  }

  void _reset() {
    _token?.cancel();
    setState(() {
      _rows = null;
      _busy = false;
      _error = null;
    });
  }

  void _switch(_Field next) {
    if (next == _field) return;
    _reset();
    _field = next;
    _number.clear();
    _name = '';
    _region = '';
  }

  Future<void> _find([int page = 0]) async {
    _reset();
    final Json query;
    if (_field == _Field.name) {
      if (_name.isEmpty) return;
      if (_region.isEmpty && _name.runes.length < 2) {
        setState(() => _error = '사무소명을 두 글자 이상 입력하거나 지역을 함께 입력해 주세요.');
        return;
      }
      query = {'name': _name, if (_region.isNotEmpty) 'region': _region};
    } else if (_field == _Field.business) {
      final value = _number.text.replaceAll(RegExp(r'[-\s]'), '');
      if (!RegExp(r'^[0-9]{10}$').hasMatch(value)) {
        setState(() => _error = '사업자등록번호 10자리를 확인해 주세요.');
        return;
      }
      query = {'businessRegistrationNumber': value};
    } else {
      final value = _number.text.trim();
      if (value.isEmpty || value.length > 30) {
        setState(() => _error = '개설등록번호를 30자 이내로 입력해 주세요.');
        return;
      }
      query = {'licenseNumber': value};
    }
    final token = CancelToken();
    _token = token;
    setState(() => _busy = true);
    try {
      final rows = await widget.api.search(query, page, token);
      if (mounted && !token.isCancelled) setState(() => _rows = rows);
    } catch (error) {
      if (mounted && !token.isCancelled) {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted && !token.isCancelled) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('사무소 검색', style: Theme.of(context).textTheme.titleLarge),
        const Text('같은 이름의 사무소는 지역과 등록관청, 개설등록번호를 함께 확인해 주세요.'),
        Wrap(
          spacing: 8,
          children: [
            for (final field in _Field.values)
              ChoiceChip(
                label: Text(field.label),
                selected: _field == field,
                onSelected: (_) => _switch(field),
              ),
          ],
        ),
        if (_field == _Field.name) ...[
          DebouncedSearchField(
            label: '사무소명',
            hint: '사무소명 두 글자 이상',
            onPending: () {
              _name = '';
              _reset();
            },
            onSearch: (value) {
              _name = value;
              _find();
            },
          ),
          TextField(
            key: const Key('office-region'),
            enableIMEPersonalizedLearning: false,
            autocorrect: false,
            textInputAction: TextInputAction.search,
            onChanged: (value) {
              _region = value.trim();
              _reset();
            },
            onSubmitted: (_) => _find(),
            decoration: const InputDecoration(
              labelText: '지역 또는 등록관청 (선택)',
              hintText: '시·도, 시·군·구',
            ),
          ),
        ] else
          TextField(
            key: ValueKey(_field),
            controller: _number,
            enableIMEPersonalizedLearning: false,
            autocorrect: false,
            keyboardType: _field == _Field.business
                ? TextInputType.number
                : TextInputType.text,
            textInputAction: TextInputAction.search,
            onChanged: (_) => _reset(),
            onSubmitted: (_) => _find(),
            decoration: InputDecoration(labelText: _field.label),
          ),
        OutlinedButton(
          onPressed: _busy ? null : () => _find(),
          child: const Text('사무소 찾기'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: SairoColors.error)),
        if (rows != null) ...[
          Text(rows.total == 0 ? '일치하는 사무소가 없습니다.' : '검색 결과 ${rows.total}건'),
          for (final row in rows.items)
            Card(
              child: ListTile(
                title: Text(row.name),
                subtitle: Text(row.description),
                trailing: const Text('선택'),
                onTap: () {
                  if (_rows == rows && !_busy) widget.choose(row);
                },
              ),
            ),
          _pages(rows, _find),
        ],
      ],
    );
  }
}
