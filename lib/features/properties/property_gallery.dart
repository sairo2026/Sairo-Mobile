import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'property_photo.dart';

class PropertyGallery extends StatefulWidget {
  const PropertyGallery({
    super.key,
    required this.photos,
    required this.refresh,
  });
  final List<PropertyPhoto?> photos;
  final Future<void> Function() refresh;

  @override
  State<PropertyGallery> createState() => _PropertyGalleryState();
}

class _PropertyGalleryState extends State<PropertyGallery> {
  PropertyPhoto? _selected;

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '매물 사진 ${widget.photos.length}장',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton(onPressed: widget.refresh, child: const Text('다시 불러오기')),
          ],
        ),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: widget.photos.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final photo = widget.photos[index];
              return SizedBox(
                width: 96,
                child: photo == null
                    ? const Center(child: Text('확인 불가'))
                    : Semantics(
                        label: '${index + 1}번째 사진 확대',
                        button: true,
                        child: InkWell(
                          onTap: () => setState(() => _selected = photo),
                          child: _Frame(
                            key: ObjectKey(photo),
                            photo: photo,
                            full: false,
                          ),
                        ),
                      ),
              );
            },
          ),
        ),
        if (selected != null && widget.photos.contains(selected)) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 320,
            child: InteractiveViewer(
              key: ObjectKey(selected),
              maxScale: 5,
              child: _Frame(photo: selected, full: true),
            ),
          ),
          if (selected.description != null) Text(selected.description!),
          TextButton(
            onPressed: () => setState(() => _selected = null),
            child: const Text('확대 닫기'),
          ),
        ],
      ],
    );
  }
}

/// 원본 주소와 사본을 이미지 캐시에 남기지 않는다.
class _Frame extends StatefulWidget {
  const _Frame({super.key, required this.photo, required this.full});
  final PropertyPhoto photo;
  final bool full;
  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  ui.Image? _image;
  bool _failed = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await widget.photo
          .read(_client)
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      final limit = widget.full ? 1600 : 240;
      final buffer = await ui.ImmutableBuffer.fromUint8List(data);
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (w, h) {
          if (w * h > 48000000) throw const FormatException();
          if (w <= limit && h <= limit) return const ui.TargetImageSize();
          return w >= h
              ? ui.TargetImageSize(width: limit)
              : ui.TargetImageSize(height: limit);
        },
      );
      try {
        final image = (await codec.getNextFrame()).image;
        if (!mounted) {
          image.dispose();
          return;
        }
        setState(() => _image = image);
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _client.close(force: true);
    }
  }

  @override
  void dispose() {
    _client.close(force: true);
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const Center(child: Text('사진을 다시\n불러오세요.'));
    if (_image == null) return const Center(child: CircularProgressIndicator());
    return RawImage(
      image: _image,
      fit: widget.full ? BoxFit.contain : BoxFit.cover,
    );
  }
}
