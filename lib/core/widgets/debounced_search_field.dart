import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// 입력이 멈춘 뒤에 한 번만 검색을 알리는 검색 칸.
///
/// - 한글처럼 조합 중인 글자(밑줄이 그어진 글자)가 있으면 검색하지 않고, 조합이 끝난 뒤에 알린다.
/// - 키보드의 검색 키와 검색 버튼은 조합 중이어도 바로 검색한다(마지막 글자가 조합 중으로 남기 때문이다).
/// - 같은 검색어는 다시 알리지 않는다.
/// - 검색어는 메모리에만 두고 로그·저장소에 남기지 않는다.
class DebouncedSearchField extends StatefulWidget {
  const DebouncedSearchField({
    super.key,
    required this.label,
    required this.hint,
    required this.onSearch,
    this.onPending,
    this.debounce = const Duration(milliseconds: 400),
  });

  final String label;
  final String hint;

  /// 앞뒤 공백을 지운 검색어(빈 문자열이면 검색 조건 없음).
  final ValueChanged<String> onSearch;
  final VoidCallback? onPending;
  final Duration debounce;

  static const maxLength = 100;

  @override
  State<DebouncedSearchField> createState() => _DebouncedSearchFieldState();
}

class _DebouncedSearchFieldState extends State<DebouncedSearchField> {
  final _controller = TextEditingController();
  Timer? _timer;
  String _sent = '';
  bool _invalidated = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onValueChanged);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller
      ..removeListener(_onValueChanged)
      ..dispose();
    super.dispose();
  }

  bool get _composing {
    final composing = _controller.value.composing;
    return composing.isValid && !composing.isCollapsed;
  }

  void _onValueChanged() {
    _timer?.cancel();
    final text = _controller.text.trim();
    // 조합 중에도 이전 응답과 기존 선택 동작은 즉시 무효화한다.
    if (text != _sent && !_invalidated && widget.onPending != null) {
      _invalidated = true;
      widget.onPending!();
    }
    if (_composing || (text == _sent && !_invalidated)) {
      return;
    }
    _timer = Timer(widget.debounce, () => _send(text));
  }

  void _send(String text) {
    _timer?.cancel();
    if (!mounted || (text == _sent && !_invalidated)) {
      return;
    }
    _invalidated = false;
    _sent = text;
    widget.onSearch(text);
  }

  void _submitNow() => _send(_controller.text.trim());

  void _clear() {
    _controller.clear();
    _send('');
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: TextField(
        key: const Key('search-field'),
        controller: _controller,
        maxLength: DebouncedSearchField.maxLength,
        buildCounter: (
          context, {
          required currentLength,
          required isFocused,
          required maxLength,
        }) => null,
        textInputAction: TextInputAction.search,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        onSubmitted: (_) => _submitNow(),
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          border: const OutlineInputBorder(),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (context, value, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (value.text.isNotEmpty)
                  IconButton(
                    key: const Key('search-clear'),
                    tooltip: '검색어 지우기',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    icon: const Icon(Icons.close),
                    onPressed: _clear,
                  ),
                IconButton(
                  key: const Key('search-submit'),
                  tooltip: '검색',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: const Icon(Icons.search),
                  onPressed: _submitNow,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
