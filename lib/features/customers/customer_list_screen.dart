import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/debounced_search_field.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/paged_list_body.dart';
import '../auth/session_scope.dart';
import 'customer_api.dart';
import 'customer_detail_screen.dart';
import 'customer_editor.dart';

/// 고객 목록. 검색어는 입력이 멈춘 뒤 요청 본문으로만 보내고, 연락처는 화면에 보이기만 한다.
class CustomerListScreen extends StatefulWidget {
  const CustomerListScreen({
    super.key,
    required this.repository,
    this.selecting = false,
  });
  final bool selecting;

  final CustomerRepository repository;

  @override
  State<CustomerListScreen> createState() => _CustomerListScreenState();
}

class _CustomerListScreenState extends State<CustomerListScreen> {
  late final PagedList<CustomerSummary> _list = PagedList(
    fetch: (token, cancel) => widget.repository.list(
      keyword: _keyword,
      officeId: _officeId,
      cursor: token,
      cancel: cancel,
    ),
    idOf: (customer) => customer.customerId,
  );
  String _keyword = '';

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

  bool _canResume(String? openedWith) =>
      mounted &&
      _accessKey == openedWith &&
      !lacksPropertyAndCustomerAccess(context);

  Future<void> _open(CustomerSummary customer) async {
    final openedWith = _accessKey;
    if (_editing || lacksPropertyAndCustomerAccess(context)) return;
    if (widget.selecting) {
      if (!customer.archived) Navigator.pop(context, customer);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CustomerDetailScreen(
          customerId: customer.customerId,
          repository: widget.repository,
        ),
      ),
    );
    if (_canResume(openedWith) && !_editing) _list.refresh();
  }

  Future<void> _create() async {
    final openedWith = _accessKey;
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => CustomerEditor(repository: widget.repository),
      ),
    );
    if (!mounted || id == null || !_canResume(openedWith)) {
      return;
    }
    if (!_editing) _list.refresh();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            CustomerDetailScreen(customerId: id, repository: widget.repository),
      ),
    );
    if (_canResume(openedWith) && !_editing) _list.refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (lacksPropertyAndCustomerAccess(context)) {
      return const NoAccessScreen(title: '고객');
    }
    final searching = _keyword.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.selecting ? '관련 고객 선택' : '고객'),
        actions: [
          if (!widget.selecting && canEditCustomer(context))
            TextButton(onPressed: _create, child: const Text('고객 등록')),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            DebouncedSearchField(
              key: ValueKey(_accessKey),
              onPending: _pending,
              label: '고객 검색',
              hint: '이름이나 연락처 일부를 입력해 주세요.',
              onSearch: _search,
            ),
            Expanded(
              child: _editing
                  ? const Center(child: Text('검색어를 입력하고 있습니다.'))
                  : PagedListBody<CustomerSummary>(
                      list: _list,
                      emptyTitle: searching
                          ? '조건에 맞는 고객이 없습니다.'
                          : '등록된 고객이 없습니다.',
                      emptyBody: searching ? '검색어를 바꿔 다시 찾아 보세요.' : null,
                      itemBuilder: (context, customer) => _CustomerCard(
                        customer: customer,
                        onTap: () => _open(customer),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomerCard extends StatelessWidget {
  const _CustomerCard({required this.customer, required this.onTap});

  final CustomerSummary customer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final roles = [
      for (final role in customer.roles)
        if (customerRoleLabel(role) != null) customerRoleLabel(role)!,
    ];
    return SectionCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            customer.name,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
          const SizedBox(height: 4),
          Text(
            customer.phone ?? '등록된 연락처가 없습니다',
            style: const TextStyle(color: SairoColors.ink2),
          ),
          if (customer.isCorporation || roles.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                [if (customer.isCorporation) '법인', ...roles].join(' · '),
                style: const TextStyle(color: SairoColors.ink2, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}
