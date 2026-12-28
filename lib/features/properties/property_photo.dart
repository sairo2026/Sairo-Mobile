import 'dart:io';
import 'dart:typed_data';

import '../../core/api_error.dart';
import '../../core/wire.dart';

const propertyPhotoMaxBytes = 10 * 1024 * 1024;

typedef StoredPhoto = ({int id, String objectKey});

class PropertyPhoto {
  const PropertyPhoto._(this.id, this.description, this._uri, this.expiresAt);

  final int id;
  final String? description;
  final Uri _uri;
  final DateTime expiresAt;

  static final _host = RegExp(
    r'^[a-z0-9][a-z0-9-]*\.s3\.ap-northeast-2\.amazonaws\.com$',
  );
  static final _object = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$',
  );

  /// 저장 대사는 사무소와 매물에 귀속된 사진 번호·객체 키를 함께 사용한다.
  /// 이 정보만으로 다운로드 주소를 열지 않는다.
  static StoredPhoto? identity(
    Object? raw, {
    required int propertyId,
    required int? officeId,
  }) {
    if (officeId == null ||
        officeId < 1 ||
        propertyId < 1 ||
        raw is! Map<String, dynamic> ||
        raw['officeId'] is! int ||
        raw['officeId'] != officeId) {
      return null;
    }
    final id = raw['photoId'];
    final key = raw['objectKey'];
    final prefix = 'properties/$propertyId/';
    if (id is! int ||
        id < 1 ||
        key is! String ||
        !key.startsWith(prefix) ||
        !_object.hasMatch(key.substring(prefix.length))) {
      return null;
    }
    return (id: id, objectKey: key);
  }

  static PropertyPhoto? parse(
    Object? raw, {
    required int propertyId,
    required int? officeId,
  }) {
    final stored = identity(raw, propertyId: propertyId, officeId: officeId);
    if (stored == null || raw is! Map<String, dynamic>) return null;
    final DateTime? expires;
    try {
      expires = optInstant(raw, 'urlExpiresAt');
    } on ApiError {
      return null;
    }
    if (raw['url'] is! String) return null;
    final uri = Uri.tryParse(raw['url'] as String);
    if (expires == null ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        !_host.hasMatch(uri.host) ||
        uri.path != '/${stored.objectKey}' ||
        !uri.path.startsWith('/properties/$propertyId/') ||
        !_object.hasMatch(uri.pathSegments.last) ||
        uri.pathSegments.length != 3 ||
        !uri.query.contains(
          RegExp(r'(?:^|&)X-Amz-Signature=[a-f0-9]{64}(?:&|$)'),
        )) {
      return null;
    }
    return PropertyPhoto._(
      stored.id,
      raw['description'] is String ? raw['description'] as String : null,
      uri,
      expires,
    );
  }

  /// 매물 세션의 쿠키, 토큰, 리디렉션, 파일 캐시를 사용하지 않는다.
  Future<Uint8List> read(HttpClient client) async {
    if (!expiresAt.isAfter(DateTime.now())) throw const FormatException();
    final request = await client.getUrl(_uri);
    request.followRedirects = false;
    final response = await request.close();
    if (response.statusCode != 200 ||
        response.contentLength > propertyPhotoMaxBytes ||
        !const {
          'image/jpeg',
          'image/png',
          'image/webp',
        }.contains(response.headers.contentType?.mimeType)) {
      throw const FormatException();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > propertyPhotoMaxBytes) {
        throw const FormatException();
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }
}
