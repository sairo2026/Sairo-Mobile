import 'package:dio/dio.dart' show CancelToken, FormData;
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api_error.dart';
import '../../core/error_messages.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_scope.dart';
import '../customers/customer_api.dart';
import '../customers/customer_detail_screen.dart';
import 'property_api.dart';
import 'property_editor.dart';
import 'property_gallery.dart';
import 'property_photo_picker.dart';

/// 매물 상세. 사용자 정의 항목·방문·계약은 이번 화면에서 보이지 않는다.
class PropertyDetailScreen extends StatefulWidget {
  const PropertyDetailScreen({
    super.key,
    required this.propertyId,
    required this.repository,
    required this.customers,
    this.pickPhoto = choosePropertyPhoto,
  });

  final int propertyId;
  final PropertyRepository repository;
  final CustomerRepository customers;
  final Future<FormData?> Function() pickPhoto;

  @override
  State<PropertyDetailScreen> createState() => _PropertyDetailScreenState();
}

class _PropertyDetailScreenState extends State<PropertyDetailScreen> {
  late final ResourceState<PropertyDetail> _state = ResourceState(
    fetch: (CancelToken cancel) =>
        widget.repository.detail(widget.propertyId, cancel),
  );

  bool _addingPhoto = false;
  PropertyDetail? _unconfirmedBefore;
  String? _photoMessage;
  CancelToken? _uploadToken;

  Future<void> _addPhoto(PropertyDetail current) async {
    final session = SessionScope.maybeOf(context);
    if (_addingPhoto ||
        _unconfirmedBefore != null ||
        session == null ||
        _state.loading ||
        !canEditProperty(context, current)) {
      return;
    }
    setState(() {
      _addingPhoto = true;
      _photoMessage = null;
    });
    var sent = false;
    int? uploaded;
    try {
      final file = await widget.pickPhoto();
      if (!mounted ||
          file == null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('선택한 사진을 등록할까요?'),
          content: const Text('사진에 얼굴, 연락처, 신분증 등 불필요한 개인정보가 없는지 확인해 주세요.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('사진 등록'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final now = SessionScope.maybeOf(context);
      if (now == null ||
          !now.continuesAccessOf(session) ||
          !canEditProperty(context, current) ||
          current != _state.value ||
          _state.loading ||
          _state.error != null ||
          ModalRoute.of(context)?.isCurrent != true) {
        _photoMessage = '매물 또는 권한이 변경됐습니다. 다시 조회하고 선택해 주세요.';
        return;
      }
      final token = _uploadToken = CancelToken();
      sent = true;
      uploaded = await widget.repository.uploadPhoto(current, file, token);
      _photoMessage = '사진을 등록했습니다.';
    } catch (error) {
      if (!mounted) return;
      if (!sent) {
        _photoMessage = '사진을 열 수 없습니다. 10MB 이하의 JPG, PNG, WebP 파일을 선택해 주세요.';
      } else if (error is ApiError && !error.isWriteOutcomeUnknown) {
        _photoMessage = describeWriteError(error).message;
      } else {
        _unconfirmedBefore = current;
        _photoMessage = '등록 결과를 확인하지 못했습니다. 사진 목록을 확인하기 전에는 다시 등록하지 마세요.';
      }
    } finally {
      if (mounted && sent) {
        await _state.load();
        if (mounted && uploaded != null &&
            (_state.error != null || _state.value?.photos.any((p) => p?.id == uploaded) != true)) {
          _photoMessage = '사진 등록을 확인했습니다. 미리보기를 열 수 없어 다시 조회가 필요합니다. 같은 사진을 다시 올리지 마세요.';
        }
      }
      if (mounted) setState(() => _addingPhoto = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _state.load();
  }

  Future<void> _openCustomer(int id) async {
    if (_state.loading || _state.error != null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            CustomerDetailScreen(customerId: id, repository: widget.customers),
      ),
    );
    // 고객명 수정 또는 접근 권한 변경을 매물의 연결 목록에도 반영한다.
    if (mounted && !lacksPropertyAndCustomerAccess(context)) {
      await _state.load();
    }
  }

  @override
  void dispose() {
    _uploadToken?.cancel();
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (lacksPropertyAndCustomerAccess(context)) {
      return const NoAccessScreen(title: '매물 상세');
    }
    return PopScope(
      canPop: !_addingPhoto,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('매물 상세'),
          actions: [
            ListenableBuilder(
              listenable: _state,
              builder: (context, _) {
                final item = _state.value;
                final session = SessionScope.maybeOf(context);
                if (session == null ||
                    item == null ||
                    _state.loading ||
                    _state.error != null ||
                    _addingPhoto ||
                    !canEditProperty(context, item)) {
                  return const SizedBox.shrink();
                }
                return TextButton(
                  onPressed: () async {
                    await Navigator.of(context).push<int>(
                      MaterialPageRoute<int>(
                        builder: (_) => PropertyEditor(
                          session: session,
                          repository: widget.repository,
                          customers: widget.customers,
                          property: item,
                        ),
                      ),
                    );
                    if (mounted &&
                        !lacksPropertyAndCustomerAccess(this.context)) {
                      await _state.load();
                    }
                  },
                  child: const Text('수정'),
                );
              },
            ),
          ],
        ),
        body: AbsorbPointer(
          absorbing: _addingPhoto,
          child: SafeArea(
            child: ListenableBuilder(
              listenable: _state,
              builder: (context, _) {
                final property = _state.value;
                final error = _state.error;
                if (property != null && error == null) {
                  if (property.officeId !=
                      SessionScope.maybeOf(context)?.officeId) {
                    return const NoAccessScreen(title: '매물 상세');
                  }
                  return RefreshIndicator(
                    onRefresh: _state.load,
                    child: _Body(
                      property: property,
                      upload: canEditProperty(context, property)
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_photoMessage != null) Text(_photoMessage!),
                                if (_addingPhoto)
                                  const Text('사진을 선택하거나 등록하는 중입니다.')
                                else if (_unconfirmedBefore != null)
                                  TextButton(
                                    onPressed:
                                        _state.loading ||
                                            _state.error != null ||
                                            identical(
                                              _unconfirmedBefore,
                                              _state.value,
                                            )
                                        ? null
                                        : () => setState(() {
                                            _unconfirmedBefore = null;
                                            _photoMessage = null;
                                          }),
                                    child: const Text('사진 목록을 확인했습니다'),
                                  )
                                else if (property.photos.length < 20)
                                  OutlinedButton(
                                    onPressed: _state.loading
                                        ? null
                                        : () => _addPhoto(property),
                                    child: const Text('사진 추가'),
                                  )
                                else
                                  const Text('사진은 20장까지 등록할 수 있습니다.'),
                              ],
                            )
                          : null,
                      refresh: _state.load,
                      openCustomer: _state.loading ? null : _openCustomer,
                    ),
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
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.property,
    required this.upload,
    required this.openCustomer,
    required this.refresh,
  });
  final Future<void> Function() refresh;

  final ValueChanged<int>? openCustomer;

  final PropertyDetail property;
  final Widget? upload;

  Widget _partyCard(PropertyParty party) {
    final id = party.customerId;
    final open = openCustomer;
    final label = Text(
      [
        party.customerName,
        if (party.roleLabel != null) party.roleLabel!,
        '${formatCalendarDate(party.startDate)}부터'
            '${party.endDate == null ? '' : ' ${formatCalendarDate(party.endDate!)}까지'}',
      ].join(' · '),
    );
    // 이름으로 고객을 추정하거나 전화번호를 미리 불러오지 않는다.
    final onTap = id != null && open != null && party.roleLabel != null
        ? () => open(id)
        : null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SectionCard(
        onTap: onTap,
        child: onTap == null
            ? label
            : Row(
                children: [
                  Expanded(child: label),
                  const Icon(Icons.chevron_right, semanticLabel: '고객 상세 보기'),
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final address = [
      property.address,
      property.addressDetail,
    ].whereType<String>().join(' ');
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
          InfoRow(label: '전용면적', value: formatArea(property.exclusiveAreaSqm!)),
        if (property.landAreaSqm != null)
          InfoRow(label: '대지면적', value: formatArea(property.landAreaSqm!)),
        if (property.grossFloorAreaSqm != null)
          InfoRow(label: '연면적', value: formatArea(property.grossFloorAreaSqm!)),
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
            value: formatCalendarDate(property.leaseEndDate!),
          ),
        if (offers.isNotEmpty) ...[
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(
              '거래 제안',
              style: Theme.of(context).textTheme.titleMedium,
            ),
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
            child: Text(
              '소유자·점유자',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          for (final party in property.parties) _partyCard(party),
        ],
        if (property.photos.isNotEmpty &&
            property.officeId != null &&
            SessionScope.maybeOf(context)?.identityKnown == true)
          PropertyGallery(
            key: ObjectKey(property),
            photos: property.photos,
            refresh: refresh,
          ),
        ?upload,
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
