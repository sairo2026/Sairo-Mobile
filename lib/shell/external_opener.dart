import 'package:url_launcher/url_launcher.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// 앱 밖으로 나가는 주소를 연다. 열 수 있는지 판정하는 일은 UrlPolicy가 한다.
abstract class ExternalOpener {
  Future<bool> open(String url);
}

class SystemExternalOpener implements ExternalOpener {
  const SystemExternalOpener();

  @override
  Future<bool> open(String url) async {
    try {
      // 카드사 앱 주소는 대소문자가 의미를 가질 수 있어 받은 글자 그대로 넘긴다.
      return await launchUrlString(url, mode: LaunchMode.externalApplication);
    } on Exception {
      return false;
    }
  }
}
