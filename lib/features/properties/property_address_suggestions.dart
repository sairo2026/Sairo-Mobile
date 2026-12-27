import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import 'property_api.dart';

/// 기본주소에 직접 입력한 검색어만 사용한다. 상세 주소와 저장된 값은 검색하지 않는다.
class PropertyAddressSuggestions extends StatefulWidget {
  const PropertyAddressSuggestions({
    super.key,
    required this.controller,
    required this.repository,
    required this.onSelected,
    required this.locked,
  });

  final TextEditingController controller;
  final PropertyRepository repository;
  final VoidCallback onSelected;
  final bool locked;

  @override
  State<PropertyAddressSuggestions> createState() =>
      _PropertyAddressSuggestionsState();
}

class _PropertyAddressSuggestionsState
    extends State<PropertyAddressSuggestions> {
  Timer? _timer;
  CancelToken? _request;
  List<AddressCandidate> _items = const [];
  String? _hint;
  bool _retryable = false;
  bool _selecting = false;
  DateTime? _limitedUntil;
  late String _text;
  bool _composing = false;

  @override
  void initState() {
    super.initState();
    _text = widget.controller.text;
    widget.controller.addListener(_input);
  }

  @override
  void didUpdateWidget(PropertyAddressSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_input);
      widget.controller.addListener(_input);
    }
    if (widget.locked || oldWidget.controller != widget.controller) {
      _reset();
      _text = widget.controller.text;
    }
  }

  void _reset() {
    _timer?.cancel();
    _request?.cancel();
    _request = null;
    _items = const [];
    _hint = null;
    _retryable = false;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_input);
    _reset();
    super.dispose();
  }

  void _input() {
    if (_selecting || widget.locked) return;
    final value = widget.controller.value;
    final composing = value.composing.isValid && !value.composing.isCollapsed;
    if (_text == value.text && _composing == composing) return;
    _composing = composing;
    _text = value.text;
    setState(_reset);
    if (composing) return;
    final query = _text.trim();
    if (query.length < 2) return;
    if (query.length > 100 ||
        !RegExp(r'^[\p{L}\p{N} ()-]+$', unicode: true).hasMatch(query) ||
        !RegExp(r'\p{L}', unicode: true).hasMatch(query)) {
      setState(
        () => _hint = '주소 검색은 글자가 포함된 100자 이내의 기본 주소를 사용합니다. 직접 입력해도 됩니다.',
      );
      return;
    }
    _timer = Timer(const Duration(milliseconds: 400), () => _search(query));
  }

  Future<void> _search(String query) async {
    if (!mounted ||
        widget.locked ||
        _request != null ||
        widget.controller.text.trim() != query) {
      return;
    }
    final wait = _limitedUntil;
    if (wait != null && DateTime.now().isBefore(wait)) {
      _rateLimited();
      return;
    }
    final token = _request = CancelToken();
    setState(() {
      _hint = '주소를 찾고 있습니다.';
      _retryable = false;
    });
    try {
      final result = await widget.repository.searchAddresses(query, token);
      if (!mounted || token.isCancelled) return;
      setState(() {
        _items = result;
        _hint = result.isEmpty ? '주소 후보가 없습니다. 검색어를 바꾸거나 직접 입력해 주세요.' : null;
      });
    } on RequestCancelledException {
      if (mounted && !token.isCancelled) {
        setState(() => _hint = '검색이 중단되었습니다. 주소를 직접 입력해 주세요.');
      }
    } on ApiError catch (error) {
      if (!mounted || token.isCancelled) return;
      if (error.isRateLimited) {
        final seconds = error.retryAfterSeconds;
        _limitedUntil = DateTime.now().add(
          Duration(
            seconds: seconds != null && seconds > 0
                ? seconds.clamp(1, 86400).toInt()
                : 60,
          ),
        );
        _rateLimited();
      } else {
        setState(() {
          _hint = error.statusCode == 403
              ? '주소 검색 권한이 없습니다. 주소를 직접 입력해 주세요.'
              : '지금은 주소를 검색할 수 없습니다. 직접 입력해 주세요.';
          _retryable = error.isNetworkError || error.statusCode >= 500;
        });
      }
    } finally {
      if (identical(_request, token)) _request = null;
    }
  }

  void _rateLimited() {
    setState(() {
      _hint = '주소 검색이 잠시 제한되었습니다. 직접 입력하거나 잠시 후 다시 시도해 주세요.';
      _retryable = true;
    });
  }

  void _choose(AddressCandidate item) {
    if (widget.locked ||
        !_items.contains(item) ||
        widget.controller.text != _text) {
      return;
    }
    _selecting = true;
    _text = item.road;
    widget.controller.value = TextEditingValue(
      text: _text,
      selection: TextSelection.collapsed(offset: _text.length),
    );
    _selecting = false;
    setState(_reset);
    widget.onSelected();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.locked) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_hint != null) Semantics(liveRegion: true, child: Text(_hint!)),
        if (_retryable)
          TextButton(
            onPressed: () => _search(_text.trim()),
            child: const Text('주소 검색 다시 시도'),
          ),
        for (final item in _items)
          TextButton(
            onPressed: () => _choose(item),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.road),
                if (item.jibun != null) Text('지번 ${item.jibun}'),
              ],
            ),
          ),
      ],
    );
  }
}
