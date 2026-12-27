import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show DioMediaType, FormData, MultipartFile;
import 'package:file_selector/file_selector.dart';

import 'property_photo.dart';

const _formats = XTypeGroup(
  label: '매물 사진',
  extensions: ['jpg', 'jpeg', 'png', 'webp'],
  mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
  uniformTypeIdentifiers: ['public.jpeg', 'public.png', 'org.webmproject.webp'],
);

Future<FormData?> choosePropertyPhoto() async {
  final selected = await openFile(acceptedTypeGroups: const [_formats]);
  if (selected == null) return null;
  try {
    final length = await selected.length();
    if (length < 1 || length > propertyPhotoMaxBytes) {
      throw const FormatException();
    }
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in selected.openRead()) {
      if (buffer.length + chunk.length > propertyPhotoMaxBytes) {
        throw const FormatException();
      }
      buffer.add(chunk);
    }
    if (buffer.length != length) {
      throw const FormatException();
    }
    return propertyPhotoForm(buffer.takeBytes());
  } finally {
    // Android 선택기가 앱 캐시 아래 임시로 복사한 한 파일만 정리한다. 원본은 열거나 지우지 않는다.
    if (Platform.isAndroid) {
      final copy = File(selected.path);
      final folder = copy.parent;
      final generated = RegExp(
        r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
      );
      if (folder.parent.path == Directory.systemTemp.path &&
          generated.hasMatch(
            folder.uri.pathSegments.where((part) => part.isNotEmpty).last,
          )) {
        try {
          if (await FileSystemEntity.type(copy.path, followLinks: false) ==
              FileSystemEntityType.file) {
            await copy.delete();
          }
        } on FileSystemException {
          // 임시 파일은 시스템 캐시 정책을 따른다.
        }
      }
    }
  }
}

FormData propertyPhotoForm(Uint8List bytes) {
  bool starts(int offset, List<int> signature) {
    if (bytes.length < offset + signature.length) return false;
    for (int i = 0; i < signature.length; i++) {
      if (bytes[offset + i] != signature[i]) return false;
    }
    return true;
  }

  if (bytes.length > propertyPhotoMaxBytes) {
    throw const FormatException();
  }
  final String ext;
  if (starts(0, [255, 216, 255])) {
    ext = 'jpg';
  } else if (starts(0, [137, 80, 78, 71, 13, 10, 26, 10])) {
    ext = 'png';
  } else if (starts(0, 'RIFF'.codeUnits) && starts(8, 'WEBP'.codeUnits)) {
    ext = 'webp';
  } else {
    throw const FormatException();
  }
  return FormData.fromMap({
    'file': MultipartFile.fromBytes(
      bytes,
      filename: 'property.$ext',
      contentType: DioMediaType('image', ext == 'jpg' ? 'jpeg' : ext),
    ),
  });
}
