import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_scope.dart';
import 'property_api.dart';

/// 매물 상세(읽기 전용). 사진·사용자 정의 항목·방문·계약은 이번 화면에서 보이지 않는다.
class PropertyDetailScreen extends StatefulWidget {
  const PropertyDetailScreen({
    super.key,
    required this.propertyId,
    required this.repository,
  });

  final int propertyId;
  final PropertyRepository repository;

  @override
  State<PropertyDetailScreen> createState() => _PropertyDetailScreenState();
}

class _PropertyDetailScreenState extends State<PropertyDetailScreen> {
  late final ResourceState<PropertyDetail> _state = ResourceState(
    fetch: (CancelToken cancel) =>
        widget.repository.detail(widget.propertyId, cancel),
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
      return const NoAccessScreen(title: '매물 상세');
    }
    return Scaffold(
      appBar: AppBar(title: const Text('매물 상세')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _state,
          builder: (context, _) {
            final property = _state.value;
            final error = _state.error;
            if (property != null && error == null) {
              return RefreshIndicator(
                onRefresh: _state.load,
                child: _Body(property: property),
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
  const _Body({required this.property});

  final PropertyDetail property;

  @override
  Widget build(BuildContext context) {
    final address = [property.address, property.addressDetail]
        .whereType<String>()
        .join(' ');
    final occupancy = occupancyLabel(property.occupancyStatus);
    final offers = [
      for (final offer in property.offers)
        if (offer.summaryText != null) offer.summaryText!,
    ];
    final String? moveIn = property.moveInDate != null
        ? formatCalendarDate(property.moveInDate!)
        : property.moveInNegotiable
            ? '협의'
            : null;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        Semantics(
          header: true,
          child: Text(
            property.name,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
        if (property.isDraft)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              '임시저장 상태입니다.',
              style: TextStyle(
                color: SairoColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (property.archived)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: SectionCard(child: Text('보관된 매물입니다.')),
          ),
        const SizedBox(height: 12),
        if (address.isNotEmpty) InfoRow(label: '주소', value: address),
        if (property.categoryName.isNotEmpty)
          InfoRow(label: '종류', value: property.categoryName),
        if (occupancy != null) InfoRow(label: '점유 상태', value: occupancy),
        if (property.managingMemberName != null)
          InfoRow(label: '담당자', value: property.managingMemberName!),
        if (property.exclusiveAreaSqm != null)
          InfoRow(
              label: '전용면적', value: formatArea(property.exclusiveAreaSqm!)),
        if (property.supplyAreaSqm != null)
          InfoRow(label: '공급면적', value: formatArea(property.supplyAreaSqm!)),
        if (moveIn != null) InfoRow(label: '입주', value: moveIn),
        if (property.maintenanceFeeAmount != null)
          InfoRow(
            label: '관리비',
            value: property.maintenanceFeeItems == null
                ? formatWon(property.maintenanceFeeAmount)
                : '${formatWon(property.maintenanceFeeAmount)} '
                    '(${property.maintenanceFeeItems})',
          ),
        if (property.leaseEndDate != null)
          InfoRow(
              label: '임대 만기',
              value: formatCalendarDate(property.leaseEndDate!)),
        if (offers.isNotEmpty) ...[
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text('거래 제안',
                style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final offer in offers)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SectionCard(child: Text(offer)),
            ),
        ],
        if (property.parties.isNotEmpty) ...[
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text('소유자·점유자',
                style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final party in property.parties)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SectionCard(
                child: Text(
                  [
                    party.customerName,
                    if (party.roleLabel != null) party.roleLabel!,
                    '${formatCalendarDate(party.startDate)}부터'
                        '${party.endDate == null ? '' : ' ${formatCalendarDate(party.endDate!)}까지'}',
                  ].join(' · '),
                ),
              ),
            ),
        ],
        if (property.description != null) ...[
          const SizedBox(height: 16),
          const Text('설명', style: TextStyle(color: SairoColors.ink2)),
          const SizedBox(height: 4),
          Text(property.description!),
        ],
        if (property.memo != null) ...[
          const SizedBox(height: 16),
          const Text('메모', style: TextStyle(color: SairoColors.ink2)),
          const SizedBox(height: 4),
          Text(property.memo!),
        ],
      ],
    );
  }
}
