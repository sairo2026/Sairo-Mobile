import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/debounced_search_field.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/paged_list_body.dart';
import '../auth/session_scope.dart';
import '../customers/customer_api.dart';
import 'property_api.dart';
import 'property_detail_screen.dart';
import 'property_editor.dart';

/// 매물 목록. 검색어는 입력이 멈춘 뒤 요청 본문으로만 보낸다.
class PropertyListScreen extends StatefulWidget {
  const PropertyListScreen({
    super.key,
    required this.repository,
    required this.customers,
    this.selecting = false,
  });

  final PropertyRepository repository;
  final CustomerRepository customers;
  final bool selecting;

  @override
  State<PropertyListScreen> createState() => _PropertyListScreenState();
}

class _PropertyListScreenState extends State<PropertyListScreen> {
  late final PagedList<PropertySummary> _list = PagedList(
    fetch: (token, cancel) => widget.repository.list(
      keyword: _keyword,
      officeId: _officeId,
      scope: _scope,
      cursor: token,
      cancel: cancel,
    ),
    idOf: (property) => property.propertyId,
  );
  String _keyword = '';

  PropertySearchScope _scope = PropertySearchScope.all;
  bool _editing = false;
  int? _officeId;
  String? _accessKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = SessionScope.maybeOf(context);
    final key = session?.accessKey ?? 'standalone';
    if (key == _accessKey) return;
    _accessKey = key;
    _scope = PropertySearchScope.all;
    _officeId = session?.officeId;
    _editing = false;
    _keyword = '';
    if (lacksPropertyAndCustomerAccess(context)) {
      _list.invalidate();
    } else {
      _list.reload();
    }
  }

  void _pending() {
    setState(() => _editing = true);
    _list.invalidate();
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  void _search(String keyword) {
    if (lacksPropertyAndCustomerAccess(context)) return;
    setState(() {
      _editing = false;
      _keyword = keyword;
    });
    _list.reload();
  }

  Future<void> _register() async {
    final session = SessionScope.maybeOf(context);
    if (session == null || !canEditProperty(context)) return;
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => PropertyEditor(
          session: session,
          repository: widget.repository,
          customers: widget.customers,
        ),
      ),
    );
    if (!mounted) return;
    final active = SessionScope.maybeOf(context);
    if (active == null || !active.continuesAccessOf(session)) return;
    if (id == null) {
      if (!_editing) _list.reload();
      return;
    }
    await _open(id);
  }

  Future<void> _open(int propertyId) async {
    final openedWith = _accessKey;
    if (lacksPropertyAndCustomerAccess(context)) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PropertyDetailScreen(
          propertyId: propertyId,
          repository: widget.repository,
          customers: widget.customers,
        ),
      ),
    );
    if (mounted &&
        !_editing &&
        _accessKey == openedWith &&
        !lacksPropertyAndCustomerAccess(context)) {
      _list.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (lacksPropertyAndCustomerAccess(context)) {
      return const NoAccessScreen(title: '매물');
    }
    final searching = _keyword.isNotEmpty || _scope != PropertySearchScope.all;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.selecting ? '관련 매물 선택' : '매물'),
        actions: [
          if (!widget.selecting && canEditProperty(context))
            TextButton(onPressed: _register, child: const Text('매물 등록')),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            DebouncedSearchField(
              key: ValueKey(_accessKey),
              onPending: _pending,
              label: '매물 검색',
              hint: '매물명, 주소 또는 연결 고객명을 입력해 주세요.',
              onSearch: _search,
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  for (final scope in PropertySearchScope.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(scope.label),
                        selected: scope == _scope,
                        onSelected: (_) {
                          if (scope == _scope) return;
                          setState(() => _scope = scope);
                          if (!_editing) {
                            _list.reload();
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: _editing
                  ? const Center(child: Text('검색어를 입력하고 있습니다.'))
                  : PagedListBody<PropertySummary>(
                      list: _list,
                      emptyTitle: searching
                          ? '조건에 맞는 매물이 없습니다.'
                          : '등록된 매물이 없습니다.',
                      emptyBody: searching ? '검색어를 바꿔 다시 찾아 보세요.' : null,
                      itemBuilder: (context, property) => _PropertyCard(
                        property: property,
                        onTap: () {
                          if (_editing ||
                              lacksPropertyAndCustomerAccess(context)) {
                            return;
                          }
                          if (widget.selecting) {
                            Navigator.pop(context, property);
                          } else {
                            _open(property.propertyId);
                          }
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PropertyCard extends StatelessWidget {
  const _PropertyCard({required this.property, required this.onTap});

  final PropertySummary property;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final offers = [
      for (final offer in property.offers)
        if (offer.summaryText != null) offer.summaryText!,
    ];
    final occupancy = occupancyLabel(property.occupancyStatus);
    final meta = [
      if (property.categoryName.isNotEmpty) property.categoryName,
      ?occupancy,
    ].join(' · ');
    return SectionCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            property.name,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
          if (property.isDraft)
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Text(
                '임시저장',
                style: TextStyle(
                  color: SairoColors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (property.fullAddress != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                property.fullAddress!,
                style: const TextStyle(color: SairoColors.ink2),
              ),
            ),
          if (meta.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                meta,
                style: const TextStyle(color: SairoColors.ink2, fontSize: 13),
              ),
            ),
          for (final offer in offers)
            Padding(padding: const EdgeInsets.only(top: 4), child: Text(offer)),
          if (property.leaseEndDate != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '임대 만기 ${formatCalendarDate(property.leaseEndDate!)}',
                style: const TextStyle(color: SairoColors.ink2, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}
