import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_scope.dart';
import 'customer_api.dart';
import 'customer_editor.dart';
import 'customer_phone.dart';

/// 연락처는 사용자가 직접 선택했을 때만 기기의 전화 앱으로 전달한다.
class CustomerDetailScreen extends StatefulWidget {
  const CustomerDetailScreen({
    super.key,
    required this.customerId,
    required this.repository,
  });

  final int customerId;
  final CustomerRepository repository;

  @override
  State<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends State<CustomerDetailScreen> {
  late final ResourceState<CustomerDetail> _state = ResourceState(
    fetch: (CancelToken cancel) =>
        widget.repository.detail(widget.customerId, cancel),
  );

  @override
  void initState() {
    super.initState();
    _state.load();
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (lacksPropertyAndCustomerAccess(context)) {
      return const NoAccessScreen(title: '고객 상세');
    }
    return Scaffold(
      appBar: AppBar(title: const Text('고객 상세'), actions: [
        ListenableBuilder(listenable: _state, builder: (context, _) {
          final customer = _state.value;
          if (customer == null || _state.error != null || _state.loading ||
              !canEditCustomer(context, customer)) {
            return const SizedBox.shrink();
          }
          return TextButton(onPressed: () async {
            await Navigator.of(context).push<int>(MaterialPageRoute<int>(
              builder: (_) => CustomerEditor(repository: widget.repository, customer: customer),
            ));
            if (mounted) _state.load();
          }, child: const Text('수정'));
        }),
      ]),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _state,
          builder: (context, _) {
            final customer = _state.value;
            final error = _state.error;
            if (customer != null && error == null) {
              final office = SessionScope.maybeOf(context)?.officeId;
              if (office != null && customer.officeId != null && customer.officeId != office) {
                return const NoAccessScreen(title: '고객 상세');
              }
              return RefreshIndicator(
                onRefresh: _state.load,
                child: _Body(customer: customer),
              );
            }
            if (error != null) {
              return ErrorView(
                error: error,
                onRetry: classifyError(error) == ErrorKind.forbidden
                    ? null
                    : _state.load,
              );
            }
            return const LoadingView();
          },
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.customer});

  final CustomerDetail customer;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.maybeOf(context);
    final canDial = session != null && session.canViewPropertiesAndCustomers &&
        session.officeId != null && customer.officeId == session.officeId &&
        customer.status == 'ACTIVE' && !customer.archived;
    final roles = [
      for (final role in customer.roles)
        if (customerRoleLabel(role) != null) customerRoleLabel(role)!,
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        Semantics(
          header: true,
          child: Text(
            customer.name,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          customer.isCorporation ? '법인' : '개인',
          style: const TextStyle(color: SairoColors.ink2),
        ),
        if (customer.merged) ...[
          const SizedBox(height: 12),
          const SectionCard(
            child: Text('다른 고객과 합쳐진 고객입니다. 최신 내용은 합쳐진 고객에서 확인해 주세요.'),
          ),
        ] else if (customer.archived) ...[
          const SizedBox(height: 12),
          const SectionCard(child: Text('보관된 고객입니다.')),
        ],
        const SizedBox(height: 12),
        InfoRow(label: '연락처', value: customer.phone ?? '등록된 연락처가 없습니다'),
        if (customer.secondaryPhone != null)
          InfoRow(label: '보조 연락처', value: customer.secondaryPhone!),
        if (canDial)
          Wrap(spacing: 8, children: [
            CustomerPhoneButton(phone: customer.phone, label: '전화 걸기'),
            CustomerPhoneButton(phone: customer.secondaryPhone, label: '보조 연락처로 전화'),
          ]),
        if (customer.email != null)
          InfoRow(label: '이메일', value: customer.email!),
        if (roles.isNotEmpty) InfoRow(label: '구분', value: roles.join(', ')),
        if (customer.memo != null) ...[
          const SizedBox(height: 8),
          const Text('메모', style: TextStyle(color: SairoColors.ink2)),
          const SizedBox(height: 4),
          Text(customer.memo!),
        ],
        if (customer.relatedProperties.isNotEmpty) ...[
          const SizedBox(height: 24),
          Semantics(
            header: true,
            child: Text('연결된 매물',
                style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final property in customer.relatedProperties)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SectionCard(
                child: Text(
                  property.roleLabel == null
                      ? property.propertyName
                      : '${property.propertyName} · ${property.roleLabel}',
                ),
              ),
            ),
        ],
        if (customer.tasks.isNotEmpty) ...[
          const SizedBox(height: 24),
          Semantics(
            header: true,
            child: Text('관련 업무',
                style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final task in customer.tasks)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(task.title,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      [
                        '${formatCalendarDate(task.dueDate)}까지',
                        if (task.statusLabel != null) task.statusLabel!,
                      ].join(' · '),
                      style: const TextStyle(color: SairoColors.ink2),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
