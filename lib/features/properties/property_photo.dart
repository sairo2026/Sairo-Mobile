import 'dart:io';
import 'dart:typed_data';

import '../../core/api_error.dart';
import '../../core/wire.dart';

const propertyPhotoMaxBytes = 10 * 1024 * 1024;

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

  static PropertyPhoto? parse(
    Object? raw, {
    required int propertyId,
    required int? officeId,
  }) {
    if (officeId == null ||
        raw is! Map<String, dynamic> ||
        raw['officeId'] != officeId) {
      return null;
    }
    final id = raw['photoId'];
    final DateTime? expires;
    try {
      expires = optInstant(raw, 'urlExpiresAt');
    } on ApiError {
      return null;
    }
    if (raw['url'] is! String) return null;
    final uri = Uri.tryParse(raw['url'] as String);
    if (id is! int ||
        id < 1 ||
        expires == null ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        !_host.hasMatch(uri.host) ||
        uri.path != '/${raw['objectKey']}' ||
        !uri.path.startsWith('/properties/$propertyId/') ||
        !_object.hasMatch(uri.pathSegments.last) ||
        uri.pathSegments.length != 3 ||
        !uri.query.contains(
          RegExp(r'(?:^|&)X-Amz-Signature=[a-f0-9]{64}(?:&|$)'),
        )) {
      return null;
    }
    return PropertyPhoto._(
      id,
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
