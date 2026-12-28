import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/widgets/status_views.dart';
import '../../core/wire.dart';

typedef InstalledBuild = ({String platform, int number});

Future<InstalledBuild?> installedBuild() async {
  final platform = switch (defaultTargetPlatform) {
    TargetPlatform.android => 'ANDROID',
    TargetPlatform.iOS => 'IOS',
    _ => null,
  };
  if (platform == null) return null;
  final info = await PackageInfo.fromPlatform();
  if (!RegExp(r'^[0-9]{1,9}$').hasMatch(info.buildNumber)) return null;
  return (platform: platform, number: int.parse(info.buildNumber));
}

enum Support { current, recommended, required }

class VersionPolicy {
  const VersionPolicy(this.support, this.store, this.minimum);
  final int minimum;
  final Support support;
  final Uri? store;

  /// 응답의 경로와 앱 식별자를 확인한 뒤 정식 스토어 주소만 새로 구성한다.
  static Uri? _store(String platform, Object? raw) {
    if (raw is! String) return null;
    const android =
        'https://play.google.com/store/apps/details?id=agency.sairo.sairo_mobile';
    if (platform == 'ANDROID' && raw == android) return Uri.parse(android);
    const id = String.fromEnvironment('IOS_APP_STORE_ID');
    if (platform == 'IOS' && RegExp(r'^[0-9]{6,12}$').hasMatch(id)) {
      final url = 'https://apps.apple.com/kr/app/id$id';
      if (raw == url || raw == 'https://apps.apple.com/app/id$id') {
        return Uri.parse(url);
      }
    }
    return null;
  }

  factory VersionPolicy.read(InstalledBuild build, Object? body) {
    final json = asObject(body);
    final min = reqInt(json, 'minSupportedBuild');
    final recommended = reqInt(json, 'recommendedBuild');
    if (min < 0 || recommended < min || recommended > 999999999) {
      throw ApiError.contract();
    }
    final (support, status) = build.number < min
        ? (Support.required, 'UPDATE_REQUIRED')
        : build.number < recommended
        ? (Support.recommended, 'UPDATE_RECOMMENDED')
        : (Support.current, 'SUPPORTED');
    if (json['status'] != status) throw ApiError.contract();
    return VersionPolicy(
      support,
      _store(build.platform, json['storeUrl']),
      min,
    );
  }
}

Future<bool> _openStore(Uri store) =>
    launchUrl(store, mode: LaunchMode.externalApplication);

/// 앱 시작 때 확인한다. 필수 업데이트를 확인한 뒤 재조회가 실패해도 잠금을 풀지 않는다.
class VersionGate extends StatefulWidget {
  const VersionGate({
    super.key,
    required this.client,
    required this.child,
    this.readBuild = installedBuild,
    this.openStore = _openStore,
  });

  final ApiClient client;
  final Widget child;
  final Future<InstalledBuild?> Function() readBuild;
  final Future<bool> Function(Uri) openStore;

  @override
  State<VersionGate> createState() => _VersionGateState();
}

class _VersionGateState extends State<VersionGate> {
  CancelToken? _token;
  VersionPolicy? _policy;
  bool _checking = false;
  bool _failed = false;
  bool _opening = false;
  bool _storeFailed = false;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _token?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking || _opening) return;
    final token = _token = CancelToken();
    setState(() {
      _checking = true;
      _failed = false;
      _storeFailed = false;
    });
    try {
      final build = await widget.readBuild().timeout(
        const Duration(seconds: 2),
      );
      if (build == null || !mounted) return;
      // 기기에서 마지막으로 확인한 최소 빌드 번호만 저장한다. 계정·세션과 무관하다.
      final origin = Uri.parse(widget.client.dio.options.baseUrl).origin;
      final key = 'minSupportedBuild.$origin.${build.platform}';
      SharedPreferences? preferences;
      try {
        preferences = await SharedPreferences.getInstance().timeout(
          const Duration(seconds: 1),
        );
        final min = preferences.get(key);
        if (_policy == null &&
            min is int &&
            min > build.number &&
            min <= 999999999) {
          _policy = VersionPolicy(Support.required, null, min);
        }
      } on Exception {
        // 기기 저장소를 읽지 못한 경우에도 서버 정책을 조회한다.
      }
      if (!mounted) return;
      final result = await widget.client
          .send(
            'GET',
            '/api/public/app-version-policy',
            query: {'platform': build.platform, 'build': build.number},
            reportSessionExpiry: false,
            cancelToken: token,
          )
          .timeout(const Duration(seconds: 4));
      if (result.statusCode != 200) throw ApiError.contract();
      final policy = VersionPolicy.read(build, result.data);
      _policy = policy;
      if (preferences != null && preferences.get(key) != policy.minimum) {
        try {
          await preferences
              .setInt(key, policy.minimum)
              .timeout(const Duration(seconds: 1));
        } on Exception {
          // 기기 기록 실패로 이미 확인한 서버 판정을 바꾸지 않는다.
        }
      }
    } on Exception {
      // 기존 서버에는 조회 경로가 없다. 조회 실패를 지원 또는 업데이트 필수로 표시하지 않는다.
      token.cancel();
      _failed = true;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _open(Uri store) async {
    if (_opening || _checking) return;
    setState(() => _opening = true);
    bool opened;
    try {
      opened = await widget.openStore(store);
    } on Exception {
      opened = false;
    }
    if (mounted) {
      setState(() {
        _opening = false;
        _storeFailed = !opened;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: LoadingView(label: '앱 버전을 확인하고 있습니다.'));
    }
    final policy = _policy;
    if (policy == null || policy.support == Support.current || _dismissed) {
      return widget.child;
    }
    final required = policy.support == Support.required;
    final store = policy.store;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
          children: [
            Text(
              required ? '업데이트가 필요합니다' : '새 버전이 있습니다',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 16),
            Text(
              required
                  ? '현재 버전은 지원이 종료됐습니다. 최신 버전을 설치한 뒤 다시 열어 주세요.'
                  : '최신 버전을 설치해 주세요. 지금 버전도 계속 사용할 수 있습니다.',
            ),
            if (_failed) const Text('버전을 다시 확인하지 못했습니다. 잠시 후 다시 확인해 주세요.'),
            if (store == null || _storeFailed)
              const Text('스토어를 열 수 없습니다. 앱을 설치한 곳에서 업데이트를 확인해 주세요.'),
            const SizedBox(height: 24),
            if (store != null)
              FilledButton(
                onPressed: _opening ? null : () => _open(store),
                child: const Text('스토어 열기'),
              ),
            if (required)
              OutlinedButton(
                onPressed: _opening ? null : _check,
                child: const Text('버전 다시 확인'),
              )
            else
              TextButton(
                onPressed: _opening
                    ? null
                    : () => setState(() => _dismissed = true),
                child: const Text('나중에 하기'),
              ),
          ],
        ),
      ),
    );
  }
}
