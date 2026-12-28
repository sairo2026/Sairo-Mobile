import 'package:dio/dio.dart' show CancelToken;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';
import '../auth/session_info.dart';

enum RecordKind {
  contracts('계약 관리', '계약 상세'),
  subscription('구독 상태 보기', '구독 상태'),
  privacy('내 개인정보 요청', '개인정보 요청 상세');

  const RecordKind(this.label, this.title);
  final String label, title;

  bool allowed(SessionInfo session) {
    if (!session.identityKnown ||
        session.reconsentRequired ||
        session.accessCondition == null) {
      return false;
    }
    if (this == privacy) {
      return true;
    }
    if (session.officeId == null || session.legalNoticePending) {
      return false;
    }
    if (this == contracts) {
      return session.canViewPropertiesAndCustomers;
    }
    return session.role == OfficeRole.owner &&
        (session.canViewBusinessData ||
            session.accessCondition == AccessCondition.verifiedUnpaid);
  }
}

enum ContractSearch {
  address('매물 주소', 'propertyAddress'),
  party('계약 당사자', 'partyName');

  const ContractSearch(this.label, this.field);
  final String label, field;
}

typedef RecordEntry = ({int id, String title, String subtitle});
typedef RecordDetails = ({String heading, Map<String, String> fields});

/// 명시적으로 표시할 항목만 읽는다. 카드·연락처·인증 값은 보관하지 않는다.
class RecordRepository {
  RecordRepository(this._client, this.session);
  final ApiClient _client;
  final SessionInfo session;

  static const _pageSize = 25;

  void _require(RecordKind kind, SessionInfo active) {
    if (!kind.allowed(active) ||
        !kind.allowed(session) ||
        !active.continuesAccessOf(session)) {
      throw const ApiError(statusCode: 403, code: 'FORBIDDEN', message: '');
    }
  }

  void _validateOffice(Json row) {
    if (reqId(row, 'officeId') != session.officeId) {
      throw ApiError.contract();
    }
  }

  Future<PageResult<RecordEntry>> list({
    required RecordKind kind,
    required SessionInfo active,
    required int page,
    required CancelToken cancel,
    ContractSearch search = ContractSearch.address,
    String keyword = '',
  }) async {
    _require(kind, active);
    final contracts = kind == RecordKind.contracts;
    if (kind == RecordKind.subscription ||
        page < 0 ||
        (!contracts && keyword.isNotEmpty) ||
        keyword.trim().length > 100) {
      throw ApiError.contract();
    }
    final pagination = {'page': page, 'size': _pageSize};
    // 당사자 이름과 주소는 요청 본문으로만 보낸다.
    final response = contracts
        ? await _client.send(
            'POST',
            '/api/contracts/search',
            data: {
              'criteria': {
                if (keyword.trim().isNotEmpty) search.field: keyword.trim(),
              },
              ...pagination,
            },
            requireXsrf: true,
            cancelToken: cancel,
          )
        : await _client.send(
            'GET',
            '/api/privacy-requests/me',
            query: pagination,
            cancelToken: cancel,
          );
    final raw = asObject(response.data);
    final total = reqCount(raw, 'totalElements');
    final rows = reqList(raw, 'items', asObject);
    final offset = page * _pageSize;
    if (response.statusCode != 200 ||
        reqCount(raw, 'page') != page ||
        reqCount(raw, 'size') != _pageSize ||
        rows.length != (total - offset).clamp(0, _pageSize)) {
      throw ApiError.contract();
    }
    final entries = <RecordEntry>[];
    for (final row in rows) {
      if (contracts) {
        _validateOffice(row);
      }
      entries.add(contracts ? _contractEntry(row) : _privacyEntry(row));
    }
    if (entries.map((e) => e.id).toSet().length != entries.length) {
      throw ApiError.contract();
    }
    final more = offset + rows.length < total;
    return PageResult(
      items: entries,
      total: total,
      hasNext: more,
      nextToken: more ? '${page + 1}' : null,
    );
  }

  Future<RecordDetails> detail(
    RecordKind kind,
    SessionInfo active,
    int? id,
    CancelToken cancel,
  ) async {
    _require(kind, active);
    if (kind == RecordKind.subscription ? id != null : id == null || id <= 0) {
      throw ApiError.contract();
    }
    final path = switch (kind) {
      RecordKind.contracts => '/api/contracts/$id',
      RecordKind.subscription => '/api/subscriptions/current',
      RecordKind.privacy => '/api/privacy-requests/$id',
    };
    final response = await _client.send('GET', path, cancelToken: cancel);
    final row = asObject(response.data);
    if (response.statusCode != 200) {
      throw ApiError.contract();
    }
    if (kind != RecordKind.privacy) {
      _validateOffice(row);
    }
    if (kind == RecordKind.subscription) {
      return _subscription(row);
    }
    if (reqId(row, kind == RecordKind.privacy ? 'requestId' : 'contractId') !=
        id) {
      throw ApiError.contract();
    }
    return kind == RecordKind.privacy ? _privacy(row) : _contract(row);
  }
}

String _label(Json row, String key, Map<String, String> labels) =>
    labels[reqString(row, key)] ?? '확인 필요';

String _amount(int value) => '${formatCount(value)}원';

void _time(Map<String, String> fields, Json row, String key, String label) {
  final value = optInstant(row, key);
  if (value != null) {
    fields[label] = formatKstDateTime(value);
  }
}

RecordDetails _subscription(Json row) {
  const statuses = {
    'PRE_PAYMENT': '결제 전',
    'TRIAL': '무료 체험',
    'ACTIVE': '이용 중',
    'PAST_DUE_GRACE': '미납 유예',
    'PAST_DUE_RESTRICTED': '미납 제한',
    'SUSPENDED': '이용 정지',
    'ENDED': '종료',
  };
  const plans = {
    'SOLO': '1인',
    'TEAM': '다인',
    'ENTERPRISE': '기업',
    'PERSONAL': '개인',
    'PRO': '프로',
    'BUSINESS': '비즈니스',
    'BUSINESS_MAX': '비즈니스 맥스',
  };
  final first = row['status'] == 'PRE_PAYMENT';
  final fields = {
    '이용 구분': _label(row, 'plan', plans),
    '구성원': '${formatCount(reqCount(row, 'memberCount'))}명',
  };
  _time(fields, row, 'trialEndsAt', '체험 종료');
  _time(fields, row, 'currentPeriodEnd', '현재 이용 기간 종료');
  _time(fields, row, 'cancellationEffectiveAt', '해지 예정');
  _time(fields, row, 'returnPeriodEndsAt', '자료 반환 기간 종료');
  if (first) {
    _time(fields, row, 'firstBillingScheduledAt', '첫 청구 예정');
  }
  _time(fields, row, 'nextChargeAt', '다음 결제 예정');
  final amount = optAmount(row, 'nextChargeAmount');
  final breakdown = row['nextChargeBreakdown'];
  if (breakdown != null) {
    final parts = asObject(breakdown);
    final supply = reqCount(parts, 'supplyAmount');
    final vat = reqCount(parts, 'vatAmount');
    if (reqCount(parts, 'totalAmount') != amount || amount != supply + vat) {
      throw ApiError.contract();
    }
    fields['공급가액'] = _amount(supply);
    fields['부가세'] = _amount(vat);
  }
  fields[first ? '첫 결제 금액' : '다음 결제 금액'] = amount == null
      ? '금액 미제공'
      : _amount(amount);
  fields['미납액'] = _amount(reqCount(row, 'outstandingAmount'));
  _time(fields, row, 'pastDueSince', '미납 시작');
  _time(fields, row, 'restrictedAt', '이용 제한 시점');
  _time(fields, row, 'terminationAt', '미납에 따른 구독 종료 시점');
  return (heading: _label(row, 'status', statuses), fields: fields);
}

const _privacyTypes = {
  'ACCESS': '열람',
  'CORRECTION': '정정',
  'DELETION': '삭제',
  'SUSPENSION': '처리정지',
  'WITHDRAWAL': '동의 철회',
  'PORTABILITY': '이전',
};
const _privacyStatuses = {
  'RECEIVED': '접수',
  'FORWARDED': '사무소 전달',
  'WAITING_FOR_INFO': '보완 대기',
  'REVIEWING': '검토 중',
  'APPROVED': '승인',
  'PARTIALLY_RESTRICTED': '일부 제한',
  'EXECUTING': '처리 중',
  'COMPLETED': '완료',
  'REJECTED': '거절',
};

RecordEntry _privacyEntry(Json row) => (
  id: reqId(row, 'requestId'),
  title:
      '${_label(row, 'requestType', _privacyTypes)} 요청 · ${_label(row, 'status', _privacyStatuses)}',
  subtitle: '접수 ${formatKstDateTime(reqInstant(row, 'receivedAt'))}',
);

RecordDetails _privacy(Json row) {
  final entry = _privacyEntry(row);
  final fields = {
    '접수 번호': '${entry.id}',
    '접수 시각': formatKstDateTime(reqInstant(row, 'receivedAt')),
    '법정 처리 기한': formatKstDateTime(reqInstant(row, 'legalDueAt')),
    '본인 확인': _label(row, 'identityStatus', const {
      'PENDING': '확인 중',
      'VERIFIED': '확인됨',
      'FAILED': '확인 실패',
    }),
  };
  _time(fields, row, 'completedAt', '처리 완료');
  final office = optString(row, 'responsibleOfficeName');
  final reason = optString(row, 'decisionReason');
  if (office != null) {
    fields['담당 사무소'] = office;
  }
  if (reason != null) {
    fields['결정 사유'] = reason;
  }
  if (row['status'] == 'WAITING_FOR_INFO') {
    final request = optString(row, 'supplementRequest');
    if (request != null) {
      fields['보완 요청'] = request;
    }
  }
  return (heading: entry.title, fields: fields);
}

const _deals = {'SALE': '매매', 'JEONSE': '전세', 'MONTHLY': '월세'};
const _contractStatuses = {
  'DRAFT': '초안',
  'SIGNED': '체결',
  'ENDED': '종료',
  'TERMINATED': '해제',
  'CANCELLED': '취소',
  'VOID': '무효',
};

RecordEntry _contractEntry(Json row) {
  final due = optDate(row, 'leaseEndDate');
  return (
    id: reqId(row, 'contractId'),
    title: reqText(row, 'propertyAddress'),
    subtitle: [
      _label(row, 'dealType', _deals),
      _label(row, 'contractStatus', _contractStatuses),
      if (due != null) '만기 ${formatCalendarDate(due)}',
    ].join(' · '),
  );
}

RecordDetails _contract(Json row) {
  final fields = {
    '거래 종류': _label(row, 'dealType', _deals),
    '계약 상태': _label(row, 'contractStatus', _contractStatuses),
    '잔금 상태': _label(row, 'settlementStatus', const {
      'UNDECIDED': '미정',
      'SCHEDULED': '예정',
      'PARTIAL': '일부 정산',
      'COMPLETE': '완료',
      'NONE': '없음',
    }),
  };
  final lease = optString(row, 'leasePeriodStatus');
  if (lease != null) {
    fields['임대 기간'] =
        const {
          'BEFORE_START': '시작 전',
          'IN_PROGRESS': '기간 중',
          'MATURITY_CONFIRMATION_NEEDED': '만기 도래·확인 필요',
        }[lease] ??
        '확인 필요';
  }
  final manager = optString(row, 'managingMemberName');
  if (manager != null) {
    fields['담당자'] = manager;
  }
  final sale = row['dealType'] == 'SALE';
  if (!_deals.containsKey(row['dealType'])) {
    throw ApiError.contract();
  }
  for (final entry in {
    'sellerLandlordParties': sale ? '매도인' : '임대인',
    'buyerTenantParties': sale ? '매수인' : '임차인',
  }.entries) {
    final names = reqList(
      row,
      entry.key,
      (item) => reqText(asObject(item), 'name'),
    );
    if (names.isNotEmpty) {
      fields[entry.value] = names.join(', ');
    }
  }
  for (final entry in const {
    'salePrice': '매매가',
    'depositAmount': '보증금',
    'monthlyRentAmount': '월세',
  }.entries) {
    final amount = optAmount(row, entry.key);
    if (amount != null) {
      fields[entry.value] = _amount(amount);
    }
  }
  for (final entry in const {
    'signedDate': '계약일',
    'balanceDueDate': '잔금 예정일',
    'leaseStartDate': '임대 시작일',
    'leaseEndDate': '임대 만기일',
  }.entries) {
    final date = optDate(row, entry.key);
    if (date != null) {
      fields[entry.value] = formatCalendarDate(date);
    }
  }
  fields['미제출 후속 업무'] = '${reqCount(row, 'openFollowupTaskCount')}건';
  return (heading: reqText(row, 'propertyAddress'), fields: fields);
}
