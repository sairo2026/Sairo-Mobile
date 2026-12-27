import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/widgets/info_row.dart';
import 'task_api.dart';

/// 업무 상세(읽기 전용). 서버에 업무 한 건을 읽는 경로가 없어 목록에서 받은 내용을 그대로 보인다.
class TaskDetailScreen extends StatelessWidget {
  const TaskDetailScreen({super.key, required this.task});

  final TaskItem task;

  @override
  Widget build(BuildContext context) {
    final due = '${formatCalendarDate(task.dueDate)}'
        '${task.dueTime == null ? '' : ' ${task.dueTime}'}';
    return Scaffold(
      appBar: AppBar(title: const Text('업무 상세')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Semantics(
              header: true,
              child: Text(
                task.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: 12),
            if (task.statusLabel != null)
              InfoRow(label: '상태', value: task.statusLabel!),
            InfoRow(label: '마감', value: due),
            if (task.completedAt != null)
              InfoRow(label: '완료', value: formatKstDateTime(task.completedAt!)),
            if (task.assigneeName.isNotEmpty)
              InfoRow(label: '담당자', value: task.assigneeName),
            if (task.sourceLabel != null)
              InfoRow(label: '종류', value: task.sourceLabel!),
            if (task.relatedCustomerName != null)
              InfoRow(label: '관련 고객', value: task.relatedCustomerName!),
            if (task.relatedPropertyName != null)
              InfoRow(label: '관련 매물', value: task.relatedPropertyName!),
            if (task.memo != null) ...[
              const SizedBox(height: 8),
              const Text('메모', style: TextStyle(color: SairoColors.ink2)),
              const SizedBox(height: 4),
              Text(task.memo!),
            ],
          ],
        ),
      ),
    );
  }
}
