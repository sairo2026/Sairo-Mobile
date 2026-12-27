import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// "항목 이름 + 값" 한 줄. 스크린 리더는 둘을 하나로 읽고, 큰 글씨에서는 줄바꿈한다.
class InfoRow extends StatelessWidget {
  const InfoRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Semantics(
        container: true,
        label: '$label $value',
        child: ExcludeSemantics(
          child: Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              Text(label, style: const TextStyle(color: SairoColors.ink2)),
              Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 카드형 목록·정보 묶음의 공통 틀(흰 바탕, 얇은 테두리, 둥근 모서리).
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.child, this.onTap});

  final Widget child;

  /// 있으면 카드 전체가 누를 수 있는 항목이 된다(터치 영역 56 이상).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: const EdgeInsets.all(16), child: child);
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: SairoColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? Semantics(container: true, child: content)
          : MergeSemantics(
              child: InkWell(
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: content,
                ),
              ),
            ),
    );
  }
}
